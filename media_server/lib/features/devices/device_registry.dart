import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/config_store.dart';
import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../activity/activity_feed.dart';
import 'connected_device.dart';

/// Daftar perangkat + ping loop + aksi operator.
class DeviceRegistry extends Notifier<Map<String, ConnectedDevice>> {
  static const pingInterval = Duration(seconds: 2);
  static const maxMissed = 3;
  static const historyLen = 30; // 30 × 2 s = 60 s
  static const avgWindow = 5;
  static const offlineRetention = Duration(minutes: 5);

  /// Irama ping: satu "slot" setiap [_pingTick] milidetik.
  ///
  /// Ping ke banyak PC sekaligus (100 PC) menjatuhkan semua frame WebSocket
  /// di detik yang sama. Ping disebar ke [_pingSlots] slot supaya tidak
  /// ada lonjakan; setiap PC tetap diping tiap [pingInterval].
  static const pingTick = Duration(milliseconds: 500);

  /// Jumlah slot ping per satu interval (2 s / 500 ms = 4).
  static const pingSlots = 4;

  Timer? _timer;
  int _tickIndex = 0;

  @override
  Map<String, ConnectedDevice> build() {
    ref.keepAlive();
    ref.onDispose(() => _timer?.cancel());
    return const {};
  }

  AppLogger get _log => ref.read(loggerProvider.notifier);
  SignalingHub get _hub => ref.read(signalingHubProvider);

  // ---------------------------------------------------------------------------
  // Query
  // ---------------------------------------------------------------------------

  ConnectedDevice? operator [](String id) => state[id];
  String nameOf(String id) => state[id]?.name ?? id;
  Iterable<ConnectedDevice> get online => state.values.where((d) => d.online);

  // ---------------------------------------------------------------------------
  // Lifecycle koneksi (dipanggil SignalingHub)
  // ---------------------------------------------------------------------------

  void onConnected(
    WsConnection conn,
    Json hello, {
    required String displayName,
  }) {
    final id = conn.deviceId!;
    final now = DateTime.now();
    final caps =
        (hello['capabilities'] as Map?)?.map(
          (k, v) => MapEntry('$k', v == true),
        ) ??
        const <String, bool>{};
    final d = ConnectedDevice(
      deviceId: id,
      name: displayName,
      model: hello['model'] as String? ?? '—',
      osVersion: hello['osVersion'] as String? ?? '—',
      appVersion: hello['appVersion'] as String? ?? '—',
      ip: conn.remoteAddress,
      role: conn.role,
      connectedAt: now,
      lastSeen: now,
      capabilities: caps,
    );
    state = {...state, id: d};
    startPingLoop();
  }

  void onDisconnected(String id) {
    final d = state[id];
    if (d == null) return;
    state = {
      ...state,
      id: d.copyWith(
        online: false,
        clearWsPing: true,
        clearLastPing: true,
        missedPings: 0,
        activeStreams: const [],
        transport: null,
        stageStatus: StageStatus.standby,
      ),
    };
  }

  void remove(String id) {
    final next = {...state}..remove(id);
    state = next;
  }

  // ---------------------------------------------------------------------------
  // Ping
  // ---------------------------------------------------------------------------

  void startPingLoop() {
    _timer ??= Timer.periodic(pingTick, (_) => _tick());
  }

  /// Slot ping untuk sebuah device (deterministik, tersebar merata).
  ///
  /// Fungsi murni supaya sebaran ping bisa diuji tanpa jaringan.
  static int pingSlot(String deviceId, int slots) {
    if (slots <= 1) return 0;
    var hash = 0;
    for (final unit in deviceId.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return hash % slots;
  }

  /// True bila device ini gilirannya ping pada slot tertentu.
  static bool isPingTurn(String deviceId, int slot, int slots) =>
      pingSlot(deviceId, slots) == slot % slots;

  void _tick() {
    final now = DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    final next = <String, ConnectedDevice>{};
    var changed = false;
    final slot = _tickIndex % pingSlots;
    _tickIndex++;

    for (final e in state.entries) {
      var d = e.value;
      if (!d.online) {
        // Buang yang sudah lama offline.
        if (now.difference(d.lastSeen) > offlineRetention) {
          changed = true;
          continue;
        }
        next[e.key] = d;
        continue;
      }

      final lastPing = d.lastPingT;
      if (lastPing != null && nowMs - lastPing >= pingInterval.inMilliseconds) {
        // Ping sebelumnya belum dijawab dalam satu interval → missed +1.
        // Dihitung per interval (bukan per tick) supaya batas [maxMissed]
        // tetap berarti 3 × [pingInterval].
        final missed = d.missedPings + 1;
        if (missed >= maxMissed) {
          _log.warn(
            LogSource.device,
            '${d.name} tidak membalas $missed ping → memutus',
            deviceId: d.deviceId,
          );
          _hub.kick(d.deviceId, reason: 'ping_timeout');
          d = d.copyWith(
            online: false,
            missedPings: 0,
            clearLastPing: true,
            clearWsPing: true,
          );
          next[e.key] = d;
          changed = true;
          continue;
        }
        d = d.copyWith(missedPings: missed);
        changed = true;
      }

      // Ping hanya pada gilirannya supaya 100 PC tidak diping serempak.
      if (isPingTurn(d.deviceId, slot, pingSlots)) {
        final ping = SignalMessage.ping(t: nowMs);
        if (_hub.send(d.deviceId, ping)) {
          d = d.copyWith(lastPingT: nowMs);
          changed = true;
        }
      }
      next[e.key] = d;
    }
    if (changed) state = next;
  }

  void onPong(String id, int t) {
    final d = state[id];
    if (d == null) return;
    final rtt = DateTime.now().millisecondsSinceEpoch - t;
    if (rtt < 0 || rtt > 60000) return;
    final hist = [...d.pingHistory, rtt];
    if (hist.length > historyLen) hist.removeRange(0, hist.length - historyLen);
    final window = hist.length > avgWindow
        ? hist.sublist(hist.length - avgWindow)
        : hist;
    final avg = (window.reduce((a, b) => a + b) / window.length).round();
    state = {
      ...state,
      id: d.copyWith(
        wsPingMs: avg,
        pingHistory: hist,
        missedPings: 0,
        clearLastPing: true,
        lastSeen: DateTime.now(),
        online: true,
      ),
    };
  }

  void onStats(String id, Json s) {
    final d = state[id];
    if (d == null) return;
    int? asInt(Object? v) => v is num ? v.round() : null;
    double? asDouble(Object? v) => v is num ? v.toDouble() : null;
    final w = asInt(s['width']);
    final h = asInt(s['height']);
    state = {
      ...state,
      id: d.copyWith(
        rtcRttMs: asInt(s['rttMs']),
        packetLoss: asDouble(s['lossPct']),
        bitrateKbps: asInt(s['bitrateKbps']),
        fps: asInt(s['fps']),
        resolution: w != null && h != null ? '${w}x$h' : null,
        transport: s['transport'] as String?,
        candidateType: s['candidateType'] as String?,
        lastSeen: DateTime.now(),
      ),
    };
  }

  // ---------------------------------------------------------------------------
  // Dipanggil fitur lain
  // ---------------------------------------------------------------------------

  void setStreams(String id, List<ActiveStream> streams) {
    final d = state[id];
    if (d == null) return;
    state = {...state, id: d.copyWith(activeStreams: streams)};
  }

  void addStream(String id, ActiveStream s) {
    final d = state[id];
    if (d == null) return;
    final list = [...d.activeStreams.where((x) => x.streamId != s.streamId), s];
    state = {...state, id: d.copyWith(activeStreams: list)};
  }

  /// Tandai (atau kosongkan) status audio sebuah stream.
  ///
  /// Dipakai server saat track audio benar-benar tiba lewat `onTrack` —
  /// itu bukti track mic masuk ke server, bukan sekadar klaim HP di
  /// pesan `stream_started`.
  void setStreamHasAudio(String id, String streamId, bool hasAudio) {
    final d = state[id];
    if (d == null) return;
    final list = [
      for (final s in d.activeStreams)
        if (s.streamId == streamId)
          ActiveStream(
            streamId: s.streamId,
            kind: s.kind,
            width: s.width,
            height: s.height,
            fps: s.fps,
            hasAudio: hasAudio,
          )
        else
          s,
    ];
    state = {...state, id: d.copyWith(activeStreams: list)};
  }

  void removeStream(String id, String streamId) {
    final d = state[id];
    if (d == null) return;
    state = {
      ...state,
      id: d.copyWith(
        activeStreams: d.activeStreams
            .where((x) => x.streamId != streamId)
            .toList(),
      ),
    };
  }

  void setStageStatus(String id, StageStatus status) {
    final d = state[id];
    if (d == null || d.stageStatus == status) return;
    state = {...state, id: d.copyWith(stageStatus: status)};
  }

  void setTransport(
    String id, {
    String? protocol,
    String? candidateType,
    int? rttMs,
  }) {
    final d = state[id];
    if (d == null) return;
    state = {
      ...state,
      id: d.copyWith(
        transport: protocol,
        candidateType: candidateType,
        rtcRttMs: rttMs,
      ),
    };
  }

  // ---------------------------------------------------------------------------
  // Aksi operator
  // ---------------------------------------------------------------------------

  Future<void> kick(String id) async {
    _log.info(LogSource.device, '${nameOf(id)} diputus operator', deviceId: id);
    await _hub.kick(id, reason: 'operator');
  }

  Future<void> block(String id) async {
    await ref
        .read(configProvider.notifier)
        .mutate((c) => c.copyWith(blockedDevices: {...c.blockedDevices, id}));
    _log.warn(LogSource.device, '${nameOf(id)} diblokir', deviceId: id);
    ref
        .read(activityFeedProvider.notifier)
        .add('${nameOf(id)} diblokir', ActivityKind.device);
    await _hub.kick(id, reason: 'blocked');
    remove(id);
  }

  Future<void> unblock(String id) async {
    await ref
        .read(configProvider.notifier)
        .mutate(
          (c) => c.copyWith(blockedDevices: {...c.blockedDevices}..remove(id)),
        );
    _log.info(LogSource.device, 'blokir $id dicabut');
  }

  Future<void> rename(String id, String name) async {
    final n = name.trim();
    if (n.isEmpty) return;
    await ref
        .read(configProvider.notifier)
        .mutate((c) => c.copyWith(deviceNames: {...c.deviceNames, id: n}));
    final d = state[id];
    if (d != null) state = {...state, id: d.copyWith(name: n)};
  }

  Future<void> setRole(String id, Role role) async {
    await ref.read(configProvider.notifier).mutate((c) {
      final ops = {...c.operatorDevices};
      if (role == Role.operator) {
        ops.add(id);
      } else {
        ops.remove(id);
      }
      return c.copyWith(operatorDevices: ops);
    });
    _hub.setRole(id, role);
    final d = state[id];
    if (d != null) state = {...state, id: d.copyWith(role: role)};
    _log.info(
      LogSource.device,
      '${nameOf(id)} → role ${role.name}',
      deviceId: id,
    );
    // Remote perlu tahu role barunya: putus halus, remote reconnect dan menerima hello_ack baru.
    await _hub.kick(id, reason: 'role_changed');
  }
}

final deviceRegistryProvider =
    NotifierProvider<DeviceRegistry, Map<String, ConnectedDevice>>(
      DeviceRegistry.new,
    );

/// Daftar perangkat terurut: online dulu, lalu nama.
final sortedDevicesProvider = Provider<List<ConnectedDevice>>((ref) {
  final list = ref.watch(deviceRegistryProvider).values.toList();
  list.sort((a, b) {
    if (a.online != b.online) return a.online ? -1 : 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return list;
});

final onlineCountProvider = Provider<int>(
  (ref) =>
      ref.watch(deviceRegistryProvider).values.where((d) => d.online).length,
);

final avgPingProvider = Provider<int?>((ref) {
  final pings = ref
      .watch(deviceRegistryProvider)
      .values
      .where((d) => d.online && d.wsPingMs != null)
      .map((d) => d.wsPingMs!)
      .toList();
  if (pings.isEmpty) return null;
  return (pings.reduce((a, b) => a + b) / pings.length).round();
});
