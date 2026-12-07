import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nsvc_shared/nsvc_shared.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../features/activity/activity_feed.dart';
import '../../features/devices/device_registry.dart';
import '../../features/pairing/pin_controller.dart';
import '../config/config_store.dart';
import '../logger/app_logger.dart';
import 'broadcast_dispatcher.dart';
import 'server_identity.dart';
import 'server_service.dart';
import 'ws_connection.dart';

typedef MessageHandler = Future<void> Function(
  WsConnection conn,
  SignalMessage msg,
);

/// Pusat routing pesan WebSocket: autentikasi (PIN, blokir, role), dispatch
/// per type ke handler fitur, pengiriman ke device, broadcast, kick.
class SignalingHub {
  SignalingHub(this.ref) {
    registerHandler(MessageType.serverRename, _onServerRename);
  }

  final Ref ref;
  final Map<String, WsConnection> _byDevice = {};
  final Set<WsConnection> _pending = {};
  final Map<MessageType, List<MessageHandler>> _handlers = {};

  /// Dipanggil setelah koneksi perangkat terautentikasi tertutup.
  final List<void Function(String deviceId)> onDisconnected = [];

  /// Dipanggil setelah `hello_ack` terkirim.
  final List<void Function(WsConnection conn)> onAuthenticated = [];

  // Lockout PIN: ip → percobaan gagal
  final Map<String, _PinAttempts> _attempts = {};
  static const maxPinFailures = 5;
  static const lockoutDuration = Duration(minutes: 5);
  static const attemptWindow = Duration(minutes: 1);
  static const pairingMemory = Duration(hours: 24);

  /// Pesan tanpa/dengan token salah berturut-turut sebelum koneksi ditutup (4003).
  static const maxInvalidTokens = 3;

  /// Type yang hanya boleh dikirim role operator.
  static const operatorOnly = {
    MessageType.control,
    MessageType.stageCommand,
    MessageType.wallpaperSet,
  };

  AppLogger get _log => ref.read(loggerProvider.notifier);
  DeviceRegistry get _devices => ref.read(deviceRegistryProvider.notifier);

  Iterable<WsConnection> get connections => _byDevice.values;
  WsConnection? connectionOf(String deviceId) => _byDevice[deviceId];
  int get connectedCount => _byDevice.length;

  /// Logger server (dipakai komponen lain, mis. [BroadcastDispatcher]).
  AppLogger get log => _log;

  /// `deviceId` semua koneksi terautentikasi, opsional dibatasi role.
  ///
  /// Dipakai pengirim broadcast berantrean (Stage 6).
  List<String> deviceIds({Role? onlyRole}) => [
    for (final c in _byDevice.values)
      if (onlyRole == null || c.role == onlyRole) c.deviceId!,
  ];

  /// Pengirim broadcast berantrean dengan rate limit (Stage 6).
  ///
  /// Satu instance per server — dibuat lazy supaya tidak ada timer yang
  /// hidup sebelum server benar-benar dipakai.
  BroadcastDispatcher get dispatcher =>
      _dispatcher ??= BroadcastDispatcher(deviceIds, send: send);
  BroadcastDispatcher? _dispatcher;

  /// Cari device dari sessionToken (untuk otorisasi HTTP).
  WsConnection? byToken(String token) {
    for (final c in _byDevice.values) {
      final t = c.sessionToken;
      if (t != null && constantTimeEquals(t, token)) return c;
    }
    return _recentTokens[token];
  }

  // Token yang baru saja putus tetap valid 60 s (reconnect / upload berjalan).
  final Map<String, WsConnection> _recentTokens = {};

  void registerHandler(MessageType type, MessageHandler handler) {
    _handlers.putIfAbsent(type, () => []).add(handler);
  }

  // ---------------------------------------------------------------------------
  // Koneksi
  // ---------------------------------------------------------------------------

  void handleConnection(WebSocketChannel ws, String remoteAddress) {
    final conn = WsConnection(ws, remoteAddress);
    _pending.add(conn);
    _log.debug(LogSource.signaling, 'koneksi baru dari $remoteAddress');

    ws.stream.listen(
      (data) => _onData(conn, data),
      onDone: () => _onClose(conn),
      onError: (Object e) {
        _log.warn(
          LogSource.signaling,
          'stream error: $e',
          deviceId: conn.deviceId,
        );
        _onClose(conn);
      },
      cancelOnError: true,
    );

    // Harus hello dalam 10 detik.
    Future.delayed(const Duration(seconds: 10), () {
      if (!conn.authenticated && !conn.closed) {
        _log.debug(LogSource.signaling, 'timeout hello dari $remoteAddress');
        conn.close(4001, 'hello timeout');
      }
    });
  }

  Future<void> _onData(WsConnection conn, dynamic data) async {
    if (data is! String) {
      conn.send(
        SignalMessage.error(
          code: ErrorCode.badMessage,
          message: 'hanya teks JSON',
        ),
      );
      return;
    }
    SignalMessage msg;
    try {
      msg = SignalMessage.decode(data);
    } on ProtocolException catch (e) {
      // Kalau versinya beda, balas memakai versi klien supaya APK lama tetap
      // bisa membaca pesan errornya (versi klien tak kompatibel akan
      // menolaknya juga kalau amplopnya memakai versi baru).
      final clientVersion = e.code == ErrorCode.unsupportedVersion
          ? _peekVersion(data)
          : null;
      conn.send(
        SignalMessage.error(code: e.code, message: e.message, v: clientVersion),
      );
      if (!conn.authenticated) await conn.close(4002, e.code.wire);
      return;
    }

    if (!conn.authenticated) {
      if (msg.type != MessageType.hello) {
        conn.send(
          SignalMessage.error(
            code: ErrorCode.notAuthenticated,
            message: 'kirim hello dulu',
            replyTo: msg.id,
          ),
        );
        await conn.close(4003, 'not authenticated');
        return;
      }
      await _handleHello(conn, msg);
      return;
    }

    if (msg.type == MessageType.hello) {
      conn.send(
        SignalMessage.error(
          code: ErrorCode.badMessage,
          message: 'sudah terautentikasi',
          replyTo: msg.id,
        ),
      );
      return;
    }

    // Token per pesan: setiap pesan setelah hello_ack wajib membawa
    // sessionToken koneksi ini. Nilai token tidak pernah ditulis ke log.
    final token = msg.token;
    if (token == null || !constantTimeEquals(token, conn.sessionToken!)) {
      conn.invalidTokenCount++;
      conn.send(
        SignalMessage.error(
          code: ErrorCode.notAuthenticated,
          message: token == null ? 'token wajib' : 'token tidak valid',
          replyTo: msg.id,
        ),
      );
      _log.warn(
        LogSource.signaling,
        '${msg.type.wire} ditolak: token ${token == null ? 'kosong' : 'tidak valid'} '
        '(${conn.invalidTokenCount}/$maxInvalidTokens)',
        deviceId: conn.deviceId,
      );
      if (conn.invalidTokenCount >= maxInvalidTokens) {
        _log.warn(
          LogSource.signaling,
          'koneksi ditutup: token tidak valid berulang',
          deviceId: conn.deviceId,
        );
        await conn.close(4003, 'invalid token');
        _onClose(conn);
      }
      return;
    }
    conn.invalidTokenCount = 0;

    if (operatorOnly.contains(msg.type) && conn.role != Role.operator) {
      conn.send(
        SignalMessage.error(
          code: ErrorCode.forbidden,
          message: '${msg.type.wire} membutuhkan role operator',
          replyTo: msg.id,
        ),
      );
      _log.warn(
        LogSource.signaling,
        '${msg.type.wire} ditolak (bukan operator)',
        deviceId: conn.deviceId,
      );
      return;
    }

    final deviceId = conn.deviceId!;
    try {
      switch (msg.type) {
        case MessageType.pong:
          _devices.onPong(deviceId, msg.integer('t') ?? 0);
        case MessageType.stats:
          _devices.onStats(deviceId, msg.payload);
        default:
          break;
      }
      final hs = _handlers[msg.type];
      if (hs == null || hs.isEmpty) {
        if (msg.type != MessageType.pong && msg.type != MessageType.stats) {
          _log.debug(
            LogSource.signaling,
            'tidak ada handler untuk ${msg.type.wire}',
            deviceId: deviceId,
          );
        }
        return;
      }
      for (final h in hs) {
        await h(conn, msg);
      }
    } catch (e, st) {
      // Isolasi error per device: jangan jatuhkan hub.
      _log.error(
        LogSource.signaling,
        'handler ${msg.type.wire} gagal: $e\n$st',
        deviceId: deviceId,
      );
      conn.send(
        SignalMessage.error(
          code: ErrorCode.internal,
          message: 'kesalahan server',
          replyTo: msg.id,
        ),
      );
    }
  }

  /// Ambil field `v` dari amplop mentah tanpa memvalidasi apa pun.
  ///
  /// Dipakai untuk membalas pesan versi-lama memakai versi yang sama dengan
  /// klien, sehingga APK lama tetap bisa membaca pesan errornya.
  static int? _peekVersion(String data) {
    try {
      final raw = jsonDecode(data);
      if (raw is Map && raw['v'] is int) return raw['v'] as int;
    } on FormatException {
      // bukan JSON valid — biarkan null.
    }
    return null;
  }

  Future<void> _handleHello(WsConnection conn, SignalMessage msg) async {
    final cfg = ref.read(configValueProvider);
    final ip = conn.remoteAddress;
    final deviceId = msg.str('deviceId')!;
    final pin = msg.str('pin')!;

    // Lockout
    final att = _attempts[ip];
    if (att != null &&
        att.lockedUntil != null &&
        att.lockedUntil!.isAfter(DateTime.now())) {
      final retry = att.lockedUntil!.difference(DateTime.now()).inSeconds;
      conn.send(
        SignalMessage.error(
          code: ErrorCode.authFailed,
          message: 'terlalu banyak percobaan',
          replyTo: msg.id,
          extra: {'retryAfterSec': retry},
        ),
      );
      await conn.close(4004, 'locked');
      return;
    }

    // Blokir
    if (cfg.blockedDevices.contains(deviceId)) {
      conn.send(
        SignalMessage.error(
          code: ErrorCode.blocked,
          message: 'perangkat diblokir',
          replyTo: msg.id,
        ),
      );
      _log.warn(
        LogSource.signaling,
        'perangkat diblokir mencoba masuk dari $ip',
        deviceId: deviceId,
      );
      await conn.close(4005, 'blocked');
      return;
    }

    // PIN
    final currentPin = ref.read(pinProvider);
    var ok = pin == currentPin;
    if (!ok && cfg.rememberPairing) {
      final last = cfg.pairedDevices[deviceId];
      if (last != null &&
          DateTime.now().millisecondsSinceEpoch - last <
              pairingMemory.inMilliseconds) {
        ok = true;
      }
    }
    if (!ok) {
      // Percobaan dengan PIN kosong BUKAN tebakan PIN: PIN server selalu 4
      // digit, jadi PIN kosong tidak akan pernah cocok dan tidak memberi
      // informasi apa pun tentang PIN yang benar. Karena itu percobaan
      // "tanpa PIN" (dipakai remote untuk mencoba pairing ulang ke server
      // yang pernah melakukan pairing dengan perangkat ini) TIDAK dihitung
      // sebagai kegagalan PIN. Kalau dihitung, satu perangkat sah yang
      // pairing-nya sudah kedaluwarsa bisa mengunci IP seluruh jaringan
      // selama 5 menit hanya karena mencoba tanpa PIN beberapa kali.
      if (pin.isNotEmpty) {
        final a = _attempts.putIfAbsent(ip, _PinAttempts.new);
        a.record();
        if (a.count >= maxPinFailures) {
          a.lockedUntil = DateTime.now().add(lockoutDuration);
          a.count = 0;
          _log.warn(
            LogSource.signaling,
            'IP $ip dikunci 5 menit (PIN salah berulang)',
          );
        }
      } else {
        _log.debug(
          LogSource.signaling,
          'percobaan tanpa PIN dari $ip (tidak dihitung sbg kegagalan)',
          deviceId: deviceId,
        );
      }
      conn.send(
        SignalMessage.error(
          code: ErrorCode.authFailed,
          message: pin.isEmpty ? 'PIN diperlukan' : 'PIN salah',
          replyTo: msg.id,
        ),
      );
      _log.info(LogSource.signaling, 'PIN salah dari $ip', deviceId: deviceId);
      await conn.close(4006, 'auth failed');
      return;
    }
    _attempts.remove(ip);

    // Koneksi lama dengan deviceId sama → ganti.
    final old = _byDevice[deviceId];
    if (old != null && old != conn) {
      _log.info(
        LogSource.signaling,
        'koneksi lama diganti',
        deviceId: deviceId,
      );
      old.send(SignalMessage.kick(reason: 'replaced'));
      await old.close(4007, 'replaced');
      _byDevice.remove(deviceId);
    }

    conn.deviceId = deviceId;
    conn.sessionToken = _newToken();
    conn.role = cfg.operatorDevices.contains(deviceId)
        ? Role.operator
        : Role.source;
    _pending.remove(conn);
    _byDevice[deviceId] = conn;

    final serverName = effectiveServerName(cfg);
    conn.send(
      SignalMessage.helloAck(
        sessionToken: conn.sessionToken!,
        role: conn.role,
        serverName: serverName,
        config: {...cfg.toRemoteConfig(), 'serverName': serverName},
      ),
    );

    final name = cfg.deviceNames[deviceId] ?? msg.str('name') ?? 'Perangkat';
    _devices.onConnected(conn, msg.payload, displayName: name);

    // Kirim info server (best-effort).
    _sendServerInfo(conn, serverName);

    if (cfg.rememberPairing) {
      ref
          .read(configProvider.notifier)
          .mutate(
            (c) => c.copyWith(
              pairedDevices: {
                ...c.pairedDevices,
                deviceId: DateTime.now().millisecondsSinceEpoch,
              },
            ),
          );
    }

    _log.info(
      LogSource.signaling,
      '$name terhubung dari $ip sebagai ${conn.role.name}',
      deviceId: deviceId,
    );
    ref
        .read(activityFeedProvider.notifier)
        .add('$name terhubung', ActivityKind.device);

    for (final cb in onAuthenticated) {
      try {
        cb(conn);
      } catch (e) {
        _log.error(
          LogSource.signaling,
          'onAuthenticated callback gagal: $e',
          deviceId: deviceId,
        );
      }
    }
  }

  void _onClose(WsConnection conn) {
    conn.closed = true;
    _pending.remove(conn);
    final id = conn.deviceId;
    if (id == null) return;
    if (_byDevice[id] == conn) {
      _byDevice.remove(id);
      if (conn.sessionToken != null) {
        _recentTokens[conn.sessionToken!] = conn;
        Future.delayed(
          const Duration(seconds: 60),
          () => _recentTokens.remove(conn.sessionToken),
        );
      }
      _devices.onDisconnected(id);
      final name = _devices.nameOf(id);
      _log.info(LogSource.signaling, '$name terputus', deviceId: id);
      ref
          .read(activityFeedProvider.notifier)
          .add('$name terputus', ActivityKind.device);
      for (final cb in onDisconnected) {
        try {
          cb(id);
        } catch (e) {
          _log.error(
            LogSource.signaling,
            'onDisconnected callback gagal: $e',
            deviceId: id,
          );
        }
      }
    }
  }

  // Best-effort: kirim info server ke HP setelah hello_ack.
  //
  // MAC address diambil dari cache yang sudah diisi saat server start, supaya
  // handshake tidak menunda (tidak ada proses OS yang dijalankan di sini).
  void _sendServerInfo(WsConnection conn, String serverName) {
    conn.send(_serverInfo(serverName));
  }

  SignalMessage _serverInfo(String serverName) {
    final identity = ref.read(serverIdentityProvider);
    var host = identity.hostName(serverName);
    // `name` divalidasi maks 40 karakter di HP; hostname yang lebih panjang
    // membuat seluruh `server_info` (termasuk nama alias) ditolak.
    if (host.length > 40) host = host.substring(0, 40);
    return SignalMessage.serverInfo(
      os: identity.osDescription(),
      name: host,
      serverName: serverName,
      macAddress: identity.cachedMacAddress,
      version: appVersion,
      // Build ini bisa menarik berkas dari induk (Stage 5). HP hanya
      // meng-upload sekali bila semua PC yang terhubung mengumumkannya.
      chainUpload: true,
    );
  }

  // ---------------------------------------------------------------------------
  // Nama alias server
  // ---------------------------------------------------------------------------

  /// Nama alias server yang sedang dipakai (sama dengan yang dilihat HP).
  String get serverName => effectiveServerName(ref.read(configValueProvider));

  /// Ganti nama alias server lalu umumkan `server_info` ke **semua** HP.
  ///
  /// Satu jalur untuk Settings PC dan `server_rename` dari HP, supaya nama di
  /// PC, mDNS, dan semua HP selalu sama. Koneksi tidak diputus. Mengembalikan
  /// nama yang tersimpan, atau `null` bila [raw] kosong setelah dinormalisasi.
  Future<String?> renameServer(String raw, {String? byDeviceId}) async {
    final name = sanitizeServerName(raw);
    if (name == null) return null;
    final previous = serverName;
    if (ref.read(configValueProvider).serverName != name) {
      await ref
          .read(configProvider.notifier)
          .mutate((c) => c.copyWith(serverName: name));
    }
    // Dikirim juga bila nama tidak berubah: HP pengirim memakainya sebagai
    // konfirmasi.
    final info = _serverInfo(name);
    for (final c in _byDevice.values) {
      c.send(info);
    }
    if (previous != name) {
      final by = byDeviceId == null ? 'PC ini' : _devices.nameOf(byDeviceId);
      _log.info(
        LogSource.server,
        'nama server "$previous" → "$name" (oleh $by)',
        deviceId: byDeviceId,
      );
      ref
          .read(activityFeedProvider.notifier)
          .add(
            'Nama server diganti menjadi "$name" oleh $by',
            ActivityKind.system,
          );
    }
    return name;
  }

  Future<void> _onServerRename(WsConnection conn, SignalMessage msg) async {
    final renamed = await renameServer(
      msg.str('name') ?? '',
      byDeviceId: conn.deviceId,
    );
    if (renamed == null) {
      conn.send(
        SignalMessage.error(
          code: ErrorCode.badMessage,
          message: 'nama server tidak boleh kosong',
          replyTo: msg.id,
        ),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Pengiriman
  // ---------------------------------------------------------------------------

  bool send(String deviceId, SignalMessage msg) {
    final c = _byDevice[deviceId];
    if (c == null) return false;
    c.send(msg);
    return true;
  }

  void broadcast(SignalMessage msg, {Role? onlyRole}) {
    for (final c in _byDevice.values) {
      if (onlyRole == null || c.role == onlyRole) c.send(msg);
    }
  }

  /// Broadcast berantrean + rate limit (Stage 6).
  ///
  /// Dipakai untuk pesan yang memang menyebar ke **semua** PC (pengumuman
  /// berkas, `config_update`) — bukan untuk pesan kontrol yang harus segera
  /// sampai ke beberapa operator. Urutan antar panggilan tetap terjaga karena
  /// semuanya lewat satu antrean FIFO di [dispatcher].
  Future<BroadcastReport> broadcastLimited(
    SignalMessage msg, {
    Role? onlyRole,
  }) => dispatcher.enqueue(msg, onlyRole: onlyRole);

  /// Laporan broadcast berantrean terakhir (untuk halaman Topologi).
  BroadcastReport get lastBroadcastReport => dispatcher.lastReport;

  /// Jumlah frame yang masih menunggu giliran kirim.
  int get pendingBroadcasts => dispatcher.pendingCount;

  Future<void> kick(String deviceId, {String reason = 'operator'}) async {
    final c = _byDevice[deviceId];
    if (c == null) return;
    c.send(SignalMessage.kick(reason: reason));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await c.close(4008, reason);
    _onClose(c);
  }

  Future<void> closeAll({String reason = 'server_shutdown'}) async {
    final all = [..._byDevice.values, ..._pending];
    for (final c in all) {
      c.send(SignalMessage.kick(reason: reason));
      await c.close(4000, reason);
    }
    _byDevice.clear();
    _pending.clear();
  }

  void setRole(String deviceId, Role role) {
    final c = _byDevice[deviceId];
    if (c != null) c.role = role;
  }

  static final _rng = Random.secure();
  static String _newToken() {
    final bytes = List<int>.generate(32, (_) => _rng.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }
}

/// Bandingkan dua string dalam waktu yang tidak bergantung pada posisi
/// karakter pertama yang berbeda (mencegah timing attack pada token).
bool constantTimeEquals(String a, String b) {
  final x = utf8.encode(a);
  final y = utf8.encode(b);
  var diff = x.length ^ y.length;
  final n = x.length < y.length ? x.length : y.length;
  for (var i = 0; i < n; i++) {
    diff |= x[i] ^ y[i];
  }
  return diff == 0;
}

class _PinAttempts {
  int count = 0;
  DateTime? first;
  DateTime? lockedUntil;

  void record() {
    final now = DateTime.now();
    if (first == null || now.difference(first!) > SignalingHub.attemptWindow) {
      first = now;
      count = 0;
    }
    count++;
  }
}

final signalingHubProvider = Provider<SignalingHub>((ref) {
  ref.keepAlive();
  return SignalingHub(ref);
});
