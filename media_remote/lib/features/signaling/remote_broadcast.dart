import 'dart:async';

import 'package:nsvc_shared/nsvc_shared.dart';

import 'connection_manager.dart';

/// Pengirim broadcast berantrean dengan rate limit (Stage 6).
///
/// HP operator mengirim `stage_command` / `window_command` ke **semua** PC
/// sekaligus. Dengan 100 PC, satu broadcast berarti 100 frame WebSocket
/// sekaligus — bisa membuat HP berat dan server menumpuk antrean socket.
///
/// Antrean ini:
/// 1. mengumpulkan server tujuan,
/// 2. mengirim dalam batch sesuai token bucket ([BroadcastLimiter]),
/// 3. mengukur hasil per server (berhasil / gagal) supaya page pengirim bisa
///    menampilkan ringkasan.
///
/// Kegagalan satu server tidak menghentikan yang lain.
class RemoteBroadcastDispatcher {
  RemoteBroadcastDispatcher(this._manager, {this.maxPerSecond = 50});

  final ConnectionManager _manager;

  /// Batas laju kirim (per detik).
  final int maxPerSecond;

  late final BroadcastLimiter _limiter = BroadcastLimiter(
    maxPerSecond: maxPerSecond,
    burst: maxPerSecond,
  );

  final List<_Job> _queue = [];

  bool _draining = false;

  /// Laporan terakhir (dipakai UI).
  BroadcastReport lastReport = const BroadcastReport();

  /// Jumlah antrean yang belum dikirim.
  int get pendingCount => _queue.fold(0, (n, job) => n + job.targets.length);

  /// Kirim [msg] ke semua server yang sedang terhubung.
  ///
  /// Mengembalikan laporan saat semua server selesai diproses.
  Future<BroadcastReport> broadcast(
    SignalMessage msg, {
    Duration timeout = const Duration(seconds: 10),
  }) {
    final targets = _manager.activeConnections
        .where((c) => c.isConnected)
        .map((c) => c.serverId)
        .toList();
    if (targets.isEmpty) {
      return Future.value(const BroadcastReport());
    }
    final job = _Job(msg: msg, targets: targets);
    _queue.add(job);
    if (!_draining) unawaited(_drain());
    return job.completer.future.timeout(
      timeout,
      onTimeout: () {
        _finish(
          job,
          BroadcastReport(
            targets: job.targets.length,
            sent: job.sent,
            failed: job.failed,
            skipped: job.targets.length - job.sent - job.failed,
          ),
        );
        return job.completer.future;
      },
    );
  }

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
          final end = index + allowed;
          for (var i = index; i < end; i++) {
            final serverId = job.targets[i];
            if (_manager.sendTo(serverId, job.msg)) {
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
