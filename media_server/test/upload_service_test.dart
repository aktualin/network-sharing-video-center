import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:media_server/core/config/config_store.dart';
import 'package:media_server/core/network/server_service.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/pairing/pin_controller.dart';
import 'package:media_server/features/stage/stage_controller.dart';
import 'package:media_server/features/upload/file_store.dart';
import 'package:media_server/features/upload/pull_token_store.dart';
import 'package:media_server/features/upload/upload_service.dart';
import 'package:nsvc_shared/nsvc_shared.dart' show sha256Hex;
import 'package:web_socket_channel/web_socket_channel.dart';

import 'helpers.dart';

void main() {
  group('sanitasi nama file', () {
    test('membuang path Windows dan Unix', () {
      expect(
        FileStore.sanitizeFileName(r'C:\Users\budi\video.mp4'),
        'video.mp4',
      );
      expect(
        FileStore.sanitizeFileName('/data/local/tmp/klip.mp4'),
        'klip.mp4',
      );
      // Hanya nama terakhir yang dipakai, tidak ada folder yang ikut.
      expect(FileStore.sanitizeFileName('../../etc/passwd'), 'passwd');
    });

    test('menghapus karakter khusus dan normalize spasi', () {
      expect(
        FileStore.sanitizeFileName('a<b>c:"d"|e?.mp4'),
        'a_b_c__d__e_.mp4',
      );
      expect(
        FileStore.sanitizeFileName('  dua   spasi  .mp4'),
        'dua spasi .mp4',
      );
    });

    test('nama kosong menjadi "file"', () {
      expect(FileStore.sanitizeFileName('   '), 'file');
      expect(FileStore.sanitizeFileName('...'), 'file');
    });

    test('memotong nama terlalu panjang tapi mempertahankan ekstensi', () {
      final long = '${'a' * 300}.mp4';
      final out = FileStore.sanitizeFileName(long);
      expect(out.length, lessThanOrEqualTo(120));
      expect(out.endsWith('.mp4'), isTrue);
    });

    test('hanya ekstensi yang diizinkan', () {
      expect(FileStore.isAllowed('video.mp4'), isTrue);
      expect(FileStore.isAllowed('foto.JPEG'), isTrue);
      expect(FileStore.isAllowed('musik.mp3'), isTrue);
      expect(FileStore.isAllowed('skrip.exe'), isFalse);
      expect(FileStore.isAllowed('tanpa_ekstensi'), isFalse);
    });

    test('jenis konten dari ekstensi', () {
      expect(FileStore.contentTypeOf('a.png'), ContentType.image);
      expect(FileStore.contentTypeOf('a.mp4'), ContentType.file);
    });
  });

  group('HTTP upload', () {
    late ProviderContainer c;
    late int port;

    setUp(() async {
      final (cc, _) = await testContainer();
      c = cc;
      // Port 0: OS memilih port bebas, tidak bentrok antar file test.
      c.read(pinProvider.notifier).set('1234');
      await c
          .read(configProvider.notifier)
          .mutate((cfg) => cfg.copyWith(operatorDevices: {'operator-1'}));
      await c.read(serverServiceProvider).start(0);
      port = c.read(serverServiceProvider).boundPort!;
    });

    tearDown(() async {
      await c.read(serverServiceProvider).stop();
      c.dispose();
    });

    /// Hubungkan lewat WS dan kembalikan sessionToken + deviceId.
    Future<({String token, String deviceId})> connectDevice(
      String deviceId,
    ) async {
      final ch = WebSocketChannel.connect(Uri.parse('ws://127.0.0.1:$port/ws'));
      ch.sink.add(
        SignalMessage.hello(
          pin: '1234',
          deviceId: deviceId,
          name: deviceId,
          model: 'Test',
          osVersion: 'T',
          appVersion: '1',
        ).encode(),
      );

      String? token;
      final sub = ch.stream.listen((d) {
        final m = SignalMessage.decode(d as String);
        if (m.type == MessageType.helloAck) {
          token = m.str('sessionToken');
        }
        if (m.type == MessageType.ping) {
          final pong = SignalMessage.pong(
            t: m.integer('t') ?? 0,
            replyTo: m.id,
          );
          final t = token;
          if (t != null) ch.sink.add(pong.withToken(t).encode());
        }
      });
      addTearDown(sub.cancel);

      for (var i = 0; i < 50 && token == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(token, isNotNull, reason: 'tidak menerima hello_ack');
      return (token: token!, deviceId: deviceId);
    }

    /// Kirim satu berkas multipart dan kembalikan status + body JSON.
    Future<({int status, Map<String, dynamic> body})> upload(
      String token, {
      required String name,
      required List<int> bytes,
      Map<String, String> fields = const {},
    }) async {
      final req =
          http.MultipartRequest(
              'POST',
              Uri.parse('http://127.0.0.1:$port/api/upload'),
            )
            ..headers['authorization'] = 'Bearer $token'
            ..fields.addAll(fields)
            ..files.add(
              http.MultipartFile.fromBytes('file', bytes, filename: name),
            );
      final sent = await req.send();
      final body =
          jsonDecode(await sent.stream.bytesToString()) as Map<String, dynamic>;
      return (status: sent.statusCode, body: body);
    }

    test('tanpa token → 401', () async {
      final res = await http.get(Uri.parse('http://127.0.0.1:$port/api/files'));
      expect(res.statusCode, 401);
    });

    test('token tidak dikenal → 401', () async {
      final res = await http.get(
        Uri.parse('http://127.0.0.1:$port/api/files'),
        headers: {'authorization': 'Bearer token-ngawur-123456'},
      );
      expect(res.statusCode, 401);
    });

    test('upload file mp4 diterima dan terdaftar', () async {
      final dev = await connectDevice('perangkat-a');
      final res =
          http.MultipartRequest(
              'POST',
              Uri.parse('http://127.0.0.1:$port/api/upload'),
            )
            ..headers['authorization'] = 'Bearer ${dev.token}'
            ..files.add(
              http.MultipartFile.fromBytes(
                'file',
                List<int>.filled(1024, 7),
                filename: 'klip.mp4',
              ),
            );
      final sent = await res.send();
      final body = jsonDecode(await sent.stream.bytesToString());
      expect(sent.statusCode, 200);
      expect(body['ok'], isTrue);
      expect(body['name'], 'klip.mp4');
      expect(body['size'], 1024);

      final registry = c.read(uploadRegistryProvider);
      expect(registry.length, 1);
      final stored = registry.values.first;
      expect(stored.name, 'klip.mp4');
      expect(stored.uploaderDeviceId, 'perangkat-a');

      // File benar-benar ada di disk.
      final dir = await c.read(uploadDirProvider.future);
      expect(FileStore(dir).fileFor(stored).existsSync(), isTrue);
    });

    test(
      'upload file otomatis tampil di Program (suara di setiap PC)',
      () async {
        final dev = await connectDevice('perangkat-a');
        final res =
            http.MultipartRequest(
                'POST',
                Uri.parse('http://127.0.0.1:$port/api/upload'),
              )
              ..headers['authorization'] = 'Bearer ${dev.token}'
              ..files.add(
                http.MultipartFile.fromBytes(
                  'file',
                  List<int>.filled(64, 3),
                  filename: 'musik.mp3',
                ),
              );
        final sent = await res.send();
        final body = jsonDecode(await sent.stream.bytesToString());
        final fileId = body['fileId'] as String;

        // Berkas langsung masuk Program supaya tiap PC memutar salinannya
        // sendiri → suara terdengar di semua komputer.
        final program = c.read(stageControllerProvider).program;
        expect(program.filledCount, 1);
        expect(program.slots.first.sourceId, 'file:$fileId');
      },
    );

    test('nama file berisi path dibersihkan saat disimpan', () async {
      final dev = await connectDevice('perangkat-a');
      final res =
          http.MultipartRequest(
              'POST',
              Uri.parse('http://127.0.0.1:$port/api/upload'),
            )
            ..headers['authorization'] = 'Bearer ${dev.token}'
            ..files.add(
              http.MultipartFile.fromBytes(
                'file',
                List<int>.filled(10, 1),
                filename: r'..\..\evil.mp4',
              ),
            );
      final sent = await res.send();
      final body = jsonDecode(await sent.stream.bytesToString());
      expect(sent.statusCode, 200);
      expect(body['name'], 'evil.mp4');
    });

    test('ekstensi terlarang → 415', () async {
      final dev = await connectDevice('perangkat-a');
      final res =
          http.MultipartRequest(
              'POST',
              Uri.parse('http://127.0.0.1:$port/api/upload'),
            )
            ..headers['authorization'] = 'Bearer ${dev.token}'
            ..files.add(
              http.MultipartFile.fromBytes(
                'file',
                List<int>.filled(10, 1),
                filename: 'skrip.exe',
              ),
            );
      final sent = await res.send();
      expect(sent.statusCode, 415);
      final body = jsonDecode(await sent.stream.bytesToString());
      expect(body['error'], 'unsupported_type');
    });

    test('daftar file bisa diambil dan dihapus oleh operator', () async {
      final dev = await connectDevice('operator-1');
      final upload =
          http.MultipartRequest(
              'POST',
              Uri.parse('http://127.0.0.1:$port/api/upload'),
            )
            ..headers['authorization'] = 'Bearer ${dev.token}'
            ..files.add(
              http.MultipartFile.fromBytes(
                'file',
                List<int>.filled(10, 1),
                filename: 'hapus.mp4',
              ),
            );
      final sent = await upload.send();
      final body = jsonDecode(await sent.stream.bytesToString());
      final fileId = body['fileId'] as String;

      final list = await http.get(
        Uri.parse('http://127.0.0.1:$port/api/files'),
        headers: {'authorization': 'Bearer ${dev.token}'},
      );
      expect(list.statusCode, 200);
      final listBody = jsonDecode(list.body);
      expect((listBody['files'] as List).length, 1);

      final del = await http.delete(
        Uri.parse('http://127.0.0.1:$port/api/files/$fileId'),
        headers: {'authorization': 'Bearer ${dev.token}'},
      );
      expect(del.statusCode, 200);
      expect(c.read(uploadRegistryProvider), isEmpty);
    });

    test('hapus file oleh non-operator → 403', () async {
      final dev = await connectDevice('perangkat-biasa');
      final upload =
          http.MultipartRequest(
              'POST',
              Uri.parse('http://127.0.0.1:$port/api/upload'),
            )
            ..headers['authorization'] = 'Bearer ${dev.token}'
            ..files.add(
              http.MultipartFile.fromBytes(
                'file',
                List<int>.filled(10, 1),
                filename: 'aman.mp4',
              ),
            );
      final sent = await upload.send();
      final body = jsonDecode(await sent.stream.bytesToString());
      final fileId = body['fileId'] as String;

      final del = await http.delete(
        Uri.parse('http://127.0.0.1:$port/api/files/$fileId'),
        headers: {'authorization': 'Bearer ${dev.token}'},
      );
      expect(del.statusCode, 403);
      expect(c.read(uploadRegistryProvider).length, 1);
    });

    test('unduh file memakai bearer token', () async {
      final dev = await connectDevice('perangkat-a');
      final upload =
          http.MultipartRequest(
              'POST',
              Uri.parse('http://127.0.0.1:$port/api/upload'),
            )
            ..headers['authorization'] = 'Bearer ${dev.token}'
            ..files.add(
              http.MultipartFile.fromBytes(
                'file',
                List<int>.filled(32, 9),
                filename: 'unduh.png',
              ),
            );
      final sent = await upload.send();
      final body = jsonDecode(await sent.stream.bytesToString());
      final fileId = body['fileId'] as String;

      final res = await http.get(
        Uri.parse('http://127.0.0.1:$port/api/files/$fileId'),
        headers: {'authorization': 'Bearer ${dev.token}'},
      );
      expect(res.statusCode, 200);
      expect(res.bodyBytes.length, 32);
    });

    // ------------------------------------------------------------------
    // Stage 5 — checksum, Range, dan token tarik per-berkas.
    // ------------------------------------------------------------------

    test('checksum benar diterima dan dicatat di registry', () async {
      final dev = await connectDevice('perangkat-a');
      final bytes = List<int>.generate(500, (i) => i % 256);
      final sum = sha256Hex(bytes);

      final res = await upload(
        dev.token,
        name: 'chainsum.mp4',
        bytes: bytes,
        fields: {'checksum': sum},
      );

      expect(res.status, 200);
      expect(res.body['checksum'], sum);
      expect(res.body['chain'], isFalse, reason: 'bukan hub');
      expect(res.body['childCount'], 0);
      expect(c.read(uploadRegistryProvider).values.single.checksum, sum);
    });

    test('tanpa field checksum, server tetap menghitung sendiri', () async {
      final dev = await connectDevice('perangkat-a');
      final bytes = List<int>.generate(64, (i) => i * 3 % 256);

      final res = await upload(dev.token, name: 'nosum.mp4', bytes: bytes);

      expect(res.status, 200);
      expect(res.body['checksum'], sha256Hex(bytes));
    });

    test('checksum tidak cocok → 400 dan berkas dihapus', () async {
      final dev = await connectDevice('perangkat-a');
      final res = await upload(
        dev.token,
        name: 'rusak.mp4',
        bytes: List<int>.filled(100, 1),
        fields: {'checksum': sha256Hex(List<int>.filled(100, 2))},
      );

      expect(res.status, 400);
      expect(res.body['error'], 'checksum_mismatch');
      expect(c.read(uploadRegistryProvider), isEmpty);

      final dir = await c.read(uploadDirProvider.future);
      final leftover = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.mp4'))
          .toList();
      expect(leftover, isEmpty, reason: 'berkas rusak tidak boleh tersisa');
    });

    test('checksum bukan hex → 400 bad_checksum', () async {
      final dev = await connectDevice('perangkat-a');
      final res = await upload(
        dev.token,
        name: 'aneh.mp4',
        bytes: List<int>.filled(10, 1),
        fields: {'checksum': 'BUKAN-HEX'},
      );

      expect(res.status, 400);
      expect(res.body['error'], 'bad_checksum');
      expect(c.read(uploadRegistryProvider), isEmpty);
    });

    test('GET dengan Range → 206 hanya potongan yang diminta', () async {
      final dev = await connectDevice('perangkat-a');
      final bytes = List<int>.generate(32, (i) => i);
      final up = await upload(dev.token, name: 'potong.mp4', bytes: bytes);
      final fileId = up.body['fileId'] as String;

      final res = await http.get(
        Uri.parse('http://127.0.0.1:$port/api/files/$fileId'),
        headers: {'authorization': 'Bearer ${dev.token}', 'range': 'bytes=4-9'},
      );

      expect(res.statusCode, 206);
      expect(res.headers['content-range'], 'bytes 4-9/32');
      expect(res.headers['accept-ranges'], 'bytes');
      expect(res.headers['x-nsvc-checksum'], sha256Hex(bytes));
      expect(res.bodyBytes, bytes.sublist(4, 10));
    });

    test('GET dengan Range terbuka (bytes=N-) → sisa berkas', () async {
      final dev = await connectDevice('perangkat-a');
      final bytes = List<int>.generate(20, (i) => i);
      final up = await upload(dev.token, name: 'lanjut.mp4', bytes: bytes);
      final fileId = up.body['fileId'] as String;

      final res = await http.get(
        Uri.parse('http://127.0.0.1:$port/api/files/$fileId'),
        headers: {'authorization': 'Bearer ${dev.token}', 'range': 'bytes=15-'},
      );

      expect(res.statusCode, 206);
      expect(res.headers['content-range'], 'bytes 15-19/20');
      expect(res.bodyBytes, bytes.sublist(15));
    });

    test('GET Range di luar ukuran → 416', () async {
      final dev = await connectDevice('perangkat-a');
      final up = await upload(
        dev.token,
        name: 'kecil.mp4',
        bytes: List<int>.filled(8, 1),
      );
      final fileId = up.body['fileId'] as String;

      final res = await http.get(
        Uri.parse('http://127.0.0.1:$port/api/files/$fileId'),
        headers: {
          'authorization': 'Bearer ${dev.token}',
          'range': 'bytes=100-',
        },
      );

      expect(res.statusCode, 416);
      expect(res.headers['content-range'], 'bytes */8');
    });

    test('pull token mengizinkan GET tanpa bearer', () async {
      final dev = await connectDevice('perangkat-a');
      final bytes = List<int>.generate(16, (i) => i);
      final up = await upload(dev.token, name: 'tarik.mp4', bytes: bytes);
      final fileId = up.body['fileId'] as String;
      final token = c.read(pullTokenStoreProvider).issue(fileId);

      final res = await http.get(
        Uri.parse('http://127.0.0.1:$port/api/files/$fileId'),
        headers: {'x-nsvc-pull-token': token},
      );

      expect(res.statusCode, 200);
      expect(res.bodyBytes, bytes);
    });

    test('pull token untuk berkas lain / salah → 401', () async {
      final dev = await connectDevice('perangkat-a');
      final up = await upload(
        dev.token,
        name: 'rahasia.mp4',
        bytes: List<int>.filled(4, 1),
      );
      final fileId = up.body['fileId'] as String;
      final other = c.read(pullTokenStoreProvider).issue('file-lain');

      final wrongFile = await http.get(
        Uri.parse('http://127.0.0.1:$port/api/files/$fileId'),
        headers: {'x-nsvc-pull-token': other},
      );
      expect(wrongFile.statusCode, 401);

      final bogus = await http.get(
        Uri.parse('http://127.0.0.1:$port/api/files/$fileId'),
        headers: {'x-nsvc-pull-token': 'token-ngawur'},
      );
      expect(bogus.statusCode, 401);
    });

    test('hapus berkas mencabut pull token-nya', () async {
      final dev = await connectDevice('operator-1');
      final up = await upload(
        dev.token,
        name: 'hapus-token.mp4',
        bytes: List<int>.filled(4, 1),
      );
      final fileId = up.body['fileId'] as String;
      final store = c.read(pullTokenStoreProvider);
      final token = store.issue(fileId);
      expect(store.allows(token, fileId), isTrue);

      final del = await http.delete(
        Uri.parse('http://127.0.0.1:$port/api/files/$fileId'),
        headers: {'authorization': 'Bearer ${dev.token}'},
      );

      expect(del.statusCode, 200);
      expect(store.allows(token, fileId), isFalse);
    });
  });
}
