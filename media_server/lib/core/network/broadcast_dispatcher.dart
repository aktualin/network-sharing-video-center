import 'dart:async';

import 'package:nsvc_shared/nsvc_shared.dart';

/// Daftar target broadcast (ID perangkat).
typedef BroadcastTargets = List<String> Function({Role? onlyRole});

/// Kirim satu pesan ke satu perangkat; `false` bila gagal/tidak ada.
typedef BroadcastSend = bool Function(String deviceId, SignalMessage msg);

/// Pengirim broadcast berantrean dengan rate limit (Stage 6).
///
/// Broadcast ke 100 PC sekaligus bisa membanjiri socket server. Antrean ini:
///
/// 1. mengumpulkan target (PC) per pesan,
/// 2. mengirim dalam batch sesuai token bucket ([BroadcastLimiter]),
/// 3. mengukur hasil per PC (berhasil / gagal) jadi bisa ditampilkan ringkas
///    di page pengirim.
///
/// Delivery bersifat *best-effort*: kalau socket PC sudah tertutup saat
/// antrean berjalan, PC itu dihitung gagal — bukan error fatal.
///
/// Kelas ini sengaja tanpa I/O supaya bisa diuji tanpa jaringan.
class BroadcastDispatcher {
  BroadcastDispatcher(
    this._targets, {
    required this.send,
    this.maxPerSecond = 50,
    this.batchSize = 25,
    BroadcastLimiter? limiter,
  }) {
    _limiter =
        limiter ??
        BroadcastLimiter(maxPerSecond: maxPerSecond, burst: maxPerSecond);
  }

  final BroadcastTargets _targets;

  /// Mengirim pesan ke satu perangkat.
  final BroadcastSend send;

  /// Batas laju kirim (per detik).
  final int maxPerSecond;

  /// Jumlah maksimal PC per batch (supaya event loop tetap dapat giliran).
  final int batchSize;

  late final BroadcastLimiter _limiter;

  final List<_Job> _queue = [];

  bool _draining = false;

  /// Laporan terakhir (dipakai UI).
  BroadcastReport lastReport = const BroadcastReport();

  /// Jumlah antrean yang belum dikirim.
  int get pendingCount => _queue.fold(0, (n, job) => n + job.targets.length);

  /// Masukkan pesan ke antrean dan mulai pengiriman.
  ///
  /// Mengembalikan laporan saat semua target sudah diproses (atau timeout).
  Future<BroadcastReport> enqueue(
    SignalMessage msg, {
    Role? onlyRole,
    Duration timeout = const Duration(seconds: 10),
  }) {
    final targets = _targets(onlyRole: onlyRole);
    if (targets.isEmpty) {
      return Future.value(const BroadcastReport());
    }
    final job = _Job(msg: msg, targets: targets);
    _queue.add(job);
    if (!_draining) unawaited(_drain());
    return job.completer.future.timeout(
      timeout,
      onTimeout: () {
        // Sisa target dianggap terlewat; antrean tetap lanjut di belakang.
        _finish(
          job,
          BroadcastReport(
            targets: job.targets.length,
            sent: job.sent,
            failed: job.failed,
            skipped: job.targets.length - job.sent - job.failed,
            elapsedMs: job.startedAt == null
                ? 0
                : DateTime.now().difference(job.startedAt!).inMilliseconds,
          ),
        );
        return job.completer.future;
      },
    );
  }

  /// Selesaikan job sekali saja — timeout dan drain bisa balapan.
  void _finish(_Job job, BroadcastReport report) {
    if (job.completer.isCompleted) return;
    job.completer.complete(report);
    lastReport = report;
  }

  Future<void> _drain() async {
    _draining = true;
    try {
      while (_queue.isNotEmpty) {
        final job = _queue.removeAt(0);
        job.startedAt = DateTime.now();
        var index = 0;
        while (index < job.targets.length) {
          if (job.completer.isCompleted) break; // sudah timeout
          final now = DateTime.now();
          final remaining = job.targets.length - index;
          final allowed = _limiter.take(remaining, now);
          if (allowed <= 0) {
            // Token habis → tunggu sampai cukup.
            await Future<void>.delayed(_limiter.waitFor(1, now));
            continue;
          }
          final end = index + (allowed < batchSize ? allowed : batchSize);
          for (var i = index; i < end; i++) {
            final deviceId = job.targets[i];
            if (send(deviceId, job.msg)) {
              job.sent++;
            } else {
              job.failed++;
            }
          }
          index = end;
          if (index < job.targets.length) {
            // Beri event loop kesempatan antar batch.
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
        }
        _finish(
          job,
          BroadcastReport(
            targets: job.targets.length,
            sent: job.sent,
            failed: job.failed,
            elapsedMs: job.startedAt == null
                ? 0
                : DateTime.now().difference(job.startedAt!).inMilliseconds,
          ),
        );
      }
    } finally {
      _draining = false;
    }
  }
}

class _Job {
  _Job({required this.msg, required this.targets});

  final SignalMessage msg;
  final List<String> targets;

  DateTime? startedAt;
  int sent = 0;
  int failed = 0;

  final Completer<BroadcastReport> completer = Completer<BroadcastReport>();
}
