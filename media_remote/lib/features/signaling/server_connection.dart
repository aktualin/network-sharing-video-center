import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import 'connection_state.dart';

/// Satu koneksi WebSocket ke satu server.
///
/// Menggantikan `SignalingClient` per-server. Setiap instance punya channel,
/// token, dan handler sendiri sehingga bisa jalan paralel.
class ServerConnection {
  ServerConnection({
    required this.serverId,
    required this.host,
    required this.port,
    required this._log,
    required this.onStateChanged,
    required this.onConfigUpdate,
    required this.onStageState,
    required this.onStageSnapshot,
    required this.onFileUploaded,
    required this.onShowResponse,
  });

  /// Identitas unik: `host:port`.
  final String serverId;
  final String host;
  final int port;
  final AppLogger _log;

  /// Callback saat state berubah.
  final void Function(ServerConnection conn) onStateChanged;
  final void Function(ServerConnection conn, SignalMessage msg) onConfigUpdate;
  final void Function(ServerConnection conn, SignalMessage msg) onStageState;
  final void Function(ServerConnection conn, SignalMessage msg) onStageSnapshot;
  final void Function(ServerConnection conn, SignalMessage msg) onFileUploaded;
  final void Function(ServerConnection conn, SignalMessage msg) onShowResponse;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _reconnectTimer;
  Timer? _countdownTimer;

  String? _pin;
  String? _token;
  Role? _role;
  String? _serverName;

  /// Hostname PC dari `server_info.name` — terpisah dari nama alias.
  String? _hostName;
  bool _sessionReady = false;
  int _attempt = 0;
  bool _disposed = false;

  /// Build server mendukung tarik berantai (`server_info.chainUpload`).
  ///
  /// Server lama tidak mengirim field ini. HP hanya meng-upload sekali bila
  /// **semua** PC yang terhubung mengumumkannya — kalau tidak, berkas akan
  /// hilang di PC yang belum mendukung (Stage 5).
  bool _supportsFileChain = false;

  /// Server menolak autentikasi (PIN salah / perangkat diblokir).
  ///
  /// Setelah itu koneksi tidak boleh dicoba ulang otomatis — retry dengan
  /// PIN yang sama hanya menambah Percobaan gagal di server.
  bool _authRejected = false;

  /// Server menolak versi protokol (APK & server harus versi sama).
  ///
  /// Menjalankan ulang tidak akan pernah berhasil — versi harus diperbarui
  /// di sisi pengguna, jadi koneksi tidak dicoba ulang otomatis.
  bool _versionRejected = false;

  /// `hello` sudah dikirim pada percobaan terakhir.
  bool _handshakeStarted = false;

  /// Pernah menerima `hello_ack` pada koneksi ini.
  bool _sessionEstablished = false;

  /// Handler per tipe pesan, dipakai fitur lain (WebRTC, studio).
  final Map<MessageType, void Function(SignalMessage msg)> _handlers = {};

  static const backoffSeconds = [1, 2, 5, 10];

  static int backoffFor(int attempt) =>
      backoffSeconds[(attempt - 1).clamp(0, backoffSeconds.length - 1)];

  /// Backoff dengan jitter ±20 % — mencegah semua HP tersambung ulang
  /// bersamaan setelah server sempat mati (thundering herd).
  ///
  /// Faktor acak berada di rentang [1 - jitter, 1 + jitter]. Basisnya tetap
  /// [backoffFor] supaya urutan Retry-After tidak berubah.
  static Duration backoffWithJitter(
    int attempt, {
    Random? random,
    double jitter = 0.2,
  }) {
    final base = backoffFor(attempt);
    final r = random ?? Random();
    final spread = (r.nextDouble() * 2 - 1) * jitter.clamp(0.0, 1.0);
    final ms = (base * 1000 * (1 + spread)).round().clamp(100, 60000);
    return Duration(milliseconds: ms);
  }

  // -- State ----------------------------------------------------------------

  SignalingStatus _state = const SignalingStatus();

  SignalingStatus get state => _state;
  String? get sessionToken => _token;
  Role? get role => _role;
  /// Nama alias server (sama di PC dan di semua HP).
  String? get serverName => _serverName;

  /// Hostname PC (mis. `DESKTOP-ABC`), dipakai mencocokkan alamat hub.
  String? get hostName => _hostName;
  bool get isConnected => _state.phase == ConnectionPhase.connected;

  /// True bila server menolak autentikasi pada percobaan terakhir.
  bool get authRejected => _authRejected;

  /// True bila server menolak versi protokol pada percobaan terakhir.
  bool get versionRejected => _versionRejected;

  /// True bila server ini bisa menarik berkas berantai (Stage 5).
  bool get supportsFileChain => _supportsFileChain;

  void _setState(SignalingStatus s) {
    _state = s;
    onStateChanged(this);
  }

  // -- Koneksi --------------------------------------------------------------

  Future<bool> connect({
    required String pin,
    required Future<String> Function() deviceIdFn,
    required Future<String> Function() displayNameFn,
    String? savedToken,
  }) async {
    _pin = pin;
    _attempt = 0;
    _authRejected = false;
    _versionRejected = false;
    _handshakeStarted = false;
    _sessionEstablished = false;
    _supportsFileChain = false;
    _deviceIdFn = deviceIdFn;
    _displayNameFn = displayNameFn;
    _setState(
      SignalingStatus(
        phase: ConnectionPhase.connecting,
        host: host,
        port: port,
      ),
    );
    return _open();
  }

  Future<String> Function()? _deviceIdFn;
  Future<String> Function()? _displayNameFn;

  Future<void> disconnect() async {
    await _teardown();
    _pin = null;
    _token = null;
    _role = null;
    _serverName = null;
    _hostName = null;
    _supportsFileChain = false;
    _setState(const SignalingStatus());
  }

  Future<bool> _open() async {
    if (_disposed) return false;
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
      _log.info(LogSource.signaling, '[$serverId] terhubung ke $uri');
      await _sendHello();
      return true;
    } catch (e) {
      _log.warn(LogSource.signaling, '[$serverId] gagal terhubung ke $uri: $e');
      _onDisconnected(e.toString());
      return false;
    }
  }

  Future<void> _sendHello() async {
    final deviceIdFn = _deviceIdFn;
    final displayNameFn = _displayNameFn;
    if (deviceIdFn == null || displayNameFn == null) return;

    final deviceId = await deviceIdFn();
    final storedName = await displayNameFn();
    final info = await _deviceInfo();

    var name = storedName.isEmpty ? info.model : storedName;
    if (name.length > 40) name = name.substring(0, 40);
    if (name.isEmpty) name = 'Perangkat';

    _handshakeStarted = true;
    send(
      SignalMessage.hello(
        pin: _pin ?? '',
        deviceId: deviceId,
        name: name,
        model: info.model,
        osVersion: info.osVersion,
        appVersion: appVersion,
        capabilities: const {
          'screen': true,
          'camera': true,
          'file': true,
          'youtube': true,
        },
      ),
    );
  }

  static const appVersion = '1.0.0';

  Future<_DeviceInfo> _deviceInfo() async {
    try {
      final plugin = DeviceInfoPlugin();
      final android = await plugin.androidInfo;
      return _DeviceInfo(
        model: [
          android.manufacturer,
          android.model,
        ].where((e) => e.isNotEmpty).join(' '),
        osVersion: 'Android ${android.version.release}',
      );
    } catch (e) {
      _log.warn(LogSource.signaling, '[$serverId] gagal baca device info: $e');
      return const _DeviceInfo(model: 'Android', osVersion: 'Android');
    }
  }

  void _onMessage(dynamic raw) {
    if (raw is! String) return;
    SignalMessage msg;
    try {
      msg = SignalMessage.decode(raw);
    } on ProtocolException catch (e) {
      _log.warn(LogSource.signaling, '[$serverId] pesan tidak valid: $e');
      if (e.code == ErrorCode.unsupportedVersion) {
        // Server jalan dengan versi protokol lain — surface ke user, jangan
        // coba connect ulang (tidak akan pernah berhasil).
        _versionRejected = true;
        _teardown();
        _setState(
          _state.copyWith(
            phase: ConnectionPhase.failed,
            lastError: 'Versi tidak cocok — perbarui APK dan server.',
          ),
        );
      }
      return;
    } catch (e) {
      _log.warn(LogSource.signaling, '[$serverId] pesan tidak valid: $e');
      return;
    }
    _dispatch(msg);
  }

  void _dispatch(SignalMessage msg) {
    switch (msg.type) {
      case MessageType.helloAck:
        _onHelloAck(msg);
      case MessageType.ping:
        send(SignalMessage.pong(t: msg.integer('t') ?? 0, replyTo: msg.id));
      case MessageType.kick:
        _onKick(msg);
      case MessageType.configUpdate:
        _onConfigUpdateMsg(msg);
      case MessageType.qualityRequest:
        _handlers[MessageType.qualityRequest]?.call(msg);
      case MessageType.windowState:
        _handlers[MessageType.windowState]?.call(msg);
      case MessageType.stageState:
        onStageState(this, msg);
      case MessageType.stageSnapshot:
        onStageSnapshot(this, msg);
      case MessageType.fileUploaded:
        onFileUploaded(this, msg);
        // Fitur lain (penerus rantai di `HubSelector`) juga perlu pesan ini;
        // pengumuman biasa tetap diproses `onFileUploaded` di atas.
        _handlers[MessageType.fileUploaded]?.call(msg);
      case MessageType.showResponse:
        onShowResponse(this, msg);
      case MessageType.serverInfo:
        _onServerInfo(msg);
      case MessageType.error:
        _onError(msg);
      default:
        _handlers[msg.type]?.call(msg);
    }
  }

  void _onHelloAck(SignalMessage msg) {
    _token = msg.str('sessionToken');
    _sessionReady = _token != null && _token!.isNotEmpty;
    _sessionEstablished = true;
    _role = Role.fromWire(msg.str('role'));
    _serverName = msg.str('serverName');
    final config = msg.payload['config'];

    _setState(
      _state.copyWith(
        phase: ConnectionPhase.connected,
        serverName: _serverName,
        role: _role,
        clearError: true,
        attempt: 0,
      ),
    );

    if (config is Map) {
      onConfigUpdate(
        this,
        SignalMessage(
          v: msg.v,
          type: MessageType.configUpdate,
          id: msg.id,
          payload: Map<String, dynamic>.from(config),
        ),
      );
    }

    _log.info(
      LogSource.signaling,
      '[$serverId] pairing sukses sebagai ${_role?.name} di $_serverName',
    );
  }

  void _onServerInfo(SignalMessage msg) {
    final osName = msg.str('os') ?? '';
    final name = msg.str('name') ?? '';
    // Stage 5: build yang bisa menarik berkas dari induk. Field absen =
    // server lama, jangan pernah dianggap mendukung.
    _supportsFileChain = msg.payload['chainUpload'] == true;
    if (name.isNotEmpty) _hostName = name;
    // `serverName` = nama alias (diganti dari PC atau HP mana pun). Server
    // lama hanya mengirim hostname di `name`.
    final alias = sanitizeServerName(msg.str('serverName') ?? '');
    final label =
        alias ??
        (name.isNotEmpty ? name : (osName.isNotEmpty ? osName : _serverName));
    if (label != null && label != _serverName) {
      _serverName = label;
      _setState(_state.copyWith(serverName: _serverName));
      _log.debug(
        LogSource.signaling,
        '[$serverId] server_info: $label ($osName)',
      );
    }
  }

  void _onKick(SignalMessage msg) {
    _log.warn(
      LogSource.signaling,
      '[$serverId] dikeluarkan server: ${msg.str('reason')}',
    );
    _teardown();
    _setState(
      _state.copyWith(
        phase: ConnectionPhase.kicked,
        lastError: msg.str('reason') ?? 'dikeluarkan server',
      ),
    );
  }

  void _onConfigUpdateMsg(SignalMessage msg) {
    onConfigUpdate(this, msg);
    _log.info(LogSource.signaling, '[$serverId] config update diterima');
    _handlers[MessageType.configUpdate]?.call(msg);
  }

  void _onError(SignalMessage msg) {
    final code = msg.str('code');
    final text = msg.str('message') ?? 'error server';
    _log.warn(LogSource.signaling, '[$serverId] error server [$code]: $text');

    if (code == ErrorCode.authFailed.wire) {
      // Server menolak PIN — jangan coba ulang otomatis dengan PIN yang
      // sama, cukupkan untuk membuat IP terkunci di server.
      _authRejected = true;
      _teardown();
      _setState(
        _state.copyWith(
          phase: ConnectionPhase.failed,
          lastError: _authMessage(msg, text),
        ),
      );
      return;
    }
    if (code == ErrorCode.blocked.wire) {
      _authRejected = true;
      _teardown();
      _setState(
        _state.copyWith(
          phase: ConnectionPhase.failed,
          lastError: 'perangkat diblokir',
        ),
      );
      return;
    }
    if (code == ErrorCode.unsupportedVersion.wire) {
      // APK & server harus versi protokol yang sama. Menjalankan ulang tidak
      // akan pernah berhasil, jadi jangan coba connect otomatis.
      _versionRejected = true;
      _teardown();
      _setState(
        _state.copyWith(
          phase: ConnectionPhase.failed,
          lastError: 'Versi tidak cocok — perbarui APK dan server.',
        ),
      );
      return;
    }
    _setState(_state.copyWith(lastError: text));
  }

  /// Pesan error auth + info kunci IP (kalau server mengirimnya).
  static String _authMessage(SignalMessage msg, String text) {
    final retry = msg.integer('retryAfterSec');
    if (retry == null || retry <= 0) return text;
    return '$text (terlalu banyak percobaan — coba lagi dalam ${retry}d)';
  }

  void _onDisconnected(String reason) {
    if (_state.phase == ConnectionPhase.kicked) return;
    if (_authRejected) return;
    if (_versionRejected) return;
    if (_disposed) return;

    // Handshake gagal: `hello` sudah dikirim tapi server tidak memberi
    // `hello_ack` (ditolak lalu menutup, atau menutup tanpa menjawab).
    // Jangan ulangi otomatis — retry mengirim PIN (atau PIN kosong) yang
    // sama dan bisa membuat IP terkunci di server.
    if (_handshakeStarted && !_sessionEstablished) {
      _log.warn(
        LogSource.signaling,
        '[$serverId] handshake gagal, tidak mencoba ulang otomatis: $reason',
      );
      _teardown();
      _setState(
        _state.copyWith(phase: ConnectionPhase.failed, lastError: reason),
      );
      return;
    }

    _log.warn(LogSource.signaling, '[$serverId] koneksi terputus: $reason');
    _teardown(keepTimer: true);

    final attempt = _attempt + 1;
    final delay = backoffWithJitter(attempt);
    _attempt = attempt;
    var remainingMs = delay.inMilliseconds;
    _setState(
      _state.copyWith(
        phase: ConnectionPhase.reconnecting,
        attempt: attempt,
        nextRetrySeconds: (remainingMs / 1000).ceil(),
        lastError: reason,
      ),
    );

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(milliseconds: 200), (t) {
      remainingMs -= 200;
      if (remainingMs <= 0) {
        t.cancel();
        _reconnectTimer = Timer(delay, _open);
      } else {
        _setState(
          _state.copyWith(nextRetrySeconds: (remainingMs / 1000).ceil()),
        );
      }
    });
  }

  // -- API ------------------------------------------------------------------

  bool send(SignalMessage msg) {
    final channel = _channel;
    if (channel == null) return false;
    var out = msg;
    if (msg.type != MessageType.hello) {
      final token = _token;
      if (!_sessionReady || token == null) {
        _log.debug(
          LogSource.signaling,
          '[$serverId] ${msg.type.wire} dibuang: belum ada hello_ack',
        );
        return false;
      }
      out = msg.withToken(token);
    }
    try {
      channel.sink.add(jsonEncode(out.toJson()));
      return true;
    } catch (e) {
      _log.warn(
        LogSource.signaling,
        '[$serverId] gagal kirim ${msg.type.wire}: $e',
      );
      return false;
    }
  }

  void on(MessageType type, void Function(SignalMessage msg) handler) {
    _handlers[type] = handler;
  }

  void removeHandler(MessageType type) => _handlers.remove(type);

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
    } catch (_) {}
    _channel = null;
  }

  Future<void> dispose() async {
    _disposed = true;
    await _teardown();
  }
}

class _DeviceInfo {
  const _DeviceInfo({required this.model, required this.osVersion});
  final String model;
  final String osVersion;
}
