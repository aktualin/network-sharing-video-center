import 'dart:async';
import 'dart:convert';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/config/session_store.dart';
import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../stage/stage_status.dart';
import '../upload/upload_service.dart';
import '../stage/studio_snapshot.dart';
import 'connection_state.dart';

/// Config yang dikirim server lewat `config_update`.
class RemoteConfig {
  const RemoteConfig({
    this.transportMode = TransportMode.auto,
    this.iceServers = const [],
    this.defaultProfile = QualityProfile.medium,
    this.maxStreams = 4,
  });

  final TransportMode transportMode;
  final List<Json> iceServers;
  final QualityProfile defaultProfile;
  final int maxStreams;

  static RemoteConfig fromJson(Map<String, dynamic> json) => RemoteConfig(
        transportMode: TransportMode.fromWire(json['transportMode'] as String?),
        iceServers: (json['iceServers'] as List?)
                ?.whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList() ??
            const [],
        defaultProfile: QualityProfile.fromWire(json['defaultProfile'] as String?),
        maxStreams: json['maxStreams'] is int ? json['maxStreams'] as int : 4,
      );
}

class RemoteConfigNotifier extends Notifier<RemoteConfig> {
  @override
  RemoteConfig build() => const RemoteConfig();

  void apply(Map<String, dynamic> json) => state = RemoteConfig.fromJson(json);
}

final remoteConfigProvider =
    NotifierProvider<RemoteConfigNotifier, RemoteConfig>(RemoteConfigNotifier.new);

/// Klien WebSocket ke server: pairing PIN, heartbeat, reconnect backoff.
class SignalingClient extends Notifier<SignalingStatus> {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _reconnectTimer;
  Timer? _countdownTimer;

  String? _host;
  int? _port;
  String? _pin;
  String? _token;
  Role? _role;

  /// True setelah `hello_ack` diterima pada koneksi saat ini.
  bool _sessionReady = false;
  int _attempt = 0;

  /// Handler per tipe pesan, dipakai fitur lain (WebRTC, studio, upload).
  final Map<MessageType, void Function(SignalMessage msg)> _handlers = {};

  /// Backoff reconnect dalam detik: 1, 2, 5, lalu 10 terus.
  static const backoffSeconds = [1, 2, 5, 10];

  /// Jeda (detik) sebelum percobaan ke-[attempt] (mulai 1): 1, 2, 5, lalu 10.
  static int backoffFor(int attempt) =>
      backoffSeconds[(attempt - 1).clamp(0, backoffSeconds.length - 1)];

  @override
  SignalingStatus build() {
    ref.keepAlive();
    ref.onDispose(() => _teardown());
    return const SignalingStatus();
  }

  AppLogger get _log => ref.read(appLoggerProvider);
  SessionStore get _session => ref.read(sessionStoreProvider);

  // -------------------------------------------------------------------------
  // Koneksi
  // -------------------------------------------------------------------------

  /// Hubungkan ke server. [pin] dipakai untuk pairing.
  Future<bool> connect({
    required String host,
    required int port,
    required String pin,
  }) async {
    await _teardown();
    _host = host;
    _port = port;
    _pin = pin;
    _attempt = 0;
    state = SignalingStatus(
      phase: ConnectionPhase.connecting,
      host: host,
      port: port,
    );
    return _open();
  }

  /// Putuskan koneksi tanpa mencoba reconnect lagi.
  Future<void> disconnect() async {
    await _teardown();
    _host = null;
    _port = null;
    _pin = null;
    _token = null;
    _role = null;
    state = const SignalingStatus();
  }

  Future<bool> _open() async {
    final host = _host;
    final port = _port;
    if (host == null || port == null) return false;

    final uri = Uri.parse('ws://$host:$port/ws');
    _sessionReady = false;
    try {
      final channel = WebSocketChannel.connect(uri);
      await channel.ready;
      _channel = channel;
      _sub = channel.stream.listen(
        _onMessage,
        onError: (Object e) => _onDisconnected('socket error: $e'),
        onDone: () => _onDisconnected('socket ditutup'),
        cancelOnError: true,
      );
      _log.info(LogSource.signaling, 'terhubung ke $uri');
      await _sendHello();
      return true;
    } catch (e) {
      _log.warn(LogSource.signaling, 'gagal terhubung ke $uri: $e');
      _onDisconnected(e.toString());
      return false;
    }
  }

  Future<void> _sendHello() async {
    final deviceId = await _session.deviceId();
    final storedName = await _session.displayName();
    final info = await _deviceInfo();

    // Server membatasi panjang nama (maks 40 karakter).
    var name = storedName.isEmpty ? info.model : storedName;
    if (name.length > 40) name = name.substring(0, 40);
    if (name.isEmpty) name = 'Perangkat';

    send(SignalMessage.hello(
      pin: _pin ?? '',
      deviceId: deviceId,
      name: name,
      model: info.model,
      osVersion: info.osVersion,
      appVersion: appVersion,
      capabilities: const {
        'screen': true,
        'camera': true,
        'mic': true,
        'file': true,
        'youtube': true,
      },
    ));
  }

  static const appVersion = '1.0.0';

  Future<_DeviceInfo> _deviceInfo() async {
    try {
      final plugin = DeviceInfoPlugin();
      final android = await plugin.androidInfo;
      return _DeviceInfo(
        model: [android.manufacturer, android.model].where((e) => e.isNotEmpty).join(' '),
        osVersion: 'Android ${android.version.release}',
      );
    } catch (e) {
      _log.warn(LogSource.signaling, 'gagal baca device info: $e');
      return const _DeviceInfo(model: 'Android', osVersion: 'Android');
    }
  }

  void _onMessage(dynamic raw) {
    if (raw is! String) return;
    SignalMessage msg;
    try {
      msg = SignalMessage.decode(raw);
    } catch (e) {
      _log.warn(LogSource.signaling, 'pesan tidak valid: $e');
      return;
    }
    _dispatch(msg);
  }

  void _dispatch(SignalMessage msg) {
    switch (msg.type) {
      case MessageType.helloAck:
        _onHelloAck(msg);
      case MessageType.ping:
        // Balas segera agar server tidak menandai perangkat offline.
        send(SignalMessage.pong(
          t: msg.integer('t') ?? 0,
          replyTo: msg.id,
        ));
      case MessageType.kick:
        _onKick(msg);
      case MessageType.configUpdate:
        _onConfigUpdate(msg);
      case MessageType.qualityRequest:
        _handlers[MessageType.qualityRequest]?.call(msg);
      case MessageType.stageState:
        ref.read(stageSnapshotProvider.notifier).apply(StageSnapshot.fromMessage(msg));
      case MessageType.stageSnapshot:
        ref
            .read(studioSnapshotProvider.notifier)
            .apply(StudioSnapshot.fromMessage(msg));
      case MessageType.fileUploaded:
        ref.read(remoteFilesProvider.notifier).apply(msg);
      case MessageType.showResponse:
        ref.read(showRequestProvider.notifier).applyResponse(msg);
      case MessageType.error:
        _onError(msg);
      default:
        _handlers[msg.type]?.call(msg);
    }
  }

  void _onHelloAck(SignalMessage msg) {
    _token = msg.str('sessionToken');
    _sessionReady = _token != null && _token!.isNotEmpty;
    _role = Role.fromWire(msg.str('role'));
    final serverName = msg.str('serverName');
    final config = msg.payload['config'];

    state = state.copyWith(
      phase: ConnectionPhase.connected,
      serverName: serverName,
      role: _role,
      clearError: true,
      attempt: 0,
    );

    if (config is Map) {
      ref.read(remoteConfigProvider.notifier).apply(Map<String, dynamic>.from(config));
    }

    final host = _host;
    final port = _port;
    if (host != null && port != null) {
      _session.saveServer(host: host, port: port, pin: _pin);
      _session.setPaired(true);
    }

    _log.info(LogSource.signaling, 'pairing sukses sebagai ${_role?.name} di $serverName');
  }

  void _onKick(SignalMessage msg) {
    _log.warn(LogSource.signaling, 'dikeluarkan server: ${msg.str('reason')}');
    _teardown();
    state = state.copyWith(
      phase: ConnectionPhase.kicked,
      lastError: msg.str('reason') ?? 'dikeluarkan server',
    );
  }

  void _onConfigUpdate(SignalMessage msg) {
    final json = <String, dynamic>{
      'transportMode': msg.str('transportMode'),
      'iceServers': msg.payload['iceServers'],
      'defaultProfile': msg.str('defaultProfile'),
    };
    json.removeWhere((_, v) => v == null);
    ref.read(remoteConfigProvider.notifier).apply(json);
    _log.info(LogSource.signaling, 'config update diterima');
    // RtcSender menerapkan ICE server baru + ICE restart (B10.4).
    _handlers[MessageType.configUpdate]?.call(msg);
  }

  void _onError(SignalMessage msg) {
    final code = msg.str('code');
    final text = msg.str('message') ?? 'error server';
    _log.warn(LogSource.signaling, 'error server [$code]: $text');

    if (code == ErrorCode.authFailed.wire) {
      _teardown();
      state = state.copyWith(phase: ConnectionPhase.failed, lastError: text);
      return;
    }
    if (code == ErrorCode.blocked.wire) {
      _teardown();
      state = state.copyWith(phase: ConnectionPhase.failed, lastError: 'perangkat diblokir');
      return;
    }
    state = state.copyWith(lastError: text);
  }

  void _onDisconnected(String reason) {
    if (state.phase == ConnectionPhase.kicked) return;
    if (_host == null) return;

    _log.warn(LogSource.signaling, 'koneksi terputus: $reason');
    _teardown(keepTimer: true);

    final attempt = _attempt + 1;
    final delay = backoffFor(attempt);
    _attempt = attempt;
    state = state.copyWith(
      phase: ConnectionPhase.reconnecting,
      attempt: attempt,
      nextRetrySeconds: delay,
      lastError: reason,
    );

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      final left = (state.nextRetrySeconds ?? 1) - 1;
      if (left <= 0) {
        t.cancel();
        _reconnectTimer = Timer(Duration(seconds: delay), _open);
      } else {
        state = state.copyWith(nextRetrySeconds: left);
      }
    });
  }

  // -------------------------------------------------------------------------
  // API
  // -------------------------------------------------------------------------

  /// Kirim pesan ke server. Semua pesan keluar lewat sini.
  ///
  /// Setiap pesan selain `hello` diberi `token` sesi dari `hello_ack`. Pesan
  /// selain `hello` yang dikirim sebelum `hello_ack` dibuang (server akan
  /// menolaknya dan menutup koneksi).
  bool send(SignalMessage msg) {
    final channel = _channel;
    if (channel == null) return false;
    var out = msg;
    if (msg.type != MessageType.hello) {
      final token = _token;
      if (!_sessionReady || token == null) {
        _log.debug(LogSource.signaling, '${msg.type.wire} dibuang: belum ada hello_ack');
        return false;
      }
      out = msg.withToken(token);
    }
    try {
      channel.sink.add(jsonEncode(out.toJson()));
      return true;
    } catch (e) {
      _log.warn(LogSource.signaling, 'gagal kirim ${msg.type.wire}: $e');
      return false;
    }
  }

  /// Daftarkan handler untuk tipe pesan (dipakai fitur WebRTC/studio).
  void on(MessageType type, void Function(SignalMessage msg) handler) {
    _handlers[type] = handler;
  }

  void removeHandler(MessageType type) => _handlers.remove(type);

  String? get sessionToken => _token;
  Role? get role => _role;

  Future<void> _teardown({bool keepTimer = false}) async {
    _sessionReady = false;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (!keepTimer) {
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
    }
    await _sub?.cancel();
    _sub = null;
    try {
      await _channel?.sink.close(1000);
    } catch (_) {
      // ignore
    }
    _channel = null;
  }
}

class _DeviceInfo {
  const _DeviceInfo({required this.model, required this.osVersion});
  final String model;
  final String osVersion;
}

final signalingClientProvider =
    NotifierProvider<SignalingClient, SignalingStatus>(SignalingClient.new);
