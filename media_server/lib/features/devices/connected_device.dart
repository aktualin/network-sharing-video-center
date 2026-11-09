import '../../core/protocol/protocol.dart';

/// Stream aktif yang dilaporkan sebuah perangkat.
class ActiveStream {
  const ActiveStream({
    required this.streamId,
    required this.kind,
    this.width,
    this.height,
    this.fps,
    this.hasAudio = false,
  });

  final String streamId;
  final StreamKind kind;
  final int? width, height, fps;
  final bool hasAudio;

  String get label => switch (kind) {
        StreamKind.screen => 'Layar',
        StreamKind.camera => 'Kamera',
        StreamKind.mic => 'Mic',
      };

  String get resolution => width != null && height != null ? '${width}x$height' : '—';
}

class ConnectedDevice {
  const ConnectedDevice({
    required this.deviceId,
    required this.name,
    required this.model,
    required this.osVersion,
    required this.appVersion,
    required this.ip,
    required this.role,
    required this.connectedAt,
    required this.lastSeen,
    this.online = true,
    this.capabilities = const {},
    this.wsPingMs,
    this.pingHistory = const [],
    this.missedPings = 0,
    this.lastPingT,
    this.rtcRttMs,
    this.packetLoss,
    this.bitrateKbps,
    this.fps,
    this.resolution,
    this.transport,
    this.candidateType,
    this.activeStreams = const [],
    this.stageStatus = StageStatus.standby,
  });

  final String deviceId;
  final String name;
  final String model;
  final String osVersion;
  final String appVersion;
  final String ip;
  final Role role;
  final DateTime connectedAt;
  final DateTime lastSeen;
  final bool online;
  final Map<String, bool> capabilities;

  /// Rata-rata bergerak 5 sampel.
  final int? wsPingMs;

  /// Riwayat RTT (ms), maks 30 sampel ≈ 60 s pada interval 2 s.
  final List<int> pingHistory;
  final int missedPings;
  final int? lastPingT;

  final int? rtcRttMs;
  final double? packetLoss;
  final int? bitrateKbps;
  final int? fps;
  final String? resolution;

  /// "udp" | "tcp"
  final String? transport;

  /// host | srflx | prflx | relay
  final String? candidateType;

  final List<ActiveStream> activeStreams;
  final StageStatus stageStatus;

  bool get isRelay => candidateType == 'relay';

  ConnectedDevice copyWith({
    String? name,
    String? model,
    String? osVersion,
    String? appVersion,
    String? ip,
    Role? role,
    DateTime? connectedAt,
    DateTime? lastSeen,
    bool? online,
    Map<String, bool>? capabilities,
    int? wsPingMs,
    bool clearWsPing = false,
    List<int>? pingHistory,
    int? missedPings,
    int? lastPingT,
    bool clearLastPing = false,
    int? rtcRttMs,
    double? packetLoss,
    int? bitrateKbps,
    int? fps,
    String? resolution,
    String? transport,
    String? candidateType,
    List<ActiveStream>? activeStreams,
    StageStatus? stageStatus,
  }) =>
      ConnectedDevice(
        deviceId: deviceId,
        name: name ?? this.name,
        model: model ?? this.model,
        osVersion: osVersion ?? this.osVersion,
        appVersion: appVersion ?? this.appVersion,
        ip: ip ?? this.ip,
        role: role ?? this.role,
        connectedAt: connectedAt ?? this.connectedAt,
        lastSeen: lastSeen ?? this.lastSeen,
        online: online ?? this.online,
        capabilities: capabilities ?? this.capabilities,
        wsPingMs: clearWsPing ? null : (wsPingMs ?? this.wsPingMs),
        pingHistory: pingHistory ?? this.pingHistory,
        missedPings: missedPings ?? this.missedPings,
        lastPingT: clearLastPing ? null : (lastPingT ?? this.lastPingT),
        rtcRttMs: rtcRttMs ?? this.rtcRttMs,
        packetLoss: packetLoss ?? this.packetLoss,
        bitrateKbps: bitrateKbps ?? this.bitrateKbps,
        fps: fps ?? this.fps,
        resolution: resolution ?? this.resolution,
        transport: transport ?? this.transport,
        candidateType: candidateType ?? this.candidateType,
        activeStreams: activeStreams ?? this.activeStreams,
        stageStatus: stageStatus ?? this.stageStatus,
      );
}
