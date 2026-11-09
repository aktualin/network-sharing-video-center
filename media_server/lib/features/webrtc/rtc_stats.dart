// File ini identik di media_server dan media_remote (seperti ice_filter.dart).
// Ubah keduanya bersamaan.

/// Satu entri laporan `getStats()` dalam bentuk netral (tanpa flutter_webrtc)
/// supaya parser bisa diuji tanpa plugin native.
class StatsEntry {
  const StatsEntry({required this.id, required this.type, required this.values});

  final String id;
  final String type;
  final Map<dynamic, dynamic> values;

  Object? operator [](String key) => values[key];
}

/// Ringkasan satu sampel getStats.
class RtcSample {
  const RtcSample({
    required this.timestampMs,
    this.protocol,
    this.localType,
    this.remoteType,
    this.rttMs,
    this.bytes = 0,
    this.packets = 0,
    this.packetsLost = 0,
    this.fps,
    this.width,
    this.height,
    this.jitterMs,
    this.audioLevel,
  });

  final int timestampMs;

  /// `udp` | `tcp` dari local candidate pasangan terpilih.
  final String? protocol;
  final String? localType;
  final String? remoteType;
  final int? rttMs;

  /// Byte video diterima (server) atau dikirim (remote).
  final int bytes;
  final int packets;
  final int packetsLost;
  final int? fps;
  final int? width;
  final int? height;
  final int? jitterMs;
  final double? audioLevel;

  /// `relay` bila salah satu sisi relay; selain itu tipe local candidate.
  String? get candidateType {
    if (localType == 'relay' || remoteType == 'relay') return 'relay';
    return localType;
  }

  /// Label TransportChip: `UDP host`, `TCP relay`, dst.
  String? get label {
    final p = protocol;
    if (p == null) return null;
    final t = candidateType;
    return t == null ? p.toUpperCase() : '${p.toUpperCase()} $t';
  }
}

num? _num(Object? v) => v is num ? v : (v is String ? num.tryParse(v) : null);

bool _isTrue(Object? v) => v == true || v == 'true';

/// Ambil pasangan candidate aktif. Utamakan `selected`, lalu
/// `nominated` + `succeeded`; bila banyak, ambil byte terbanyak (docs/07).
StatsEntry? selectedPair(List<StatsEntry> reports) {
  final byId = {for (final r in reports) r.id: r};

  // Chrome/libwebrtc: transport.selectedCandidatePairId paling akurat.
  for (final r in reports.where((r) => r.type == 'transport')) {
    final id = r['selectedCandidatePairId'];
    if (id is String && byId[id] != null) return byId[id];
  }

  final pairs = reports.where((r) => r.type == 'candidate-pair').toList();
  final selected = pairs.where((p) => _isTrue(p['selected'])).toList();
  final candidates = selected.isNotEmpty
      ? selected
      : pairs
          .where((p) => _isTrue(p['nominated']) && p['state'] == 'succeeded')
          .toList();
  if (candidates.isEmpty) return null;
  int bytesOf(StatsEntry p) =>
      ((_num(p['bytesReceived']) ?? 0) + (_num(p['bytesSent']) ?? 0)).toInt();
  candidates.sort((a, b) => bytesOf(b).compareTo(bytesOf(a)));
  return candidates.first;
}

/// Parse laporan getStats. [inbound] true untuk penerima (server),
/// false untuk pengirim (remote, memakai `outbound-rtp`).
RtcSample parseStats(List<StatsEntry> reports, {required bool inbound, int? nowMs}) {
  final byId = {for (final r in reports) r.id: r};
  final pair = selectedPair(reports);
  final local = pair == null ? null : byId[pair['localCandidateId']];
  final remote = pair == null ? null : byId[pair['remoteCandidateId']];
  final rtt = _num(pair?['currentRoundTripTime']);

  final rtpType = inbound ? 'inbound-rtp' : 'outbound-rtp';
  var bytes = 0;
  var packets = 0;
  var lost = 0;
  int? fps;
  int? width;
  int? height;
  int? jitterMs;
  double? audioLevel;

  for (final r in reports.where((r) => r.type == rtpType)) {
    final kind = r['kind'] ?? r['mediaType'];
    if (kind == 'audio') {
      final level = _num(r['audioLevel']);
      if (level != null) audioLevel = level.toDouble();
      continue;
    }
    if (kind != 'video') continue;
    bytes += (_num(inbound ? r['bytesReceived'] : r['bytesSent']) ?? 0).toInt();
    packets += (_num(inbound ? r['packetsReceived'] : r['packetsSent']) ?? 0).toInt();
    lost += (_num(r['packetsLost']) ?? 0).toInt();
    fps ??= _num(r['framesPerSecond'])?.round();
    width ??= _num(r['frameWidth'])?.toInt();
    height ??= _num(r['frameHeight'])?.toInt();
    final jitter = _num(r['jitter']);
    if (jitter != null) jitterMs ??= (jitter * 1000).round();
  }

  // Pengirim: packetsLost dilaporkan penerima lewat remote-inbound-rtp.
  if (!inbound) {
    for (final r in reports.where((r) => r.type == 'remote-inbound-rtp')) {
      if ((r['kind'] ?? r['mediaType']) != 'video') continue;
      lost += (_num(r['packetsLost']) ?? 0).toInt();
    }
  }

  return RtcSample(
    timestampMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    protocol: local?['protocol'] as String?,
    localType: local?['candidateType'] as String?,
    remoteType: remote?['candidateType'] as String?,
    rttMs: rtt == null ? null : (rtt * 1000).round(),
    bytes: bytes,
    packets: packets,
    packetsLost: lost,
    fps: fps,
    width: width,
    height: height,
    jitterMs: jitterMs,
    audioLevel: audioLevel,
  );
}

/// Bitrate (kbps) dan loss (%) antara dua sampel berurutan.
({int? bitrateKbps, double? lossPct}) deltaBetween(RtcSample? prev, RtcSample next) {
  if (prev == null) return (bitrateKbps: null, lossPct: null);
  final dtMs = next.timestampMs - prev.timestampMs;
  if (dtMs <= 0) return (bitrateKbps: null, lossPct: null);
  final dBytes = next.bytes - prev.bytes;
  // Penghitung mundur berarti PC baru / ICE restart: mulai ulang.
  if (dBytes < 0) return (bitrateKbps: null, lossPct: null);
  final kbps = (dBytes * 8 / dtMs).round(); // bit/ms == kbit/s
  final dLost = (next.packetsLost - prev.packetsLost).clamp(0, 1 << 31);
  final dPackets = (next.packets - prev.packets).clamp(0, 1 << 31);
  final total = dLost + dPackets;
  final loss = total == 0 ? 0.0 : dLost * 100 / total;
  return (bitrateKbps: kbps, lossPct: double.parse(loss.toStringAsFixed(1)));
}

/// Payload `stats` (docs/03) dari sampel + delta.
Map<String, dynamic> statsPayload(RtcSample s, RtcSample? prev, {String? streamId}) {
  final d = deltaBetween(prev, s);
  return {
    'streamId': ?streamId,
    'bitrateKbps': ?d.bitrateKbps,
    'fps': ?s.fps,
    'width': ?s.width,
    'height': ?s.height,
    'rttMs': ?s.rttMs,
    'lossPct': ?d.lossPct,
    'jitterMs': ?s.jitterMs,
    'transport': ?s.protocol,
    'candidateType': ?s.candidateType,
    'audioLevel': ?s.audioLevel,
  };
}
