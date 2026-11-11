/// Pembatas laju broadcast untuk banyak PC (Stage 6).
///
/// Server bisa menyiarkan pesan yang sama ke puluhan/seratus PC sekaligus.
/// Kalau semua dikirim dalam satu tick, event loop server tersendat dan
/// socket semua PC menumpuk di kernel. [BroadcastLimiter] memakai model
/// *token bucket*: token bertambah sesuai waktu, lalu dipakai untuk
/// mengirim. Dengan begitu laju kirim bisa dibatasi tanpa menunda pesan
/// lebih dari yang perlu.
///
/// Fungsi murni (tanpa I/O) supaya batas laju bisa diuji tanpa jaringan.
class BroadcastLimiter {
  BroadcastLimiter({this.maxPerSecond = 50, this.burst = 50})
    : assert(maxPerSecond > 0, 'maxPerSecond harus > 0'),
      assert(burst > 0, 'burst harus > 0');

  /// Batas laju CONTINUOUS (token per detik).
  final int maxPerSecond;

  /// Jumlah token maksimum yang boleh ditumpuk (burst).
  final int burst;

  double _tokens = 0;
  DateTime? _lastRefill;

  /// Token tersedia sekarang.
  double get availableTokens => _tokens;

  /// Isi ulang token sesuai waktu yang berlalu.
  void _refill(DateTime now) {
    final last = _lastRefill;
    if (last == null) {
      _lastRefill = now;
      _tokens = burst.toDouble();
      return;
    }
    final elapsed = now.difference(last);
    if (elapsed <= Duration.zero) return;
    _lastRefill = now;
    _tokens += elapsed.inMicroseconds / 1e6 * maxPerSecond;
    if (_tokens > burst) _tokens = burst.toDouble();
  }

  /// Berapa banyak item yang boleh dikirim sekarang (maks [wanted]).
  ///
  /// Token yang terpakai langsung dikurangi, jadi panggilan berikutnya
  /// menunggu token baru.
  int take(int wanted, DateTime now) {
    if (wanted <= 0) return 0;
    _refill(now);
    final allowed = _tokens.floor() < wanted ? _tokens.floor() : wanted;
    if (allowed <= 0) return 0;
    _tokens -= allowed;
    return allowed;
  }

  /// Waktu tunggu sampai [count] token tersedia lagi.
  Duration waitFor(int count, DateTime now) {
    if (count <= 0) return Duration.zero;
    _refill(now);
    final missing = count - _tokens;
    if (missing <= 0) return Duration.zero;
    final seconds = missing / maxPerSecond;
    return Duration(microseconds: (seconds * 1e6).ceil());
  }

  /// Atur ulang keadaan (dipakai test).
  void reset() {
    _tokens = 0;
    _lastRefill = null;
  }
}

/// Hasil agregat satu operasi broadcast (Stage 6).
///
/// Ditampilkan ringkas di page pengirim: berapa PC yang terkirim, gagal, atau
/// tidak terjawab.
class BroadcastReport {
  const BroadcastReport({
    this.targets = 0,
    this.sent = 0,
    this.failed = 0,
    this.skipped = 0,
    this.elapsedMs = 0,
  });

  /// Jumlah PC yang dituju.
  final int targets;

  /// Berhasil dikirim (tidak error socket).
  final int sent;

  /// Gagal dikirim (socket tertutup / error).
  final int failed;

  /// Tidak dikirim karena sudah habis waktu / tidak ada token.
  final int skipped;

  /// Lama operasi dalam milidetik.
  final int elapsedMs;

  bool get allOk => failed == 0 && skipped == 0;

  /// Ringkasan satu baris untuk UI.
  String get summary {
    final parts = <String>['$sent/$targets terkirim'];
    if (failed > 0) parts.add('$failed gagal');
    if (skipped > 0) parts.add('$skipped dilewati');
    parts.add('$elapsedMs ms');
    return parts.join(' · ');
  }

  @override
  String toString() => 'BroadcastReport($summary)';
}
