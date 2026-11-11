import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Statistik satu edge relay (node → PC anak).
class RelayLinkStat {
  const RelayLinkStat({
    required this.childId,
    required this.bitrateKbps,
    required this.lossPct,
    required this.rttMs,
    required this.fps,
    required this.sampledAt,
  });

  final String childId;

  /// Kilobit per detik (keluaran).
  final int bitrateKbps;

  /// Persen paket hilang.
  final double lossPct;

  /// RTT ke PC anak (ms).
  final int? rttMs;

  /// FPS yang terkirim.
  final int? fps;

  final DateTime sampledAt;

  @override
  String toString() =>
      'RelayLinkStat($childId, $bitrateKbps kbps, loss $lossPct%, rtt $rttMs)';
}

/// Kumpulan statistik edge relay, diperbarui tiap beberapa detik.
///
/// Disimpan di provider terpisah supaya UI bisa.watch tanpa membangun ulang
/// saat state lain berubah.
class RelayLinkStats extends Notifier<Map<String, RelayLinkStat>> {
  @override
  Map<String, RelayLinkStat> build() => const {};

  /// Ganti seluruh isi (dipanggil pengoleksi stats).
  void replaceAll(Map<String, RelayLinkStat> stats) {
    state = Map<String, RelayLinkStat>.unmodifiable(stats);
  }

  /// Buang statistik edge yang sudah tidak ada.
  void prune(Set<String> liveChildIds) {
    if (state.keys.every(liveChildIds.contains)) return;
    state = Map<String, RelayLinkStat>.unmodifiable({
      for (final e in state.entries)
        if (liveChildIds.contains(e.key)) e.key: e.value,
    });
  }
}

final relayLinkStatsProvider =
    NotifierProvider<RelayLinkStats, Map<String, RelayLinkStat>>(
      RelayLinkStats.new,
    );
