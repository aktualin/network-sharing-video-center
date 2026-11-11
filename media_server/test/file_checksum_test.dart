import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nsvc_shared/nsvc_shared.dart'
    show Sha256Accumulator, isSha256Hex, sha256File, sha256Hex, sha256Stream;

/// Checksum adalah dasar upload berantai (Stage 5): satu byte yang berubah
/// harus membuat berkas ditolak, dan perhitungan tidak boleh memuat seluruh
/// berkas ke RAM.
void main() {
  // Vektor uji standar NIST untuk SHA-256.
  const abc =
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
  const empty =
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

  group('sha256Hex', () {
    test('vektor NIST', () {
      expect(sha256Hex('abc'.codeUnits), abc);
      expect(sha256Hex(const []), empty);
    });

    test('panjang selalu 64 karakter hex huruf kecil', () {
      final hex = sha256Hex(List<int>.generate(1000, (i) => i % 256));
      expect(hex.length, 64);
      expect(hex, hex.toLowerCase());
      expect(isSha256Hex(hex), isTrue);
    });
  });

  group('isSha256Hex', () {
    test('menerima 64 hex huruf kecil', () {
      expect(isSha256Hex(abc), isTrue);
      expect(isSha256Hex('0' * 64), isTrue);
    });

    test('menolak bentuk lain', () {
      expect(isSha256Hex(null), isFalse);
      expect(isSha256Hex(''), isFalse);
      expect(isSha256Hex(abc.toUpperCase()), isFalse, reason: 'huruf besar');
      expect(
        isSha256Hex(abc.substring(0, 63)),
        isFalse,
        reason: 'terlalu pendek',
      );
      expect(isSha256Hex('${abc}0'), isFalse, reason: 'terlalu panjang');
      expect(isSha256Hex('g' * 64), isFalse, reason: 'bukan hex');
      expect(isSha256Hex(' $abc'), isFalse, reason: 'spasi');
    });
  });

  group('Sha256Accumulator', () {
    test('potongan kecil menghasilkan hash yang sama', () {
      final data = List<int>.generate(10000, (i) => i % 256);
      final acc = Sha256Accumulator();
      for (var i = 0; i < data.length; i += 7) {
        final end = i + 7 > data.length ? data.length : i + 7;
        acc.add(data.sublist(i, end));
      }
      expect(acc.close(), sha256Hex(data));
    });

    test('add setelah close melempar StateError', () {
      final acc = Sha256Accumulator()..add([1, 2, 3]);
      acc.close();
      expect(() => acc.add([4]), throwsStateError);
    });

    test('close dua kali mengembalikan nilai yang sama', () {
      final acc = Sha256Accumulator()..add('abc'.codeUnits);
      final first = acc.close();
      expect(acc.close(), first);
    });
  });

  group('sha256File / sha256Stream', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('nsvc_sha_');
    });

    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('berkas kosong', () async {
      final f = File('${dir.path}/kosong.mp4')..writeAsBytesSync(const []);
      expect(await sha256File(f), empty);
    });

    test('berkas 1 MB dibaca bertahap dan cocok dengan hash memori', () async {
      final bytes = List<int>.generate(1024 * 1024, (i) => (i * 31) % 256);
      final f = File('${dir.path}/besar.mp4')..writeAsBytesSync(bytes);
      expect(await sha256File(f), sha256Hex(bytes));
      expect(await sha256Stream(f.openRead()), sha256Hex(bytes));
    });

    test('satu byte berubah → checksum berbeda', () async {
      final a = File('${dir.path}/a.mp4')..writeAsBytesSync([1, 2, 3, 4]);
      final b = File('${dir.path}/b.mp4')..writeAsBytesSync([1, 2, 3, 5]);
      expect(await sha256File(a), isNot(await sha256File(b)));
    });
  });
}
