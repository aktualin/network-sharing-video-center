import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nsvc_shared/nsvc_shared.dart';

import '../../core/config/session_store.dart';
import '../../core/database/server_dao.dart';
import '../../core/logger/app_logger.dart';
import '../stage/stage_status.dart';
import '../stage/studio_snapshot.dart';
import '../upload/upload_service.dart';
import 'connection_state.dart';
import 'remote_broadcast.dart';
import 'remote_config.dart';
import 'server_connection.dart';

/// State gabungan semua koneksi server.
class ConnectionManagerState {
  const ConnectionManagerState({
    this.connections = const {},
    this.configs = const {},
    this.lastBroadcast = const BroadcastReport(),
  });

  /// Map serverId → state koneksi.
  final Map<String, SignalingStatus> connections;

  /// Map serverId → config (ICE servers dll).
  final Map<String, RemoteConfig> configs;

  /// Laporan broadcast terakhir (Stage 6) — ditampilkan ringkas di page
  /// pengirim: berapa PC yang terkirim dan berapa yang gagal.
  final BroadcastReport lastBroadcast;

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
    BroadcastReport? lastBroadcast,
  }) => ConnectionManagerState(
    connections: connections ?? this.connections,
    configs: configs ?? this.configs,
    lastBroadcast: lastBroadcast ?? this.lastBroadcast,
  );
}

/// Target satu server untuk [ConnectionManager.connectMany].
class ServerTarget {
  const ServerTarget({required this.host, required this.port, this.pin = ''});

  final String host;
  final int port;

  /// PIN 4 digit. Kosong berarti "coba tanpa PIN" — dipakai untuk server
  /// yang pernah melakukan pairing (server remembers pairing 24 jam).
  final String pin;

  String get serverId => '$host:$port';

  @override
  bool operator ==(Object other) =>
      other is ServerTarget && other.serverId == serverId;

  @override
  int get hashCode => serverId.hashCode;

  @override
  String toString() => 'ServerTarget($serverId)';
}

/// Hasil batch connect: satu entri per target, urutan sama.
class BatchConnectResult {
  const BatchConnectResult(this.targets, this.connected, this.failed);

  final List<ServerTarget> targets;

  /// Index target yang berhasil `connected`.
  final List<int> connected;

  /// Index target yang gagal / tidak terjawab.
  final List<int> failed;

  int get total => targets.length;

  bool get allConnected => failed.isEmpty;
}

/// Mengelola banyak `ServerConnection` sekaligus.
class ConnectionManager extends Notifier<ConnectionManagerState> {
  final Map<String, ServerConnection> _connections = {};

  /// Kumpulan perubahan state yang ditunda emit (lihat [_scheduleEmit]).
  final Map<String, SignalingStatus> _pending = {};

  /// True saat [connectMany] sedang berjalan: state tidak di-emit per
  /// koneksi, tapi digabung jadi satu emit di akhir batch.
  int _batchDepth = 0;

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

  /// Hubungkan ke banyak server sekaligus ("Hubungkan semua").
  ///
  /// Semua koneksi dibuka paralel, tapi perubahan state **digabung** jadi satu
  /// emit di akhir batch — 100 server tidak boleh memicu 100 rebuild UI.
  /// PIN per target dipakai apa adanya; target dengan PIN kosong dicoba
  /// tanpa PIN (server yang pernah pairing menerima perangkatnya 24 jam).
  ///
  /// Hasil per target dikembalikan dalam urutan input.
  Future<BatchConnectResult> connectMany(
    List<ServerTarget> targets, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (targets.isEmpty) {
      return const BatchConnectResult([], [], []);
    }

    _batchDepth++;
    try {
      final phases = await Future.wait([
        for (final t in targets)
          connectAndAwait(
            host: t.host,
            port: t.port,
            pin: t.pin,
            timeout: timeout,
          ),
      ]);

      final connected = <int>[];
      final failed = <int>[];
      for (var i = 0; i < phases.length; i++) {
        if (phases[i] == ConnectionPhase.connected) {
          connected.add(i);
        } else {
          failed.add(i);
        }
      }
      return BatchConnectResult(targets, connected, failed);
    } finally {
      _batchDepth--;
      _flushPending();
    }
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
  ///
  /// Broadcast ikut antrean ber-rate-limit (Stage 6): 100 PC tidak boleh
  /// menerima 100 frame sekaligus. Laporan hasilnya disimpan di state
  /// ([ConnectionManagerState.lastBroadcast]).
  void broadcast(SignalMessage msg) {
    unawaited(
      _dispatcher.broadcast(msg).then((report) {
        state = state.copyWith(lastBroadcast: report);
      }),
    );
  }

  /// Kirim pesan dan tunggu laporan hasil (untuk UI yang perlu menampilkan
  /// ringkasan).
  Future<BroadcastReport> broadcastAndReport(SignalMessage msg) async {
    final report = await _dispatcher.broadcast(msg);
    state = state.copyWith(lastBroadcast: report);
    return report;
  }

  /// Pengirim broadcast berantrean.
  late final RemoteBroadcastDispatcher _dispatcher = RemoteBroadcastDispatcher(
    this,
  );

  /// Kirim pesan ke satu server.
  bool sendTo(String serverId, SignalMessage msg) {
    return _connections[serverId]?.send(msg) ?? false;
  }

  /// Ganti nama alias server [serverId] menjadi [rawName].
  ///
  /// Nama disimpan **di PC**, lalu PC mengumumkannya lewat `server_info` ke
  /// semua HP — termasuk HP ini, yang lalu menyimpannya ke daftar PC
  /// tersimpan. Karena itu server harus sedang terhubung. Menunggu
  /// konfirmasi itu maksimal [timeout].
  Future<RenameServerResult> renameServer(
    String serverId,
    String rawName, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final name = sanitizeServerName(rawName);
    if (name == null) return RenameServerResult.invalidName;
    final conn = _connections[serverId];
    if (conn == null || !conn.isConnected) {
      return RenameServerResult.notConnected;
    }
    if (!conn.send(SignalMessage.serverRename(name: name))) {
      return RenameServerResult.notConnected;
    }
    _log.info(LogSource.signaling, '[$serverId] minta ganti nama → "$name"');
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final current = _connections[serverId];
      if (current == null || !current.isConnected) {
        return RenameServerResult.notConnected;
      }
      if (current.serverName == name) return RenameServerResult.renamed;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!ref.mounted) return RenameServerResult.notConnected;
    }
    _log.warn(LogSource.signaling, '[$serverId] ganti nama tidak dikonfirmasi');
    return RenameServerResult.timeout;
  }

  // -- Callbacks dari ServerConnection --------------------------------------

  void _onConnectionStateChanged(ServerConnection conn) {
    // Simpan ke SQLite saat pairing berhasil.
    if (conn.state.phase == ConnectionPhase.connected) {
      _saveServer(conn);
    }

    if (_batchDepth > 0) {
      // Di dalam batch: kumpulkan dulu, emit sekali di akhir (lihat
      // [_flushPending]). 100 koneksi tidak boleh memicu 100 rebuild UI.
      _pending[conn.serverId] = conn.state;
      return;
    }
    _emit(conn.serverId, conn.state);
  }

  /// Emit satu perubahan state.
  void _emit(String serverId, SignalingStatus status) {
    final next = Map<String, SignalingStatus>.from(state.connections);
    next[serverId] = status;
    state = state.copyWith(connections: next);
  }

  /// Gabungkan perubahan tertunda jadi satu emit.
  void _flushPending() {
    if (_pending.isEmpty) return;
    final next = Map<String, SignalingStatus>.from(state.connections);
    next.addAll(_pending);
    _pending.clear();
    state = state.copyWith(connections: next);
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
    if (!ref.mounted) return;
    final session = _session;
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
      await session.saveServer(host: conn.host, port: conn.port);
      await session.setPaired(true);
      // Provider bisa dibuang selama menunggu I/O (mis. app ditutup).
      if (!ref.mounted) return;
      // Refresh saved servers list.
      ref.invalidate(savedServersProvider);
    } catch (e) {
      if (!ref.mounted) return;
      _log.warn(LogSource.signaling, 'gagal simpan server ke DB: $e');
    }
  }

  void _updateState() {
    if (_batchDepth > 0) return; // emit digabung di [_flushPending]
    final newConnections = <String, SignalingStatus>{};
    for (final entry in _connections.entries) {
      newConnections[entry.key] = entry.value.state;
    }
    state = state.copyWith(connections: newConnections);
  }
}

/// Hasil [ConnectionManager.renameServer].
enum RenameServerResult {
  /// PC menyimpan nama baru dan sudah mengumumkannya.
  renamed,

  /// Nama kosong setelah dinormalisasi.
  invalidName,

  /// PC tidak terhubung — nama hanya bisa diganti lewat koneksi aktif.
  notConnected,

  /// PC tidak mengonfirmasi dalam batas waktu.
  timeout,
}

final connectionManagerProvider =
    NotifierProvider<ConnectionManager, ConnectionManagerState>(
      ConnectionManager.new,
    );
