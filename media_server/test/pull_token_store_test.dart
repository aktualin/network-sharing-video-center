import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/upload/pull_token_store.dart';

/// Token tarik per-berkas (Stage 5). PC tidak punya `sessionToken`, jadi
/// `GET /api/files/<id>` menerima token berumur pendek yang hanya berlaku
/// untuk satu berkas.
void main() {
  group('PullTokenStore', () {
    test('token yang dibuat berlaku untuk berkasnya', () {
      final store = PullTokenStore();
      final token = store.issue('file-1');
      expect(token.length, greaterThanOrEqualTo(32));
      expect(store.allows(token, 'file-1'), isTrue);
    });

    test('token tidak berlaku untuk berkas lain', () {
      final store = PullTokenStore();
      final token = store.issue('file-1');
      expect(store.allows(token, 'file-2'), isFalse);
    });

    test('token kosong / tidak dikenal ditolak', () {
      final store = PullTokenStore();
      expect(store.allows(null, 'file-1'), isFalse);
      expect(store.allows('', 'file-1'), isFalse);
      expect(store.allows('token-ngawur', 'file-1'), isFalse);
    });

    test('token kedaluwarsa sesuai ttl', () {
      final store = PullTokenStore(ttl: const Duration(seconds: 10));
      final now = DateTime(2026, 11, 11, 12);
      final token = store.issue('file-1', now: now);

      expect(
        store.allows(token, 'file-1', now: now.add(const Duration(seconds: 9))),
        isTrue,
      );
      expect(
        store.allows(
          token,
          'file-1',
          now: now.add(const Duration(seconds: 10)),
        ),
        isFalse,
        reason: 'tepat di batas ttl sudah tidak berlaku',
      );
    });

    test('token kedaluwarsa dibuang dari penyimpanan', () {
      final store = PullTokenStore(ttl: const Duration(seconds: 1));
      final past = DateTime(2026, 11, 11, 12);
      store.issue('file-1', now: past);
      expect(store.length, 1);

      // Operasi berikutnya memangkas token lama.
      store.issue('file-2', now: past.add(const Duration(minutes: 1)));
      expect(store.length, 1);
    });

    test('revoke hanya mencabut token berkas itu', () {
      final store = PullTokenStore();
      final a = store.issue('file-1');
      final b = store.issue('file-1');
      final c = store.issue('file-2');

      store.revoke('file-1');

      expect(store.allows(a, 'file-1'), isFalse);
      expect(store.allows(b, 'file-1'), isFalse);
      expect(store.allows(c, 'file-2'), isTrue);
      expect(store.length, 1);
    });

    test('dua token berbeda untuk berkas yang sama', () {
      final store = PullTokenStore(random: Random(7));
      final a = store.issue('file-1');
      final b = store.issue('file-1');
      expect(a, isNot(b));
      expect(store.allows(a, 'file-1'), isTrue);
      expect(store.allows(b, 'file-1'), isTrue);
    });
  });
}
