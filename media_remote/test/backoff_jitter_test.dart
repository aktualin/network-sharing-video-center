import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/features/signaling/server_connection.dart';

/// Uji backoff reconnect + jitter (Stage 6).
void main() {
  test('backoff tetap 1, 2, 5, lalu 10 detik', () {
    expect(
      [for (var i = 1; i <= 6; i++) ServerConnection.backoffFor(i)],
      [1, 2, 5, 10, 10, 10],
    );
  });

  group('backoffWithJitter', () {
    test('selalu di dalam rentang ±20 % dari basis', () {
      final rng = Random(42);
      for (var attempt = 1; attempt <= 4; attempt++) {
        final base = ServerConnection.backoffFor(attempt) * 1000;
        for (var i = 0; i < 200; i++) {
          final ms = ServerConnection.backoffWithJitter(
            attempt,
            random: rng,
          ).inMilliseconds;
          expect(ms, greaterThanOrEqualTo((base * 0.8).floor() - 1));
          expect(ms, lessThanOrEqualTo((base * 1.2).ceil() + 1));
        }
      }
    });

    test('jitter benar-benar mengubah nilai (bukan backoff tetap)', () {
      final rng = Random(7);
      final values = <int>{
        for (var i = 0; i < 50; i++)
          ServerConnection.backoffWithJitter(3, random: rng).inMilliseconds,
      };
      expect(values.length, greaterThan(1));
    });

    test('nilai dibatasi minimal 100 ms dan maksimal 60 s', () {
      final rng = Random(1);
      for (var attempt = 0; attempt < 20; attempt++) {
        final d = ServerConnection.backoffWithJitter(attempt, random: rng);
        expect(d.inMilliseconds, greaterThanOrEqualTo(100));
        expect(d.inMilliseconds, lessThanOrEqualTo(60000));
      }
    });

    test('jitter 0 → tepat sama dengan backoff dasar', () {
      final rng = Random(3);
      for (var attempt = 1; attempt <= 4; attempt++) {
        expect(
          ServerConnection.backoffWithJitter(
            attempt,
            random: rng,
            jitter: 0,
          ).inMilliseconds,
          ServerConnection.backoffFor(attempt) * 1000,
        );
      }
    });

    test('jitter 100 % → bisa jauh lebih cepat maupun lebih lambat', () {
      final rng = Random(11);
      final base = ServerConnection.backoffFor(2) * 1000;
      var sawFaster = false;
      var sawSlower = false;
      for (var i = 0; i < 200; i++) {
        final ms = ServerConnection.backoffWithJitter(
          2,
          random: rng,
          jitter: 1,
        ).inMilliseconds;
        if (ms < base) sawFaster = true;
        if (ms > base) sawSlower = true;
      }
      expect(sawFaster, true);
      expect(sawSlower, true);
    });
  });
}
