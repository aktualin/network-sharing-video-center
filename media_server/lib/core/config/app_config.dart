import '../protocol/protocol.dart';

/// Port HTTP + WebSocket default.
///
/// Sengaja **bukan** port umum (8080/8000/3000/5000) supaya tidak bentrok
/// dengan aplikasi lain di PC yang sama. Dipilih di rentang 32768–49151:
/// di bawah rentang ephemeral Windows/macOS (49152–65535) sehingga tidak
/// pernah direbut OS untuk koneksi keluar, sekaligus jauh dari relay TURN
/// (49160–49200) dan mDNS (5353). Bisa diubah di Pengaturan; bila port
/// terpakai, `ServerService` otomatis mencari port bebas berikutnya.
const int kDefaultPort = 45678;

/// Batas pencarian port bebas saat port pilihan sedang dipakai.
const int kPortProbeLimit = 20;

class IceServerConfig {
  const IceServerConfig({required this.urls, this.username, this.credential});

  final List<String> urls;
  final String? username;
  final String? credential;

  bool get isTurn =>
      urls.any((u) => u.startsWith('turn:') || u.startsWith('turns:'));

  Map<String, dynamic> toJson() => {
    'urls': urls,
    'username': ?username,
    'credential': ?credential,
  };

  factory IceServerConfig.fromJson(Map<String, dynamic> j) => IceServerConfig(
    urls: (j['urls'] as List?)?.cast<String>() ?? const [],
    username: j['username'] as String?,
    credential: j['credential'] as String?,
  );

  IceServerConfig copyWith({
    List<String>? urls,
    String? username,
    String? credential,
  }) => IceServerConfig(
    urls: urls ?? this.urls,
    username: username ?? this.username,
    credential: credential ?? this.credential,
  );
}

class QualityProfileSpec {
  const QualityProfileSpec({
    required this.width,
    required this.height,
    required this.fps,
    required this.kbps,
  });

  final int width, height, fps, kbps;

  Map<String, dynamic> toJson() => {
    'w': width,
    'h': height,
    'fps': fps,
    'kbps': kbps,
  };
  factory QualityProfileSpec.fromJson(Map<String, dynamic> j) =>
      QualityProfileSpec(
        width: j['w'] as int,
        height: j['h'] as int,
        fps: j['fps'] as int,
        kbps: j['kbps'] as int,
      );
}

const defaultProfiles = <QualityProfile, QualityProfileSpec>{
  QualityProfile.low: QualityProfileSpec(
    width: 854,
    height: 480,
    fps: 20,
    kbps: 600,
  ),
  QualityProfile.medium: QualityProfileSpec(
    width: 1280,
    height: 720,
    fps: 30,
    kbps: 1500,
  ),
  QualityProfile.high: QualityProfileSpec(
    width: 1920,
    height: 1080,
    fps: 30,
    kbps: 3500,
  ),
};

class AppConfig {
  const AppConfig({
    this.serverName = '',
    this.port = kDefaultPort,
    this.accentColor = 0xFF0078D4,
    this.transportMode = TransportMode.auto,
    // Default LAN-only: tanpa STUN/TURN eksternal. Host candidate cukup
    // untuk jaringan lokal. STUN/TURN ditambahkan lewat halaman Jaringan (B10.1).
    this.iceServers = const [],
    this.defaultProfile = QualityProfile.medium,
    this.budgetKbps = 25000,
    this.maxStreams = 9,
    // Relay hub (NSVC v3, Stage 3): PC ini menjadi hub tree relay.
    this.relayHubEnabled = false,
    this.maxRelayLeaves = 20,
    // Fan-out chunked (NSVC v3): anak dilayani per chunk + batas encoder
    // per link supaya hub tidak menjadi bottleneck mendadak.
    this.relayChunkSize = 4,
    this.relayChunkIntervalMs = 500,
    this.relayChildBitrateKbps = 2000,
    this.relayChildScaleDown = 1.0,
    // Backup hub (Stage 4): `host:port` PC yang dipromosikan HP bila hub ini
    // berhenti mengirim heartbeat. Null = tanpa backup (kembali ke mesh).
    this.relayBackupHubId,
    this.pauseHidden = false,
    this.autoApproveShowRequest = true,
    this.autoFill = false,
    this.lostGraceSec = 10,
    this.labelsOnOutput = false,
    this.rememberPairing = true,
    this.maxRenderers = 16,
    this.blockedDevices = const {},
    this.operatorDevices = const {},
    this.deviceNames = const {},
    this.pairedDevices = const {},
  });

  final String serverName;
  final int port;
  final int accentColor;
  final TransportMode transportMode;
  final List<IceServerConfig> iceServers;
  final QualityProfile defaultProfile;
  final int budgetKbps;
  final int maxStreams;

  /// PC ini berperan hub relay (meneruskan stream HP ke PC lain).
  ///
  /// Default mati: perilaku v2 (mesh) tetap dipakai sampai operator
  /// menyalakannya di halaman Jaringan.
  final bool relayHubEnabled;

  /// Batas anak langsung per node relay (fan-out). Berbeda dari [maxStreams]
  /// (batas stream masuk dari HP). Default 20 → 100 PC cukup 2 lapis.
  final int maxRelayLeaves;

  /// `host:port` PC cadangan yang dipromosikan HP saat hub ini mati.
  ///
  /// Dipilih manual oleh operator (belum ada election dinamis). Null = tanpa
  /// backup: HP kembali ke mesh setelah heartbeat hilang.
  final String? relayBackupHubId;

  /// Jumlah anak relay yang dilayani **per chunk**.
  ///
  /// Fan-out besar dilayani bertahap supaya ramp CPU/uplink di hub dan
  /// beban SDP/ICE ke HP tidak menumpuk dalam satu hembusan.
  final int relayChunkSize;

  /// Jeda antar chunk fan-out (ms).
  final int relayChunkIntervalMs;

  /// Batas bitrate per link relay (kbps). 0 = pakai default libwebrtc.
  ///
  /// Menurunkan batas ini memangkas kerja encode tiap anak (CPU) dan uplink
  /// hub (bandwidth) — dua bottleneck utama relay.
  final int relayChildBitrateKbps;

  /// Faktor penurunan resolusi per link relay (2.0 = setengah resolusi).
  final double relayChildScaleDown;

  final bool pauseHidden;
  final bool autoApproveShowRequest;
  final bool autoFill;
  final int lostGraceSec;
  final bool labelsOnOutput;
  final bool rememberPairing;
  final int maxRenderers;
  final Set<String> blockedDevices;
  final Set<String> operatorDevices;
  final Map<String, String> deviceNames;

  /// deviceId → epoch ms terakhir pairing berhasil (untuk rememberPairing).
  final Map<String, int> pairedDevices;

  bool get needsTurnWarning =>
      (transportMode == TransportMode.tcpOnly ||
          transportMode == TransportMode.relayOnly) &&
      !iceServers.any((s) => s.isTurn);

  Map<String, dynamic> toJson() => {
    'serverName': serverName,
    'port': port,
    'accentColor': accentColor,
    'transportMode': transportMode.wire,
    'iceServers': iceServers.map((e) => e.toJson()).toList(),
    'defaultProfile': defaultProfile.name,
    'budgetKbps': budgetKbps,
    'maxStreams': maxStreams,
    'relayHubEnabled': relayHubEnabled,
    'maxRelayLeaves': maxRelayLeaves,
    'relayBackupHubId': ?relayBackupHubId,
    'relayChunkSize': relayChunkSize,
    'relayChunkIntervalMs': relayChunkIntervalMs,
    'relayChildBitrateKbps': relayChildBitrateKbps,
    'relayChildScaleDown': relayChildScaleDown,
    'pauseHidden': pauseHidden,
    'autoApproveShowRequest': autoApproveShowRequest,
    'autoFill': autoFill,
    'lostGraceSec': lostGraceSec,
    'labelsOnOutput': labelsOnOutput,
    'rememberPairing': rememberPairing,
    'maxRenderers': maxRenderers,
    'blockedDevices': blockedDevices.toList(),
    'operatorDevices': operatorDevices.toList(),
    'deviceNames': deviceNames,
    'pairedDevices': pairedDevices,
  };

  factory AppConfig.fromJson(Map<String, dynamic> j) {
    const d = AppConfig();
    return AppConfig(
      serverName: j['serverName'] as String? ?? d.serverName,
      port: j['port'] as int? ?? d.port,
      accentColor: j['accentColor'] as int? ?? d.accentColor,
      transportMode: TransportMode.fromWire(j['transportMode'] as String?),
      iceServers:
          (j['iceServers'] as List?)
              ?.whereType<Map>()
              .map(
                (e) => IceServerConfig.fromJson(Map<String, dynamic>.from(e)),
              )
              .toList() ??
          d.iceServers,
      defaultProfile: QualityProfile.fromWire(j['defaultProfile'] as String?),
      budgetKbps: j['budgetKbps'] as int? ?? d.budgetKbps,
      maxStreams: j['maxStreams'] as int? ?? d.maxStreams,
      relayHubEnabled: j['relayHubEnabled'] as bool? ?? d.relayHubEnabled,
      maxRelayLeaves: j['maxRelayLeaves'] as int? ?? d.maxRelayLeaves,
      relayBackupHubId: j['relayBackupHubId'] as String? ?? d.relayBackupHubId,
      relayChunkSize: j['relayChunkSize'] as int? ?? d.relayChunkSize,
      relayChunkIntervalMs:
          j['relayChunkIntervalMs'] as int? ?? d.relayChunkIntervalMs,
      relayChildBitrateKbps:
          j['relayChildBitrateKbps'] as int? ?? d.relayChildBitrateKbps,
      relayChildScaleDown:
          (j['relayChildScaleDown'] as num?)?.toDouble() ??
          d.relayChildScaleDown,
      pauseHidden: j['pauseHidden'] as bool? ?? d.pauseHidden,
      autoApproveShowRequest:
          j['autoApproveShowRequest'] as bool? ?? d.autoApproveShowRequest,
      autoFill: j['autoFill'] as bool? ?? d.autoFill,
      lostGraceSec: j['lostGraceSec'] as int? ?? d.lostGraceSec,
      labelsOnOutput: j['labelsOnOutput'] as bool? ?? d.labelsOnOutput,
      rememberPairing: j['rememberPairing'] as bool? ?? d.rememberPairing,
      maxRenderers: j['maxRenderers'] as int? ?? d.maxRenderers,
      blockedDevices:
          (j['blockedDevices'] as List?)?.cast<String>().toSet() ?? const {},
      operatorDevices:
          (j['operatorDevices'] as List?)?.cast<String>().toSet() ?? const {},
      deviceNames:
          (j['deviceNames'] as Map?)?.cast<String, String>() ?? const {},
      pairedDevices:
          (j['pairedDevices'] as Map?)?.cast<String, int>() ?? const {},
    );
  }

  AppConfig copyWith({
    String? serverName,
    int? port,
    int? accentColor,
    TransportMode? transportMode,
    List<IceServerConfig>? iceServers,
    QualityProfile? defaultProfile,
    int? budgetKbps,
    int? maxStreams,
    bool? relayHubEnabled,
    int? maxRelayLeaves,
    String? relayBackupHubId,
    bool clearRelayBackupHub = false,
    int? relayChunkSize,
    int? relayChunkIntervalMs,
    int? relayChildBitrateKbps,
    double? relayChildScaleDown,
    bool? pauseHidden,
    bool? autoApproveShowRequest,
    bool? autoFill,
    int? lostGraceSec,
    bool? labelsOnOutput,
    bool? rememberPairing,
    int? maxRenderers,
    Set<String>? blockedDevices,
    Set<String>? operatorDevices,
    Map<String, String>? deviceNames,
    Map<String, int>? pairedDevices,
  }) => AppConfig(
    serverName: serverName ?? this.serverName,
    port: port ?? this.port,
    accentColor: accentColor ?? this.accentColor,
    transportMode: transportMode ?? this.transportMode,
    iceServers: iceServers ?? this.iceServers,
    defaultProfile: defaultProfile ?? this.defaultProfile,
    budgetKbps: budgetKbps ?? this.budgetKbps,
    maxStreams: maxStreams ?? this.maxStreams,
    relayHubEnabled: relayHubEnabled ?? this.relayHubEnabled,
    maxRelayLeaves: maxRelayLeaves ?? this.maxRelayLeaves,
    relayBackupHubId: clearRelayBackupHub
        ? null
        : (relayBackupHubId ?? this.relayBackupHubId),
    relayChunkSize: relayChunkSize ?? this.relayChunkSize,
    relayChunkIntervalMs: relayChunkIntervalMs ?? this.relayChunkIntervalMs,
    relayChildBitrateKbps: relayChildBitrateKbps ?? this.relayChildBitrateKbps,
    relayChildScaleDown: relayChildScaleDown ?? this.relayChildScaleDown,
    pauseHidden: pauseHidden ?? this.pauseHidden,
    autoApproveShowRequest:
        autoApproveShowRequest ?? this.autoApproveShowRequest,
    autoFill: autoFill ?? this.autoFill,
    lostGraceSec: lostGraceSec ?? this.lostGraceSec,
    labelsOnOutput: labelsOnOutput ?? this.labelsOnOutput,
    rememberPairing: rememberPairing ?? this.rememberPairing,
    maxRenderers: maxRenderers ?? this.maxRenderers,
    blockedDevices: blockedDevices ?? this.blockedDevices,
    operatorDevices: operatorDevices ?? this.operatorDevices,
    deviceNames: deviceNames ?? this.deviceNames,
    pairedDevices: pairedDevices ?? this.pairedDevices,
  );

  /// Bagian config yang dikirim ke remote lewat `hello_ack.config` / `config_update`.
  Map<String, dynamic> toRemoteConfig() => {
    'transportMode': transportMode.wire,
    'iceServers': iceServers.map((e) => e.toJson()).toList(),
    'defaultProfile': defaultProfile.name,
    'maxStreams': maxStreams,
  };
}
