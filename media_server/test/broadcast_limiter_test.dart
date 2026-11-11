import 'package:flutter_test/flutter_test.dart';
import 'package:nsvc_shared/nsvc_shared.dart';

/// Uji rate limit broadcast (Stage 6).
void main() {
  group('BroadcastLimiter', () {
    test('burst awal cukup untuk seluruh antrean kecil', () {
      final limiter = BroadcastLimiter(maxPerSecond: 50, burst: 50);
      final now = DateTime(2026, 1, 1);
      expect(limiter.take(50, now), 50);
      // Token habis → tidak ada yang boleh dikirim.
      expect(limiter.take(1, now), 0);
    });

    test('token bertambah seiring waktu (laju 50/detik)', () {
      final limiter = BroadcastLimiter(maxPerSecond: 50, burst: 10);
      final t0 = DateTime(2026, 1, 1);
      limiter.take(10, t0); // habiskan token
      expect(limiter.take(1, t0), 0);

      // 100 ms → 5 token.
      final t1 = t0.add(const Duration(milliseconds: 100));
      expect(limiter.take(5, t1), 5);
      expect(limiter.take(1, t1), 0);
    });

    test('token tidak menumpuk melebihi burst', () {
      final limiter = BroadcastLimiter(maxPerSecond: 50, burst: 10);
      final t0 = DateTime(2026, 1, 1);
      // Lama sekali tidak ada yang dikirim → token maksimum tetap burst.
      final t1 = t0.add(const Duration(minutes: 5));
      expect(limiter.take(100, t1), 10);
    });

    test('take tidak pernah melebihi yang diminta', () {
      final limiter = BroadcastLimiter(maxPerSecond: 50, burst: 50);
      final now = DateTime(2026, 1, 1);
      expect(limiter.take(3, now), 3);
      expect(limiter.take(0, now), 0);
      expect(limiter.take(-5, now), 0);
    });

    test('waitFor memberi perkiraan waktu token berikutnya siap', () {
      final limiter = BroadcastLimiter(maxPerSecond: 50, burst: 10);
      final t0 = DateTime(2026, 1, 1);
      limiter.take(10, t0);
      // Butuh 5 token → 5/50 detik = 100 ms.
      final wait = limiter.waitFor(5, t0);
      expect(wait.inMilliseconds, closeTo(100, 5));
      expect(limiter.waitFor(0, t0), Duration.zero);
    });

    test('reset mengosongkan token', () {
      final limiter = BroadcastLimiter(maxPerSecond: 50, burst: 10);
      final now = DateTime(2026, 1, 1);
      limiter.take(10, now);
      limiter.reset();
      expect(limiter.availableTokens, 0);
      expect(limiter.take(1, now), 1); // reset → refill penuh
    });
  });

  group('BroadcastReport', () {
    test('allOk hanya bila tidak ada gagal / dilewati', () {
      const ok = BroadcastReport(targets: 3, sent: 3);
      expect(ok.allOk, true);
      const failed = BroadcastReport(targets: 3, sent: 2, failed: 1);
      expect(failed.allOk, false);
      const skipped = BroadcastReport(targets: 3, sent: 2, skipped: 1);
      expect(skipped.allOk, false);
    });

    test('summary memuat jumlah terkirim, gagal, dan waktu', () {
      const report = BroadcastReport(
        targets: 10,
        sent: 8,
        failed: 1,
        skipped: 1,
        elapsedMs: 250,
      );
      final summary = report.summary;
      expect(summary, contains('8/10 terkirim'));
      expect(summary, contains('1 gagal'));
      expect(summary, contains('1 dilewati'));
      expect(summary, contains('250 ms'));
    });
  });
}
