import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/session_store.dart';
import '../../core/database/server_dao.dart';
import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../stage/stage_status.dart';
import '../stage/studio_snapshot.dart';
import '../upload/upload_service.dart';
import 'connection_state.dart';
import 'remote_config.dart';
import 'server_connection.dart';

/// State gabungan semua koneksi server.
class ConnectionManagerState {
  const ConnectionManagerState({
    this.connections = const {},
    this.configs = const {},
  });

  /// Map serverId → state koneksi.
  final Map<String, SignalingStatus> connections;

  /// Map serverId → config (ICE servers dll).
  final Map<String, RemoteConfig> configs;

  /// True bila ada setidaknya satu koneksi yang connected.
  bool get hasConnected =>
      connections.values.any((s) => s.phase == ConnectionPhase.connected);

  /// True bila ada setidaknya satu koneksi yang connected atau reconnecting.
  bool get hasActive => connections.values.any(
    (s) =>
        s.phase == ConnectionPhase.connected ||
        s.phase == ConnectionPhase.reconnecting,
  );

  int get connectedCount => connections.values
      .where((s) => s.phase == ConnectionPhase.connected)
      .length;

  /// State koneksi pertama (untuk backward compat dengan UI single-server).
  SignalingStatus? get primary =>
      connections.isNotEmpty ? connections.values.first : null;

  ConnectionManagerState copyWith({
    Map<String, SignalingStatus>? connections,
    Map<String, RemoteConfig>? configs,
  }) => ConnectionManagerState(
    connections: connections ?? this.connections,
    configs: configs ?? this.configs,
  );
}

/// Mengelola banyak `ServerConnection` sekaligus.
class ConnectionManager extends Notifier<ConnectionManagerState> {
  final Map<String, ServerConnection> _connections = {};

  @override
  ConnectionManagerState build() {
    ref.keepAlive();
    ref.onDispose(() async {
      for (final conn in _connections.values) {
        await conn.dispose();
      }
      _connections.clear();
    });
    return const ConnectionManagerState();
  }

  AppLogger get _log => ref.read(appLoggerProvider);
  SessionStore get _session => ref.read(sessionStoreProvider);

  /// Semua koneksi aktif.
  Iterable<ServerConnection> get activeConnections => _connections.values;

  /// Koneksi berdasarkan serverId.
  ServerConnection? connection(String serverId) => _connections[serverId];

  /// Status koneksi terakhir ke serverId (null bila belum pernah dibuat).
  SignalingStatus? statusOf(String serverId) => state.connections[serverId];

  /// True bila build server [serverId] mendukung tarik berantai (Stage 5).
  bool supportsFileChain(String serverId) =>
      _connections[serverId]?.supportsFileChain ?? false;

  /// Peta serverId → dukungan tarik berantai untuk semua koneksi terhubung.
  ///
  /// Dipakai `UploadService` untuk memutuskan chain vs mesh; PC yang belum
  /// pernah mengirim `server_info` dianggap belum mendukung.
  Map<String, bool> get chainSupportByServer => {
    for (final c in _connections.values)
      if (c.isConnected) c.serverId: c.supportsFileChain,
  };

  /// Hubungkan ke server baru.
  Future<bool> connect({
    required String host,
    required int port,
    required String pin,
    String? savedToken,
  }) async {
    final serverId = '$host:$port';

    // Kalau sudah ada koneksi ke server ini, putuskan dulu.
    if (_connections.containsKey(serverId)) {
      await disconnect(serverId);
    }

    final conn = ServerConnection(
      serverId: serverId,
      host: host,
      port: port,
      log: _log,
      onStateChanged: _onConnectionStateChanged,
      onConfigUpdate: _onConfigUpdate,
      onStageState: _onStageState,
      onStageSnapshot: _onStageSnapshot,
      onFileUploaded: _onFileUploaded,
      onShowResponse: _onShowResponse,
    );

    _connections[serverId] = conn;
    _updateState();

    final ok = await conn.connect(
      pin: pin,
      deviceIdFn: () => _session.deviceId(),
      displayNameFn: () => _session.displayName(),
      savedToken: savedToken,
    );

    if (ok) {
      // Simpan ke SQLite saat koneksi berhasil (hello_ack).
      // Dilakukan di _onConnectionStateChanged saat phase == connected.
    }

    return ok;
  }

  /// Hubungkan lalu tunggu hasil pairing (connected / gagal / kicked).
  ///
  /// [connect] hanya mengembalikan "socket kebuka" — hasil PIN baru diketahui
  /// setelah `hello_ack` atau `error` dari server. Ini menunggu salah satu
  /// itu supaya UI bisa memutuskan: lanjut tanpa PIN, atau minta PIN.
  Future<ConnectionPhase> connectAndAwait({
    required String host,
    required int port,
    required String pin,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final serverId = '$host:$port';
    final opened = await connect(host: host, port: port, pin: pin);
    if (!opened) return ConnectionPhase.failed;

    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final phase = state.connections[serverId]?.phase;
      if (phase == ConnectionPhase.connected) return ConnectionPhase.connected;
      if (phase == ConnectionPhase.failed || phase == ConnectionPhase.kicked) {
        return phase ?? ConnectionPhase.failed;
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    return ConnectionPhase.failed;
  }

  /// Putuskan satu server.
  Future<void> disconnect(String serverId) async {
    final conn = _connections.remove(serverId);
    if (conn != null) {
      await conn.disconnect();
      await conn.dispose();
    }
    _updateState();
  }

  /// Putuskan semua server.
  Future<void> disconnectAll() async {
    for (final conn in _connections.values) {
      await conn.disconnect();
      await conn.dispose();
    }
    _connections.clear();
    state = const ConnectionManagerState();
  }

  /// Kirim pesan ke semua server yang terhubung.
  void broadcast(SignalMessage msg) {
    for (final conn in _connections.values) {
      conn.send(msg);
    }
  }

  /// Kirim pesan ke satu server.
  bool sendTo(String serverId, SignalMessage msg) {
    return _connections[serverId]?.send(msg) ?? false;
  }

  // -- Callbacks dari ServerConnection --------------------------------------

  void _onConnectionStateChanged(ServerConnection conn) {
    final newConnections = Map<String, SignalingStatus>.from(state.connections);
    newConnections[conn.serverId] = conn.state;
    state = state.copyWith(connections: newConnections);

    // Simpan ke SQLite saat pairing berhasil.
    if (conn.state.phase == ConnectionPhase.connected) {
      _saveServer(conn);
    }
  }

  void _onConfigUpdate(ServerConnection conn, SignalMessage msg) {
    final json = <String, dynamic>{
      'transportMode': msg.str('transportMode'),
      'iceServers': msg.payload['iceServers'],
      'defaultProfile': msg.str('defaultProfile'),
    };
    json.removeWhere((_, v) => v == null);
    final config = RemoteConfig.fromJson(json);
    final newConfigs = Map<String, RemoteConfig>.from(state.configs);
    newConfigs[conn.serverId] = config;
    state = state.copyWith(configs: newConfigs);

    // Sync ke legacy provider.
    ref.read(remoteConfigProvider.notifier).apply(json);
  }

  void _onStageState(ServerConnection conn, SignalMessage msg) {
    ref
        .read(stageSnapshotProvider.notifier)
        .apply(StageSnapshot.fromMessage(msg));
  }

  void _onStageSnapshot(ServerConnection conn, SignalMessage msg) {
    ref
        .read(studioSnapshotProvider.notifier)
        .apply(StudioSnapshot.fromMessage(msg));
  }

  void _onFileUploaded(ServerConnection conn, SignalMessage msg) {
    // Pesan beralamat (`to`) adalah perintah **tarik berantai** untuk PC
    // tujuan, bukan pengumuman untuk HP. `HubSelector` yang meneruskannya;
    // bila ikut masuk daftar berkas HP, ia akan tampil seolah semua PC sudah
    // punya salinan padahal belum.
    final to = msg.str('to');
    if (to != null && to.isNotEmpty) return;
    ref.read(remoteFilesProvider.notifier).apply(msg, serverId: conn.serverId);
  }

  void _onShowResponse(ServerConnection conn, SignalMessage msg) {
    ref.read(showRequestProvider.notifier).applyResponse(msg);
  }

  Future<void> _saveServer(ServerConnection conn) async {
    try {
      final dao = ref.read(serverDaoProvider);
      await dao.upsert(
        SavedServer(
          host: conn.host,
          port: conn.port,
          name: conn.serverName,
          pin: null, // Tidak simpan PIN di database
          sessionToken: conn.sessionToken,
          lastConnectedAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      );
      // Simpan juga ke session store (backward compat).
      await _session.saveServer(host: conn.host, port: conn.port);
      await _session.setPaired(true);
      // Refresh saved servers list.
      ref.invalidate(savedServersProvider);
    } catch (e) {
      _log.warn(LogSource.signaling, 'gagal simpan server ke DB: $e');
    }
  }

  void _updateState() {
    final newConnections = <String, SignalingStatus>{};
    for (final entry in _connections.entries) {
      newConnections[entry.key] = entry.value.state;
    }
    state = state.copyWith(connections: newConnections);
  }
}

final connectionManagerProvider =
    NotifierProvider<ConnectionManager, ConnectionManagerState>(
      ConnectionManager.new,
    );
