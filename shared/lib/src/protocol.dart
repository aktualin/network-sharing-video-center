/// Protokol pesan NSVC v2 — lihat docs/03-protocol.md.
///
/// Satu sumber kebenaran: paket `nsvc_shared`. Kedua app (`media_server` dan
/// `media_remote`) mengimpor dari sini.
library;

import 'dart:convert';

import 'sha256_hex.dart';

/// Versi protokol pada field `v` di amplop.
///
/// v1 → v2 (NSVC v3, skala 100 PC): pesan hub/relay baru, enum `RelayRole`,
/// error code `HUB_UNREACHABLE` / `TOPOLOGY_CONFLICT`. APK dan server harus
/// diperbarui **bersamaan** — versi berbeda saling menolak dengan
/// `UNSUPPORTED_VERSION`.
const int protocolVersion = 2;

/// Panjang maksimum nama alias server (unit UTF-16, sama seperti validasi
/// field lain di protokol).
const int maxServerNameLength = 40;

/// Normalisasi nama alias server: buang karakter kontrol, rapikan spasi, lalu
/// potong ke [maxServerNameLength] tanpa memecah emoji. `null` bila hasilnya
/// kosong.
///
/// Dipakai server (Settings & `server_rename`) dan HP (dialog ganti nama)
/// supaya nama yang disimpan di semua tempat identik.
String? sanitizeServerName(String raw) {
  final cleaned = raw
      .replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) return null;
  final out = StringBuffer();
  for (final rune in cleaned.runes) {
    final ch = String.fromCharCode(rune);
    if (out.length + ch.length > maxServerNameLength) break;
    out.write(ch);
  }
  final result = out.toString().trim();
  return result.isEmpty ? null : result;
}

// ---------------------------------------------------------------------------
// Enum
// ---------------------------------------------------------------------------

enum MessageType {
  hello,
  helloAck('hello_ack'),
  offer,
  answer,
  ice,
  streamStarted('stream_started'),
  streamStop('stream_stop'),
  ping,
  pong,
  stats,
  configUpdate('config_update'),
  qualityRequest('quality_request'),
  stageState('stage_state'),
  showRequest('show_request'),
  showResponse('show_response'),
  control,
  stageCommand('stage_command'),
  stageSnapshot('stage_snapshot'),
  wallpaperSet('wallpaper_set'),
  youtubeOpen('youtube_open'),
  youtubeClose('youtube_close'),
  webOpen('web_open'),
  webClose('web_close'),
  fileUploaded('file_uploaded'),
  kick,
  // v2 — multi-PC, kontrol jendela, resolusi, talkback (audio 2 arah).
  serverInfo('server_info'),
  windowCommand('window_command'),
  windowState('window_state'),
  resolutionRequest('resolution_request'),
  talkbackOffer('talkback_offer'),
  talkbackAnswer('talkback_answer'),
  talkbackIce('talkback_ice'),
  // v3 — hub/relay (skala 100 PC).
  topologyUpdate('topology_update'),
  relayOffer('relay_offer'),
  relayAnswer('relay_answer'),
  relayIce('relay_ice'),
  hubFailover('hub_failover'),
  hubElect('hub_elect'),
  hubHeartbeat('hub_heartbeat'),
  // Nama alias server: HP meminta ganti nama, server mengumumkan ulang lewat
  // `server_info` ke semua HP.
  serverRename('server_rename'),
  error;

  const MessageType([String? wire]) : _wire = wire;
  final String? _wire;
  String get wire => _wire ?? name;

  static MessageType? fromWire(String? s) {
    if (s == null) return null;
    for (final t in values) {
      if (t.wire == s) return t;
    }
    return null;
  }
}

enum Role {
  source,
  operator;

  static Role fromWire(String? s) =>
      values.firstWhere((e) => e.name == s, orElse: () => Role.source);
}

enum StageStatus {
  onAir('on_air'),
  preview,
  standby;

  const StageStatus([String? wire]) : _wire = wire;
  final String? _wire;
  String get wire => _wire ?? name;

  static StageStatus fromWire(String? s) =>
      values.firstWhere((e) => e.wire == s, orElse: () => StageStatus.standby);
}

/// Jenis stream yang bisa dikirim HP.
///
/// Tidak ada `mic`: berbagi mikrofon sebagai sumber terpisah sudah dihapus.
/// Audio mikrofon tetap ikut pada stream layar/kamera.
enum StreamKind {
  screen,
  camera;

  static StreamKind? fromWire(String? s) {
    for (final k in values) {
      if (k.name == s) return k;
    }
    return null;
  }
}

enum ContentType {
  screen,
  camera,
  file,
  image,
  youtube,
  web;

  static ContentType? fromWire(String? s) {
    for (final k in values) {
      if (k.name == s) return k;
    }
    return null;
  }
}

enum QualityProfile {
  low,
  medium,
  high;

  static QualityProfile fromWire(String? s) => values.firstWhere(
    (e) => e.name == s,
    orElse: () => QualityProfile.medium,
  );
}

enum TransportMode {
  auto,
  udpOnly('udp_only'),
  tcpOnly('tcp_only'),
  relayOnly('relay_only');

  const TransportMode([String? wire]) : _wire = wire;
  final String? _wire;
  String get wire => _wire ?? name;

  static TransportMode fromWire(String? s) =>
      values.firstWhere((e) => e.wire == s, orElse: () => TransportMode.auto);
}

enum Transition {
  cut,
  fade;

  static Transition fromWire(String? s) =>
      values.firstWhere((e) => e.name == s, orElse: () => Transition.cut);
}

/// Perintah jendela yang dikirim HP ke server (poin 2).
enum WindowCommand {
  minimize,
  restore,
  query;

  static WindowCommand? fromWire(String? s) {
    if (s == null) return null;
    for (final v in values) {
      if (v.name == s) return v;
    }
    return null;
  }
}

/// State jendela server (dikirim balik ke HP).
enum WindowState {
  normal,
  minimized,
  maximized;

  static WindowState fromWire(String? s) =>
      values.firstWhere((e) => e.name == s, orElse: () => WindowState.normal);
}

/// Preset resolusi capture di sisi HP (poin 11). `auto` = adaptif berdasarkan
/// jumlah PC terhubung (lihat docs/06-stage-layouts.md untuk aturannya).
enum ResolutionPreset {
  auto,
  p480,
  p720,
  p1080;

  /// Lebar video standar untuk preset (atau 0 untuk auto — diisi di runtime).
  int get width {
    switch (this) {
      case ResolutionPreset.auto:
        return 0;
      case ResolutionPreset.p480:
        return 640;
      case ResolutionPreset.p720:
        return 1280;
      case ResolutionPreset.p1080:
        return 1920;
    }
  }

  int get height {
    switch (this) {
      case ResolutionPreset.auto:
        return 0;
      case ResolutionPreset.p480:
        return 480;
      case ResolutionPreset.p720:
        return 720;
      case ResolutionPreset.p1080:
        return 1080;
    }
  }

  static ResolutionPreset fromWire(String? s) => values.firstWhere(
    (e) => e.name == s,
    orElse: () => ResolutionPreset.auto,
  );
}

/// Peran sebuah PC dalam topologi hub/relay (NSVC v3).
///
/// - `none` — PC biasa, tidak jadi bagian tree (default).
/// - `hub` — tier 0: menerima stream dari HP lalu fan-out ke sub-relay.
/// - `subRelay` — tier ≥ 1: menerima dari parent, fan-out ke leaf.
/// - `leaf` — ujung tree: hanya decode & menampilkan.
enum RelayRole {
  none('none'),
  hub('hub'),
  subRelay('sub_relay'),
  leaf('leaf');

  const RelayRole(this.wire);
  final String wire;

  static RelayRole fromWire(String? s) =>
      values.firstWhere((e) => e.wire == s, orElse: () => RelayRole.none);
}

enum ErrorCode {
  badMessage('BAD_MESSAGE'),
  unsupportedVersion('UNSUPPORTED_VERSION'),
  notAuthenticated('NOT_AUTHENTICATED'),
  authFailed('AUTH_FAILED'),
  blocked('BLOCKED'),
  forbidden('FORBIDDEN'),
  limitReached('LIMIT_REACHED'),
  notFound('NOT_FOUND'),
  // v3 — hub/relay.
  hubUnreachable('HUB_UNREACHABLE'),
  topologyConflict('TOPOLOGY_CONFLICT'),
  internal('INTERNAL');

  const ErrorCode(this.wire);
  final String wire;

  static ErrorCode fromWire(String? s) =>
      values.firstWhere((e) => e.wire == s, orElse: () => ErrorCode.internal);
}

// ---------------------------------------------------------------------------
// Exception
// ---------------------------------------------------------------------------

class ProtocolException implements Exception {
  ProtocolException(this.code, this.message);
  final ErrorCode code;
  final String message;

  @override
  String toString() => 'ProtocolException(${code.wire}): $message';
}

// ---------------------------------------------------------------------------
// Amplop
// ---------------------------------------------------------------------------

typedef Json = Map<String, dynamic>;

class SignalMessage {
  SignalMessage({
    required this.type,
    required this.payload,
    String? id,
    this.v = protocolVersion,
    this.token,
  }) : id = id ?? _newId();

  final int v;
  final MessageType type;
  final String id;
  final Json payload;

  /// `sessionToken` dari `hello_ack`. Wajib pada setiap pesan remote → server
  /// setelah `hello_ack` (kecuali `hello`). Pesan server → remote tidak
  /// membawanya. Jangan pernah ditulis ke log.
  final String? token;

  /// Salinan pesan ini (id sama) dengan [token] terpasang.
  SignalMessage withToken(String token) =>
      SignalMessage(type: type, payload: payload, id: id, v: v, token: token);

  static int _counter = 0;
  static String _newId() {
    // Cukup unik per proses; UUID dipakai di layer atas bila dibutuhkan.
    _counter = (_counter + 1) & 0xFFFFFF;
    final t = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    return '$t-${_counter.toRadixString(36)}';
  }

  Json toJson() => {
    'v': v,
    'type': type.wire,
    'id': id,
    'token': ?token,
    'payload': payload,
  };

  String encode() => jsonEncode(toJson());

  /// Parse dan validasi amplop. Melempar [ProtocolException] bila tidak valid.
  static SignalMessage fromJson(Json json) {
    final v = json['v'];
    if (v is! int) {
      throw ProtocolException(ErrorCode.badMessage, 'field "v" wajib int');
    }
    if (v != protocolVersion) {
      throw ProtocolException(
        ErrorCode.unsupportedVersion,
        'versi protokol $v tidak didukung (server memakai v$protocolVersion) — '
        'perbarui APK dan server ke versi yang sama',
      );
    }
    final typeStr = json['type'];
    if (typeStr is! String) {
      throw ProtocolException(
        ErrorCode.badMessage,
        'field "type" wajib string',
      );
    }
    final type = MessageType.fromWire(typeStr);
    if (type == null) {
      throw ProtocolException(
        ErrorCode.badMessage,
        'type "$typeStr" tidak dikenal',
      );
    }
    final id = json['id'];
    if (id is! String || id.isEmpty) {
      throw ProtocolException(ErrorCode.badMessage, 'field "id" wajib string');
    }
    final payload = json['payload'];
    if (payload is! Map) {
      throw ProtocolException(
        ErrorCode.badMessage,
        'field "payload" wajib objek',
      );
    }
    final token = json['token'];
    if (token != null && token is! String) {
      throw ProtocolException(
        ErrorCode.badMessage,
        'field "token" wajib string',
      );
    }
    final msg = SignalMessage(
      v: v,
      type: type,
      id: id,
      payload: Map<String, dynamic>.from(payload),
      token: token as String?,
    );
    msg.validatePayload();
    return msg;
  }

  static SignalMessage decode(String text) {
    final dynamic raw;
    try {
      raw = jsonDecode(text);
    } on FormatException catch (e) {
      throw ProtocolException(
        ErrorCode.badMessage,
        'JSON tidak valid: ${e.message}',
      );
    }
    if (raw is! Map) {
      throw ProtocolException(ErrorCode.badMessage, 'pesan harus objek JSON');
    }
    return fromJson(Map<String, dynamic>.from(raw));
  }

  /// Validasi field wajib per type (ringan; hanya yang kritis).
  void validatePayload() {
    switch (type) {
      case MessageType.hello:
        // `pin` boleh kosong: artinya perangkat tidak mengirim PIN dan hanya
        // mengandalkan pairing memory server (rememberPairing). Selain 4 digit
        // angka, PIN kosong adalah satu-satunya bentuk yang valid.
        _requireString('pin', min: 0, max: 4, pattern: RegExp(r'^(\d{4})?$'));
        _requireString('deviceId', min: 8, max: 64);
        _requireString('name', min: 1, max: 40);
      case MessageType.helloAck:
        _requireString('sessionToken', min: 8);
        _requireString('role');
      case MessageType.offer:
      case MessageType.answer:
        _requireString('streamId');
        _requireString('sdp');
      case MessageType.ice:
        _requireString('streamId');
        _requireString('candidate');
      case MessageType.streamStarted:
        _requireString('streamId');
        if (StreamKind.fromWire(payload['kind'] as String?) == null) {
          throw ProtocolException(ErrorCode.badMessage, 'kind tidak valid');
        }
      case MessageType.streamStop:
        _requireString('streamId');
      case MessageType.ping:
      case MessageType.pong:
        if (payload['t'] is! int) {
          throw ProtocolException(ErrorCode.badMessage, 'field "t" wajib int');
        }
      case MessageType.qualityRequest:
        _requireString('streamId');
        _requireString('profile');
      case MessageType.stageState:
        _requireString('status');
      case MessageType.showResponse:
        if (payload['approved'] is! bool) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"approved" wajib bool',
          );
        }
      case MessageType.control:
        _requireString('sourceId');
        _requireString('action');
      case MessageType.stageCommand:
        _requireString('command');
      case MessageType.wallpaperSet:
        if (payload['fileId'] == null && payload['ok'] == null) {
          throw ProtocolException(ErrorCode.badMessage, 'fileId atau ok wajib');
        }
      case MessageType.youtubeOpen:
      case MessageType.youtubeClose:
        _requireString('videoId', pattern: youtubeIdPattern);
      case MessageType.webOpen:
      case MessageType.webClose:
        _requireString('url', min: 8, max: 2048);
        final uri = Uri.tryParse(payload['url'] as String);
        if (uri == null ||
            !(uri.scheme == 'http' || uri.scheme == 'https') ||
            uri.host.isEmpty) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"url" harus http(s) yang valid',
          );
        }
      case MessageType.fileUploaded:
        _requireString('fileId');
        _requireString('name');
        // Stage 5 — semua field opsional supaya server/APK lama tetap bisa
        // membaca pengumuman biasa. Checksum yang ada wajib berbentuk hex
        // huruf kecil 64 karakter; kalau tidak, node akan menolak berkas
        // yang salah dan menganggapnya rusak.
        final checksum = payload['checksum'];
        if (checksum != null &&
            !isSha256Hex(checksum is String ? checksum : null)) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"checksum" harus SHA-256 hex huruf kecil (64 karakter)',
          );
        }
        _optionalString('sourceHubId');
        _optionalString('from');
        _optionalString('to');
        _optionalString('pullToken');
      case MessageType.error:
        _requireString('code');
      case MessageType.stats:
      case MessageType.configUpdate:
      case MessageType.showRequest:
        // sourceId opsional: berkas (`file:<id>`), YouTube (`yt:<id>`), atau
        // web (`web:<id>`). Stream live tetap memakai streamId perangkat.
        final sourceId = payload['sourceId'];
        if (sourceId != null) {
          if (sourceId is! String ||
              !(SourceId.isFile(sourceId) ||
                  SourceId.isYoutube(sourceId) ||
                  SourceId.isWeb(sourceId)) ||
              sourceId.length > 80) {
            throw ProtocolException(
              ErrorCode.badMessage,
              '"sourceId" harus file:<id>, yt:<videoId>, atau web:<id>',
            );
          }
        }
      case MessageType.serverInfo:
        _requireString('os');
        _requireString('name', min: 1, max: 40);
        // Nama alias server (yang bisa diubah dari PC atau HP). Opsional
        // supaya pesan server lama yang hanya membawa hostname tetap valid.
        if (payload['serverName'] != null) _requireServerName('serverName');
        // Stage 5: build yang mendukung tarik berantai. Opsional karena
        // server lama tidak mengirimnya.
        if (payload['chainUpload'] != null && payload['chainUpload'] is! bool) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"chainUpload" harus bool',
          );
        }
      case MessageType.windowCommand:
        _requireString('command');
      case MessageType.windowState:
        _requireString('state'); // normal | minimized | maximized
      case MessageType.resolutionRequest:
        _requireString('preset'); // auto | p480 | p720 | p1080
      case MessageType.talkbackOffer:
      case MessageType.talkbackAnswer:
        _requireString('streamId');
        _requireString('sdp');
      case MessageType.talkbackIce:
        _requireString('streamId');
        _requireString('candidate');
      case MessageType.topologyUpdate:
        _requireString('hubId');
        if (payload['role'] is! String ||
            !RelayRole.values.any((r) => r.wire == payload['role'])) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"role" harus salah satu dari: '
            '${RelayRole.values.map((r) => r.wire).join(', ')}',
          );
        }
        if (payload['parentId'] != null && payload['parentId'] is! String) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"parentId" harus string',
          );
        }
        final childIds = payload['childIds'];
        if (childIds is! List || childIds.any((e) => e is! String)) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"childIds" harus list string',
          );
        }
        if (payload['tier'] is! int) {
          throw ProtocolException(ErrorCode.badMessage, '"tier" wajib int');
        }
        if (payload['fanOutMax'] is! int ||
            (payload['fanOutMax'] as int) <= 0) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"fanOutMax" wajib int positif',
          );
        }
        // Topology beralamat (Stage 3): hub → satu node lewat HP penerus.
        _optionalString('from');
        _optionalString('to');
        // Backup hub yang di-pin operator (Stage 4), `host:port`.
        _optionalString('backupId');
        // Stage 5: hub siap menerima satu upload lalu menyebarkannya.
        if (payload['chainUpload'] != null && payload['chainUpload'] is! bool) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"chainUpload" harus bool',
          );
        }
        // HP penerus untuk tiap anak (anak → deviceId HP). Wajib ada bila
        // node ini sub-relay: PC tidak punya kanal sinyal ke PC lain.
        final childOwners = payload['childOwners'];
        if (childOwners != null) {
          if (childOwners is! Map ||
              childOwners.entries.any(
                (e) => e.key is! String || e.value is! String,
              )) {
            throw ProtocolException(
              ErrorCode.badMessage,
              '"childOwners" harus map string → string',
            );
          }
        }
      case MessageType.relayOffer:
      case MessageType.relayAnswer:
        _requireString('streamId');
        _requireString('sdp');
        _optionalString('from');
        _optionalString('to');
        // `kind` hanya dikirim di offer (dipakai leaf untuk label sumber).
        final relayKind = payload['kind'];
        if (relayKind != null &&
            (relayKind is! String || StreamKind.fromWire(relayKind) == null)) {
          throw ProtocolException(ErrorCode.badMessage, 'kind tidak valid');
        }
      case MessageType.relayIce:
        _requireString('streamId');
        _requireString('candidate');
        _optionalString('from');
        _optionalString('to');
      case MessageType.hubFailover:
        _requireString('newHubId');
        _requireString('newHubHost', min: 1, max: 255);
        if (payload['newHubPort'] is! int) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"newHubPort" wajib int',
          );
        }
        if (payload['graceDeadlineMs'] is! int) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"graceDeadlineMs" wajib int',
          );
        }
      case MessageType.hubElect:
        _requireString('candidateId');
        if (payload['loadPct'] is! num) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"loadPct" wajib angka',
          );
        }
      case MessageType.hubHeartbeat:
        _requireString('hubId');
        if (payload['seq'] is! int) {
          throw ProtocolException(ErrorCode.badMessage, '"seq" wajib int');
        }
        if (payload['loadPct'] is! num) {
          throw ProtocolException(
            ErrorCode.badMessage,
            '"loadPct" wajib angka',
          );
        }
      case MessageType.serverRename:
        _requireServerName('name');
      case MessageType.stageSnapshot:
      case MessageType.kick:
        break;
    }
  }

  void _requireString(String key, {int min = 1, int? max, RegExp? pattern}) {
    final v = payload[key];
    if (v is! String) {
      throw ProtocolException(
        ErrorCode.badMessage,
        'field "$key" wajib string',
      );
    }
    if (v.length < min) {
      throw ProtocolException(
        ErrorCode.badMessage,
        'field "$key" terlalu pendek',
      );
    }
    if (max != null && v.length > max) {
      throw ProtocolException(
        ErrorCode.badMessage,
        'field "$key" terlalu panjang',
      );
    }
    if (pattern != null && !pattern.hasMatch(v)) {
      throw ProtocolException(
        ErrorCode.badMessage,
        'field "$key" format salah',
      );
    }
  }

  /// Nama alias server: string ≤ [maxServerNameLength] yang tidak kosong
  /// setelah dinormalisasi [sanitizeServerName].
  void _requireServerName(String key) {
    final v = payload[key];
    if (v is! String ||
        v.length > maxServerNameLength ||
        sanitizeServerName(v) == null) {
      throw ProtocolException(
        ErrorCode.badMessage,
        'field "$key" harus nama 1–$maxServerNameLength karakter',
      );
    }
  }

  /// Field opsional: bila ada, harus string tidak kosong.
  void _optionalString(String key) {
    final v = payload[key];
    if (v == null) return;
    if (v is! String || v.isEmpty) {
      throw ProtocolException(
        ErrorCode.badMessage,
        'field "$key" harus string tidak kosong',
      );
    }
  }

  // -------------------------------------------------------------------------
  // Factory per type
  // -------------------------------------------------------------------------

  static final RegExp youtubeIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');

  factory SignalMessage.hello({
    required String pin,
    required String deviceId,
    required String name,
    String? model,
    String? osVersion,
    String? appVersion,
    Map<String, bool> capabilities = const {},
  }) => SignalMessage(
    type: MessageType.hello,
    payload: {
      'pin': pin,
      'deviceId': deviceId,
      'name': name,
      'model': ?model,
      'osVersion': ?osVersion,
      'appVersion': ?appVersion,
      'capabilities': capabilities,
    },
  );

  factory SignalMessage.helloAck({
    required String sessionToken,
    required Role role,
    required String serverName,
    required Json config,
  }) => SignalMessage(
    type: MessageType.helloAck,
    payload: {
      'sessionToken': sessionToken,
      'role': role.name,
      'serverName': serverName,
      'config': config,
    },
  );

  factory SignalMessage.offer({
    required String streamId,
    required String sdp,
  }) => SignalMessage(
    type: MessageType.offer,
    payload: {'streamId': streamId, 'sdp': sdp, 'sdpType': 'offer'},
  );

  factory SignalMessage.answer({
    required String streamId,
    required String sdp,
  }) => SignalMessage(
    type: MessageType.answer,
    payload: {'streamId': streamId, 'sdp': sdp, 'sdpType': 'answer'},
  );

  factory SignalMessage.ice({
    required String streamId,
    required String candidate,
    String? sdpMid,
    int? sdpMLineIndex,
  }) => SignalMessage(
    type: MessageType.ice,
    payload: {
      'streamId': streamId,
      'candidate': candidate,
      'sdpMid': ?sdpMid,
      'sdpMLineIndex': ?sdpMLineIndex,
    },
  );

  factory SignalMessage.streamStarted({
    required String streamId,
    required StreamKind kind,
    int? width,
    int? height,
    int? fps,
    bool hasAudio = false,
  }) => SignalMessage(
    type: MessageType.streamStarted,
    payload: {
      'streamId': streamId,
      'kind': kind.name,
      'width': ?width,
      'height': ?height,
      'fps': ?fps,
      'hasAudio': hasAudio,
    },
  );

  factory SignalMessage.streamStop({
    required String streamId,
    String reason = 'user',
  }) => SignalMessage(
    type: MessageType.streamStop,
    payload: {'streamId': streamId, 'reason': reason},
  );

  factory SignalMessage.ping({int? t}) => SignalMessage(
    type: MessageType.ping,
    payload: {'t': t ?? DateTime.now().millisecondsSinceEpoch},
  );

  factory SignalMessage.pong({required int t, required String replyTo}) =>
      SignalMessage(
        type: MessageType.pong,
        payload: {'t': t, 'replyTo': replyTo},
      );

  factory SignalMessage.stats(Json stats) =>
      SignalMessage(type: MessageType.stats, payload: stats);

  factory SignalMessage.configUpdate({
    required TransportMode transportMode,
    required List<Json> iceServers,
    QualityProfile defaultProfile = QualityProfile.medium,
    bool iceRestart = false,
  }) => SignalMessage(
    type: MessageType.configUpdate,
    payload: {
      'transportMode': transportMode.wire,
      'iceServers': iceServers,
      'defaultProfile': defaultProfile.name,
      'iceRestart': iceRestart,
    },
  );

  factory SignalMessage.qualityRequest({
    required String streamId,
    required QualityProfile profile,
    required int maxBitrateKbps,
    required int maxFps,
    double scaleDown = 1.0,
  }) => SignalMessage(
    type: MessageType.qualityRequest,
    payload: {
      'streamId': streamId,
      'profile': profile.name,
      'maxBitrateKbps': maxBitrateKbps,
      'maxFps': maxFps,
      'scaleDown': scaleDown,
    },
  );

  factory SignalMessage.stageState({
    required StageStatus status,
    required List<Json> slots,
    String? layoutId,
    List<Json> previewSlots = const [],
  }) => SignalMessage(
    type: MessageType.stageState,
    payload: {
      'status': status.wire,
      'slots': slots,
      'layoutId': ?layoutId,
      'previewSlots': previewSlots,
    },
  );

  /// [streamId] untuk stream live perangkat ini; [sourceId] untuk berkas
  /// (`file:<id>`) atau YouTube (`yt:<videoId>`) yang sudah ada di server.
  factory SignalMessage.showRequest({
    String? streamId,
    String? sourceId,
    String? message,
  }) => SignalMessage(
    type: MessageType.showRequest,
    payload: {
      'streamId': ?streamId,
      'sourceId': ?sourceId,
      'message': ?message,
    },
  );

  factory SignalMessage.showResponse({
    required String replyTo,
    required bool approved,
    String? target,
    int? slotIndex,
    String? reason,
  }) => SignalMessage(
    type: MessageType.showResponse,
    payload: {
      'replyTo': replyTo,
      'approved': approved,
      'target': target,
      'slotIndex': ?slotIndex,
      'reason': ?reason,
    },
  );

  factory SignalMessage.control({
    required String sourceId,
    required String action,
    Object? value,
  }) => SignalMessage(
    type: MessageType.control,
    payload: {'sourceId': sourceId, 'action': action, 'value': ?value},
  );

  factory SignalMessage.stageCommand({
    required String command,
    Json args = const {},
  }) => SignalMessage(
    type: MessageType.stageCommand,
    payload: {'command': command, 'args': args},
  );

  factory SignalMessage.stageSnapshot(Json snapshot) =>
      SignalMessage(type: MessageType.stageSnapshot, payload: snapshot);

  factory SignalMessage.wallpaperSet({required String fileId}) => SignalMessage(
    type: MessageType.wallpaperSet,
    payload: {'fileId': fileId},
  );

  factory SignalMessage.wallpaperResult({required bool ok, String? message}) =>
      SignalMessage(
        type: MessageType.wallpaperSet,
        payload: {'ok': ok, 'message': ?message},
      );

  factory SignalMessage.youtubeOpen({required String videoId, String? title}) =>
      SignalMessage(
        type: MessageType.youtubeOpen,
        payload: {'videoId': videoId, 'title': ?title},
      );

  factory SignalMessage.youtubeClose({required String videoId}) =>
      SignalMessage(
        type: MessageType.youtubeClose,
        payload: {'videoId': videoId},
      );

  factory SignalMessage.webOpen({required String url, String? title}) =>
      SignalMessage(
        type: MessageType.webOpen,
        payload: {'url': url, 'title': ?title},
      );

  factory SignalMessage.webClose({required String url}) =>
      SignalMessage(type: MessageType.webClose, payload: {'url': url});

  /// Berkas baru tersedia.
  ///
  /// Tanpa `to` = broadcast ke semua HP (perilaku v1/v2). Dengan `to` =
  /// perintah tarik berantai untuk satu PC (Stage 5); pesan dititipkan lewat
  /// HP pemilik PC tujuan dan `from` **tidak** boleh ditulis ulang karena
  /// dipakai PC tujuan untuk mencocokkan induknya.
  factory SignalMessage.fileUploaded({
    required String fileId,
    required String name,
    required int size,
    required ContentType type,
    String? uploaderDeviceId,
    String? checksum,
    String? sourceHubId,
    String? from,
    String? to,
    String? pullToken,
  }) => SignalMessage(
    type: MessageType.fileUploaded,
    payload: {
      'fileId': fileId,
      'name': name,
      'size': size,
      'type': type.name,
      'uploaderDeviceId': ?uploaderDeviceId,
      // SHA-256 hex huruf kecil. Ada di semua pengumuman Stage 5; hilang pada
      // server lama sehingga HP memakai pengelompokan lama.
      'checksum': ?checksum,
      // `host:port` hub asal rantai (dipertahankan di setiap hop).
      'sourceHubId': ?sourceHubId,
      // Alamat induk pengirim (untuk validasi PC tujuan) & tujuan beralamat.
      'from': ?from,
      'to': ?to,
      // Token tarik berumur pendek untuk `GET /api/files/<fileId>`.
      'pullToken': ?pullToken,
    },
  );

  factory SignalMessage.kick({String reason = 'operator'}) =>
      SignalMessage(type: MessageType.kick, payload: {'reason': reason});

  // -- v2 --------------------------------------------------------------------

  /// [name] = hostname PC (dipakai pencocokan alamat hub), [serverName] =
  /// nama alias yang ditampilkan di semua HP.
  factory SignalMessage.serverInfo({
    required String os,
    required String name,
    String? serverName,
    String? macAddress,
    String? version,
    bool? chainUpload,
  }) => SignalMessage(
    type: MessageType.serverInfo,
    payload: {
      'os': os,
      'name': name,
      'serverName': ?serverName,
      'macAddress': ?macAddress,
      'version': ?version,
      // Build ini mendukung tarik berantai (Stage 5). HP hanya meng-upload
      // sekali bila **semua** PC yang terhubung mengumumkannya.
      'chainUpload': ?chainUpload,
    },
  );

  /// HP meminta server memakai nama alias baru. Server menyimpannya lalu
  /// mengirim `server_info` ke **semua** HP (termasuk pengirim).
  factory SignalMessage.serverRename({required String name}) => SignalMessage(
    type: MessageType.serverRename,
    payload: {'name': name},
  );

  factory SignalMessage.windowCommand({required WindowCommand command}) =>
      SignalMessage(
        type: MessageType.windowCommand,
        payload: {'command': command.name},
      );

  factory SignalMessage.windowState({required WindowState state}) =>
      SignalMessage(
        type: MessageType.windowState,
        payload: {'state': state.name},
      );

  factory SignalMessage.resolutionRequest({required ResolutionPreset preset}) =>
      SignalMessage(
        type: MessageType.resolutionRequest,
        payload: {'preset': preset.name},
      );

  factory SignalMessage.talkbackOffer({
    required String streamId,
    required String sdp,
  }) => SignalMessage(
    type: MessageType.talkbackOffer,
    payload: {'streamId': streamId, 'sdp': sdp},
  );

  factory SignalMessage.talkbackAnswer({
    required String streamId,
    required String sdp,
  }) => SignalMessage(
    type: MessageType.talkbackAnswer,
    payload: {'streamId': streamId, 'sdp': sdp},
  );

  factory SignalMessage.talkbackIce({
    required String streamId,
    required String candidate,
    String? sdpMid,
    int? sdpMLineIndex,
  }) => SignalMessage(
    type: MessageType.talkbackIce,
    payload: {
      'streamId': streamId,
      'candidate': candidate,
      'sdpMid': ?sdpMid,
      'sdpMLineIndex': ?sdpMLineIndex,
    },
  );

  factory SignalMessage.error({
    required ErrorCode code,
    required String message,
    String? replyTo,
    Json extra = const {},
    int? v,
  }) => SignalMessage(
    type: MessageType.error,
    payload: {
      'code': code.wire,
      'message': message,
      'replyTo': ?replyTo,
      ...extra,
    },
    v: v ?? protocolVersion,
  );

  // -- v3 — hub/relay (skala 100 PC) ----------------------------------------

  /// Bentuk tree & peran node saat ini.
  ///
  /// Dikirim hub → sub-relay/leaf dan hub → HP setiap kali set anak berubah.
  /// [parentId] null untuk hub (lapis 0).
  factory SignalMessage.topologyUpdate({
    required String hubId,
    required RelayRole role,
    String? parentId,
    List<String> childIds = const [],
    int tier = 0,
    int fanOutMax = 20,
    String? from,
    String? to,
    Map<String, String> childOwners = const {},
    String? backupId,
    bool? chainUpload,
  }) => SignalMessage(
    type: MessageType.topologyUpdate,
    payload: {
      'hubId': hubId,
      'role': role.wire,
      'parentId': ?parentId,
      'childIds': childIds,
      'tier': tier,
      'fanOutMax': fanOutMax,
      // `from`/`to` hanya diisi untuk penugasan beralamat (Stage 3).
      'from': ?from,
      'to': ?to,
      if (childOwners.isNotEmpty) 'childOwners': childOwners,
      // `host:port` backup hub yang di-pin operator (Stage 4). Diumumkan hub
      // di pesan peran supaya HP bisa langsung mempromosikannya saat hub
      // berhenti mengirim heartbeat.
      'backupId': ?backupId,
      // Stage 5: hub siap menerima satu upload lalu menyebarkannya. False/absen
      // berarti HP harus tetap meng-upload ke semua PC (mesh).
      'chainUpload': ?chainUpload,
    },
  );

  /// SDP offer untuk link relay (parent → anak).
  ///
  /// Dipakai terpisah dari `offer` supaya server tahu ini stream relay,
  /// bukan sumber dari HP.
  factory SignalMessage.relayOffer({
    required String streamId,
    required String sdp,
    String? from,
    String? to,
    String? kind,
  }) => SignalMessage(
    type: MessageType.relayOffer,
    payload: {
      'streamId': streamId,
      'sdp': sdp,
      'sdpType': 'offer',
      'kind': ?kind,
      'from': ?from,
      'to': ?to,
    },
  );

  /// SDP answer untuk link relay.
  factory SignalMessage.relayAnswer({
    required String streamId,
    required String sdp,
    String? from,
    String? to,
  }) => SignalMessage(
    type: MessageType.relayAnswer,
    payload: {
      'streamId': streamId,
      'sdp': sdp,
      'sdpType': 'answer',
      'from': ?from,
      'to': ?to,
    },
  );

  /// ICE candidate untuk link relay.
  factory SignalMessage.relayIce({
    required String streamId,
    required String candidate,
    String? sdpMid,
    int? sdpMLineIndex,
    String? from,
    String? to,
  }) => SignalMessage(
    type: MessageType.relayIce,
    payload: {
      'streamId': streamId,
      'candidate': candidate,
      'sdpMid': ?sdpMid,
      'sdpMLineIndex': ?sdpMLineIndex,
      'from': ?from,
      'to': ?to,
    },
  );

  /// Broadcast hub baru terpilih setelah failover.
  ///
  /// [graceDeadlineMs] = lama waktu node lama masih boleh melayani
  /// (0 = langsung berhenti).
  factory SignalMessage.hubFailover({
    required String newHubId,
    required String newHubHost,
    required int newHubPort,
    int graceDeadlineMs = 0,
  }) => SignalMessage(
    type: MessageType.hubFailover,
    payload: {
      'newHubId': newHubId,
      'newHubHost': newHubHost,
      'newHubPort': newHubPort,
      'graceDeadlineMs': graceDeadlineMs,
    },
  );

  /// Usulan kandidat hub (dipakai Stage 4).
  factory SignalMessage.hubElect({
    required String candidateId,
    required double loadPct,
  }) => SignalMessage(
    type: MessageType.hubElect,
    payload: {'candidateId': candidateId, 'loadPct': loadPct},
  );

  /// Heartbeat hub — dikirim tiap ~500 ms ke semua node & HP.
  factory SignalMessage.hubHeartbeat({
    required String hubId,
    required int seq,
    required double loadPct,
  }) => SignalMessage(
    type: MessageType.hubHeartbeat,
    payload: {'hubId': hubId, 'seq': seq, 'loadPct': loadPct},
  );

  // -------------------------------------------------------------------------
  // Helper akses payload
  // -------------------------------------------------------------------------

  String? str(String key) =>
      payload[key] is String ? payload[key] as String : null;
  int? integer(String key) {
    final v = payload[key];
    if (v is int) return v;
    if (v is double) return v.round();
    return null;
  }

  double? dbl(String key) {
    final v = payload[key];
    if (v is num) return v.toDouble();
    return null;
  }

  bool? boolean(String key) =>
      payload[key] is bool ? payload[key] as bool : null;
  Json? obj(String key) {
    final v = payload[key];
    return v is Map ? Map<String, dynamic>.from(v) : null;
  }

  List<Json> objList(String key) {
    final v = payload[key];
    if (v is! List) return const [];
    return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  @override
  String toString() => 'SignalMessage(${type.wire}, id=$id)';
}

/// Sumber konten: `"<deviceId>:<streamId>"` untuk live, `"file:<id>"`,
/// `"yt:<videoId>"`, `"web:<id>"`.
class SourceId {
  static String live(String deviceId, String streamId) => '$deviceId:$streamId';
  static String file(String fileId) => 'file:$fileId';
  static String youtube(String videoId) => 'yt:$videoId';
  static String web(String id) => 'web:$id';

  static bool isLive(String sourceId) =>
      !sourceId.startsWith('file:') &&
      !sourceId.startsWith('yt:') &&
      !sourceId.startsWith('web:');
  static bool isFile(String sourceId) => sourceId.startsWith('file:');
  static bool isYoutube(String sourceId) => sourceId.startsWith('yt:');
  static bool isWeb(String sourceId) => sourceId.startsWith('web:');

  /// deviceId dari sourceId live; null untuk file/yt.
  static String? deviceOf(String sourceId) {
    if (!isLive(sourceId)) return null;
    final i = sourceId.indexOf(':');
    return i < 0 ? null : sourceId.substring(0, i);
  }

  static String? streamOf(String sourceId) {
    if (!isLive(sourceId)) return null;
    final i = sourceId.indexOf(':');
    return i < 0 ? null : sourceId.substring(i + 1);
  }
}
