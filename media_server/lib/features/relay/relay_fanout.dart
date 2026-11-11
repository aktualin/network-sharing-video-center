/// Fan-out relay **chunked** — anak dilayani per chunk (batch), bukan
/// semua sekaligus.
///
/// Latar (lihat `docs/13-scale-100-design.md` §2.2 dan §4.3b):
/// `flutter_webrtc` tidak punya primitive forwarding RTP, jadi tiap link
/// relay ke anak mem-*encode* ulang stream sumber. Fan-out 20 anak dalam
/// satu hembusan berarti 20 encoder aktif bersamaan + 20 offer/ICE yang
/// flow lewat **satu HP** (jalur sinyal tunggal) → CPU, uplink, dan
/// WebSocket HP semuanya bottleneck di saat yang sama.
///
/// Yang dilakukan modul ini:
///
/// 1. **Chunking** — anak dilayani per chunk berukuran `chunkSize`, dengan
///    jeda `chunkInterval` antar chunk. Rampingan CPU/uplink terjadi
///    bertahap, dan beban SDP/ICE ke HP tidak menumpuk dalam satu hembusan.
/// 2. **Batas encoder per anak** — `childMaxBitrateKbps` (0 = tanpa batas)
///    dan `childScaleDown` membatasi kerja encode tiap link.
///
/// Modul ini murni (tanpa I/O) supaya bisa diuji tanpa WebRTC native.
library;

import 'dart:async';

/// Kebijakan fan-out chunked.
class RelayFanoutPolicy {
  const RelayFanoutPolicy({
    this.chunkSize = 4,
    this.chunkInterval = const Duration(milliseconds: 500),
    this.childMaxBitrateKbps = 2000,
    this.childScaleDown = 1.0,
  });

  /// Jumlah anak per chunk.
  final int chunkSize;

  /// Jeda antar chunk.
  final Duration chunkInterval;

  /// Batas bitrate per link relay (kbps). 0 = pakai default libwebrtc.
  final int childMaxBitrateKbps;

  /// Faktor penurunan resolusi per link relay (2.0 = setengah resolusi).
  final double childScaleDown;

  /// Ukuran chunk yang aman (minimal 1).
  int get effectiveChunkSize => chunkSize < 1 ? 1 : chunkSize;

  RelayFanoutPolicy copyWith({
    int? chunkSize,
    Duration? chunkInterval,
    int? childMaxBitrateKbps,
    double? childScaleDown,
  }) => RelayFanoutPolicy(
    chunkSize: chunkSize ?? this.chunkSize,
    chunkInterval: chunkInterval ?? this.chunkInterval,
    childMaxBitrateKbps: childMaxBitrateKbps ?? this.childMaxBitrateKbps,
    childScaleDown: childScaleDown ?? this.childScaleDown,
  );
}

/// Cuplikan state fan-out untuk log/observability.
class RelayFanoutState {
  const RelayFanoutState({
    this.desired = 0,
    this.admitted = 0,
    this.failed = 0,
    this.pending = 0,
    this.chunksServed = 0,
    this.chunksTotal = 0,
  });

  /// Jumlah anak yang diminta.
  final int desired;

  /// Anak yang link-nya sudah aktif.
  final int admitted;

  /// Anak yang link-nya gagal (tidak dicoba lagi sampai topologi berubah).
  final int failed;

  /// Anak yang belum dilayani.
  final int pending;

  /// Chunk yang sudah dilayani.
  final int chunksServed;

  /// Total chunk yang diperkirakan.
  final int chunksTotal;

  bool get isComplete => pending == 0;

  @override
  String toString() =>
      'RelayFanoutState(desired: $desired, admitted: $admitted, '
      'failed: $failed, pending: $pending, chunks: $chunksServed/$chunksTotal)';
}

/// Bagi daftar anak menjadi chunk berukuran tetap.
///
/// Urutan input dipertahankan (urutan Deterministik → bisa diuji).
/// [chunkSize] <= 0 diperlakukan sebagai 1.
List<List<String>> planRelayChunks(List<String> ids, {required int chunkSize}) {
  final size = chunkSize < 1 ? 1 : chunkSize;
  final chunks = <List<String>>[];
  for (var i = 0; i < ids.length; i += size) {
    final end = (i + size).clamp(0, ids.length);
    chunks.add(ids.sublist(i, end));
  }
  return chunks;
}

/// Pengendali antrean chunk.
///
/// Siklus hidup:
/// 1. [setDesired] memberi tahu anak mana yang harus dilayani.
/// 2. [takeNextChunk] mengambil chunk berikutnya (anak ditandai *in-flight*,
///    supaya tidak diambil dua kali saat sinkronisasi berjalan paralel).
/// 3. [markAdmitted] / [markFailed] menutup status tiap anak.
class RelayFanout {
  RelayFanout({this.policy = const RelayFanoutPolicy()});

  RelayFanoutPolicy policy;

  final Set<String> _desired = {};
  final Set<String> _admitted = {};
  final Set<String> _failed = {};
  final Set<String> _inFlight = {};

  /// Antrean anak yang belum dilayani (urutan masuk).
  final List<String> _pending = [];

  int _chunksServed = 0;

  /// Tentukan anak yang harus dilayani.
  ///
  /// Anak yang sudah dilayani (admitted) atau gagal (failed) tidak diulang;
  /// anak yang masih in-flight juga tidak diantrekan ulang.
  void setDesired(List<String> ids) {
    final wanted = ids.toSet();
    _desired
      ..clear()
      ..addAll(wanted);
    _pending.removeWhere((id) => !wanted.contains(id));
    for (final id in ids) {
      if (_admitted.contains(id) ||
          _failed.contains(id) ||
          _inFlight.contains(id)) {
        continue;
      }
      if (_pending.contains(id)) continue;
      _pending.add(id);
    }
  }

  /// Ambil chunk berikutnya. Null bila tidak ada yang tersisa.
  List<String>? takeNextChunk() {
    if (_pending.isEmpty) return null;
    final size = policy.effectiveChunkSize;
    final take = size < _pending.length ? size : _pending.length;
    final chunk = _pending.sublist(0, take);
    _pending.removeRange(0, take);
    for (final id in chunk) {
      _inFlight.add(id);
    }
    _chunksServed++;
    return chunk;
  }

  /// Tandai link anak berhasil dibuat.
  void markAdmitted(String id) {
    _inFlight.remove(id);
    _admitted.add(id);
    _pending.remove(id);
  }

  /// Tandai link anak gagal (tidak dicoba lagi sampai topologi berubah).
  void markFailed(String id) {
    _inFlight.remove(id);
    _failed.add(id);
    _pending.remove(id);
  }

  /// Lepaskan status anak (mis. link ditutup tanpa gagal) supaya boleh
  /// dicoba lagi pada sinkronisasi berikutnya.
  void release(String id) {
    _inFlight.remove(id);
    _admitted.remove(id);
    _failed.remove(id);
  }

  /// Anak yang sedang dibuatkan link.
  Set<String> get inFlight => Set.unmodifiable(_inFlight);

  /// Anak yang gagal.
  Set<String> get failed => Set.unmodifiable(_failed);

  /// Anak yang sudah dilayani.
  Set<String> get admitted => Set.unmodifiable(_admitted);

  /// Masih ada anak yang belum dilayani?
  bool get isComplete => _pending.isEmpty;

  /// Bersihkan semua status (mis. sumber berubah atau peran berubah).
  void reset() {
    _desired.clear();
    _admitted.clear();
    _failed.clear();
    _inFlight.clear();
    _pending.clear();
    _chunksServed = 0;
  }

  /// Cuplikan state saat ini.
  RelayFanoutState get state {
    final total = _desired.isEmpty
        ? 0
        : (_desired.length / policy.effectiveChunkSize).ceil();
    return RelayFanoutState(
      desired: _desired.length,
      admitted: _admitted.length,
      failed: _failed.length,
      pending: _pending.length + _inFlight.length,
      chunksServed: _chunksServed,
      chunksTotal: total,
    );
  }
}

/// Penangan satu chunk — membuat link untuk anak-anak di dalam chunk.
typedef RelayChunkHandler = Future<void> Function(List<String> chunk);

/// Pemompa chunk: menjalankan [onChunk] per chunk dengan jeda
/// `chunkInterval` di antaranya.
///
/// Modul ini yang **dipakai produksi** oleh `RelayManager`, jadi perilaku
/// pacing (ukuran chunk, jeda antar chunk, urutan) bisa diuji deterministik
/// tanpa WebRTC native — cukup lewat `fakeAsync`.
///
/// Alur:
/// 1. [desiredProvider] memberi daftar anak yang harus dilayani. Dipanggil
///    ulang **sebelum tiap chunk** supaya topologi yang berubah (anak keluar,
///    linkDrop) langsung tercermin.
/// 2. Satu chunk diambil dari antrean [fanout] dan diteruskan ke [onChunk].
/// 3. Bila masih ada antrean, chunk berikutnya dijadwalkan
///    `chunkInterval` kemudian.
class RelayChunkPump {
  RelayChunkPump({
    RelayFanoutPolicy policy = const RelayFanoutPolicy(),
    required this.desiredProvider,
    required this.onChunk,
  }) : _fanout = RelayFanout(policy: policy);

  final RelayFanout _fanout;

  /// Sumber daftar anak yang harus dilayani (di-refresh tiap chunk).
  final List<String> Function() desiredProvider;

  /// Penangan satu chunk.
  final RelayChunkHandler onChunk;

  Timer? _timer;
  bool _pumping = false;

  /// Antrean & status anak.
  RelayFanout get fanout => _fanout;

  /// Kebijakan aktif (ukuran chunk, jeda, batas encoder).
  RelayFanoutPolicy get policy => _fanout.policy;

  set policy(RelayFanoutPolicy value) => _fanout.policy = value;

  /// Apakah semua anak yang diminta sudah dilayani.
  bool get isComplete => _fanout.isComplete;

  /// Jadwal chunk berikutnya aktif?
  bool get hasScheduledChunk => _timer != null;

  /// Refresh antrean lalu layani **satu** chunk.
  ///
  /// Bila masih ada anak yang menunggu, chunk berikutnya dijadwalkan
  /// `chunkInterval` kemudian.
  Future<void> pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      _fanout.setDesired(desiredProvider());
      final chunk = _fanout.takeNextChunk();
      if (chunk == null) return;
      await onChunk(chunk);
      if (!_fanout.isComplete) _scheduleNext();
    } finally {
      _pumping = false;
    }
  }

  /// Hentikan penjadwalan dan kosongkan antrean (mis. sumber hilang).
  void stop() {
    _timer?.cancel();
    _timer = null;
    _fanout.setDesired(const []);
  }

  /// Hentikan penjadwalan dan reset total (mis. peran berubah).
  void reset() {
    stop();
    _fanout.reset();
  }

  void _scheduleNext() {
    _timer?.cancel();
    _timer = Timer(_fanout.policy.chunkInterval, () {
      _timer = null;
      unawaited(pump());
    });
  }
}
