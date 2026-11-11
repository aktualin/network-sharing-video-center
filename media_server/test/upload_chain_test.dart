import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/upload/upload_chain.dart';
import 'package:media_server/features/upload/upload_service.dart'
    show RangeParse, parseRangeHeader;
import 'package:nsvc_shared/nsvc_shared.dart' show sha256Hex;

/// `ChainDownloader` diuji dengan transport palsu: tidak ada socket, tetapi
/// seluruh keputusan (resume `Range`, server yang mengabaikan `Range`, checksum
/// salah, 401) berjalan seperti aslinya.
class _FakeHttp implements ChainHttpGet {
  _FakeHttp(this.onGet);

  final ChainHttpResponse Function(Uri url, Map<String, String> headers) onGet;
  final List<Map<String, String>> calls = [];
  final List<Uri> urls = [];

  @override
  Future<ChainHttpResponse> get(
    Uri url, {
    required Map<String, String> headers,
  }) async {
    calls.add(headers);
    urls.add(url);
    return onGet(url, headers);
  }
}

ChainHttpResponse _ok(List<int> bytes, {String? checksum}) => ChainHttpResponse(
  statusCode: 200,
  body: Stream<List<int>>.value(bytes),
  contentLength: bytes.length,
  checksum: checksum,
);

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('nsvc_chain_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  ChainDownloader downloader({
    required List<int> bytes,
    required ChainHttpGet http,
    String? checksum,
    String fileId = 'file-abc',
    String pullToken = 'token-123456',
  }) => ChainDownloader(
    uploadDir: dir,
    fileId: fileId,
    size: bytes.length,
    checksum: checksum ?? sha256Hex(bytes),
    host: '192.168.1.10',
    port: 45678,
    pullToken: pullToken,
    http: http,
  );

  group('ChainDownloader', () {
    test('tarik penuh 200 lalu verifikasi checksum', () async {
      final bytes = List<int>.generate(4096, (i) => i % 251);
      final fake = _FakeHttp((_, _) => _ok(bytes));

      final result = await downloader(bytes: bytes, http: fake).run();

      expect(result.size, bytes.length);
      expect(result.checksum, sha256Hex(bytes));
      expect(await result.partFile.readAsBytes(), bytes);
      expect(fake.calls.single.containsKey('range'), isFalse);
      expect(fake.calls.single['x-nsvc-pull-token'], 'token-123456');
      expect(
        fake.urls.single.toString(),
        'http://192.168.1.10:45678/api/files/file-abc',
      );
    });

    test('resume memakai Range dan menyambung byte yang sudah ada', () async {
      final bytes = List<int>.generate(1000, (i) => i % 256);
      final part = File('${dir.path}/file-abc.part')
        ..writeAsBytesSync(bytes.sublist(0, 400));
      expect(await part.length(), 400);

      final fake = _FakeHttp((_, headers) {
        expect(headers['range'], 'bytes=400-');
        final rest = bytes.sublist(400);
        return ChainHttpResponse(
          statusCode: 206,
          body: Stream<List<int>>.value(rest),
          contentLength: rest.length,
          contentRange: 'bytes 400-999/1000',
        );
      });

      final result = await downloader(bytes: bytes, http: fake).run();
      expect(await result.partFile.readAsBytes(), bytes);
      expect(await result.partFile.length(), 1000);
    });

    test(
      'server mengabaikan Range (200) → berkas ditulis ulang, bukan dobel',
      () async {
        final bytes = List<int>.generate(500, (i) => i % 256);
        File('${dir.path}/file-abc.part')
            .writeAsBytesSync(bytes.sublist(0, 100));

        final fake = _FakeHttp((_, headers) {
          expect(headers['range'], 'bytes=100-');
          return _ok(bytes); // server lama: tidak mendukung Range
        });

        final result = await downloader(bytes: bytes, http: fake).run();
        expect(await result.partFile.readAsBytes(), bytes);
        expect(result.size, 500);
      },
    );

    test('checksum tidak cocok → gagal dan .part dihapus', () async {
      final bytes = List<int>.generate(64, (i) => i);
      final fake = _FakeHttp((_, _) => _ok(bytes));
      final d = ChainDownloader(
        uploadDir: dir,
        fileId: 'file-abc',
        size: bytes.length,
        checksum: sha256Hex(List<int>.filled(64, 0)), // checksum lain
        host: '127.0.0.1',
        port: 1,
        pullToken: 't',
        http: fake,
      );

      await expectLater(d.run(), throwsA(isA<ChainDownloadException>()));
      expect(File('${dir.path}/file-abc.part').existsSync(), isFalse);
    });

    test('header checksum induk berbeda → ditolak sebelum menulis', () async {
      final bytes = List<int>.filled(16, 1);
      final fake = _FakeHttp(
        (_, _) => _ok(bytes, checksum: sha256Hex([9, 9, 9])),
      );

      await expectLater(
        downloader(bytes: bytes, http: fake).run(),
        throwsA(
          isA<ChainDownloadException>().having(
            (e) => e.message,
            'message',
            contains('checksum'),
          ),
        ),
      );
      expect(File('${dir.path}/file-abc.part').existsSync(), isFalse);
    });

    test('401 token ditolak → pesan bisa dibaca operator', () async {
      final bytes = List<int>.filled(8, 2);
      final fake = _FakeHttp(
        (_, _) => ChainHttpResponse(
          statusCode: 401,
          body: Stream<List<int>>.value(const []),
        ),
      );

      await expectLater(
        downloader(bytes: bytes, http: fake).run(),
        throwsA(
          isA<ChainDownloadException>().having(
            (e) => e.message,
            'message',
            contains('token'),
          ),
        ),
      );
    });

    test('404 berkas tidak ada di induk', () async {
      final bytes = List<int>.filled(8, 2);
      final fake = _FakeHttp(
        (_, _) => ChainHttpResponse(
          statusCode: 404,
          body: Stream<List<int>>.value(const []),
        ),
      );

      await expectLater(
        downloader(bytes: bytes, http: fake).run(),
        throwsA(isA<ChainDownloadException>()),
      );
    });

    test(
      '416 pada tarikan sebagian → .part dibuang dan bisa diulang',
      () async {
        final bytes = List<int>.filled(100, 3);
        File('${dir.path}/file-abc.part')
            .writeAsBytesSync(bytes.sublist(0, 40));

        final fake = _FakeHttp(
          (_, _) => ChainHttpResponse(
            statusCode: 416,
            body: Stream<List<int>>.value(const []),
            contentRange: 'bytes */100',
          ),
        );

        await expectLater(
          downloader(bytes: bytes, http: fake).run(),
          throwsA(isA<ChainDownloadException>()),
        );
        expect(File('${dir.path}/file-abc.part').existsSync(), isFalse);
      },
    );

    test('tarikan belum lengkap → .part dipertahankan untuk resume', () async {
      final bytes = List<int>.filled(100, 4);
      final fake = _FakeHttp((_, _) => _ok(bytes.sublist(0, 60)));

      await expectLater(
        downloader(bytes: bytes, http: fake).run(),
        throwsA(
          isA<ChainDownloadException>().having(
            (e) => e.message,
            'message',
            contains('60/100'),
          ),
        ),
      );
      final part = File('${dir.path}/file-abc.part');
      expect(
        await part.length(),
        60,
        reason: 'byte yang sudah ada dipakai lagi',
      );
    });

    test('berkas kosong tetap diverifikasi', () async {
      final fake = _FakeHttp(
        (_, _) => throw StateError('tidak boleh ada request'),
      );
      final d = ChainDownloader(
        uploadDir: dir,
        fileId: 'kosong',
        size: 0,
        checksum: sha256Hex(const []),
        host: '127.0.0.1',
        port: 1,
        pullToken: 't',
        http: fake,
      );

      final result = await d.run();
      expect(result.size, 0);
      expect(fake.calls, isEmpty);
    });

    test('.part lebih besar dari ukuran → dibuang, tarik ulang', () async {
      final bytes = List<int>.filled(20, 5);
      File('${dir.path}/file-abc.part')
          .writeAsBytesSync(List<int>.filled(30, 9));
      final fake = _FakeHttp((_, headers) {
        expect(headers.containsKey('range'), isFalse);
        return _ok(bytes);
      });

      final result = await downloader(bytes: bytes, http: fake).run();
      expect(await result.partFile.readAsBytes(), bytes);
    });

    test('alamat IPv6 dibungkus kurung siku', () async {
      final bytes = List<int>.filled(4, 6);
      final fake = _FakeHttp((_, _) => _ok(bytes));
      final d = ChainDownloader(
        uploadDir: dir,
        fileId: 'f',
        size: 4,
        checksum: sha256Hex(bytes),
        host: 'fe80::1',
        port: 45678,
        pullToken: 't',
        http: fake,
      );

      await d.run();
      expect(fake.urls.single.toString(), 'http://[fe80::1]:45678/api/files/f');
    });
  });

  group('parseRangeHeader', () {
    test('tanpa header / kosong → kirim penuh', () {
      expect(parseRangeHeader(null, 100).status, RangeParse.none);
      expect(parseRangeHeader('', 100).status, RangeParse.none);
      expect(parseRangeHeader('   ', 100).status, RangeParse.none);
    });

    test('bytes=N- → dari N sampai akhir', () {
      final r = parseRangeHeader('bytes=40-', 100);
      expect(r.status, RangeParse.ok);
      expect(r.start, 40);
      expect(r.end, 99);
    });

    test('bytes=a-b dibatasi ke ukuran berkas', () {
      final r = parseRangeHeader('bytes=10-500', 100);
      expect(r.status, RangeParse.ok);
      expect(r.start, 10);
      expect(r.end, 99);

      final exact = parseRangeHeader('bytes=0-0', 100);
      expect(exact.status, RangeParse.ok);
      expect(exact.start, 0);
      expect(exact.end, 0);
    });

    test('suffix bytes=-N → N byte terakhir', () {
      final r = parseRangeHeader('bytes=-20', 100);
      expect(r.status, RangeParse.ok);
      expect(r.start, 80);
      expect(r.end, 99);

      final longer = parseRangeHeader('bytes=-500', 100);
      expect(longer.start, 0);
      expect(longer.end, 99);
    });

    test('mulai di luar ukuran → 416', () {
      expect(
        parseRangeHeader('bytes=100-', 100).status,
        RangeParse.unsatisfiable,
      );
      expect(
        parseRangeHeader('bytes=200-300', 100).status,
        RangeParse.unsatisfiable,
      );
      expect(
        parseRangeHeader('bytes=50-10', 100).status,
        RangeParse.unsatisfiable,
      );
    });

    test('bentuk tidak didukung diabaikan', () {
      expect(parseRangeHeader('items=0-10', 100).status, RangeParse.none);
      expect(parseRangeHeader('bytes=0-10,20-30', 100).status, RangeParse.none);
      expect(parseRangeHeader('bytes=a-b', 100).status, RangeParse.none);
      expect(parseRangeHeader('bytes=-', 100).status, RangeParse.none);
      expect(parseRangeHeader('bytes=0-', 0).status, RangeParse.none);
    });
  });
}
