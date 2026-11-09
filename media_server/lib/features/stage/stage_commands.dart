import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/config_store.dart';
import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../audio/audio_mixer.dart';
import '../content/content_registry.dart';
import '../devices/device_registry.dart';
import '../webrtc/media_source.dart';
import 'layout.dart';
import 'scene.dart';
import 'stage_controller.dart';
import 'stage_state.dart';

/// Permintaan "minta tampil" dari sebuah HP.
class ShowRequest {
  const ShowRequest({
    required this.id,
    required this.deviceId,
    required this.createdAt,
    this.streamId,
    this.message,
    this.sourceId,
  });

  final String id;
  final String deviceId;
  final DateTime createdAt;
  final String? streamId;
  final String? message;

  /// sourceId lengkap (`deviceId:streamId`) bila diketahui.
  final String? sourceId;
}

/// Daftar permintaan tampil yang menunggu persetujuan operator.
class ShowRequestRegistry extends Notifier<List<ShowRequest>> {
  @override
  List<ShowRequest> build() {
    ref.keepAlive();
    return const [];
  }

  void add(ShowRequest request) => state = [...state, request];

  void remove(String id) => state = state.where((r) => r.id != id).toList();

  ShowRequest? byId(String id) {
    for (final r in state) {
      if (r.id == id) return r;
    }
    return null;
  }
}

final showRequestRegistryProvider =
    NotifierProvider<ShowRequestRegistry, List<ShowRequest>>(ShowRequestRegistry.new);

/// Menangani `show_request` (B8.3) dan `stage_command` (B8.4).
class StageCommandService {
  StageCommandService(this.ref);

  final Ref ref;

  /// Batas menunggu persetujuan operator.
  static const requestTimeout = Duration(seconds: 60);

  final Map<String, Timer> _timers = {};
  bool _attached = false;

  AppLogger get _log => ref.read(loggerProvider.notifier);
  SignalingHub get _hub => ref.read(signalingHubProvider);
  StageController get _stage => ref.read(stageControllerProvider.notifier);

  void attach() {
    if (_attached) return;
    _attached = true;
    _hub.registerHandler(MessageType.showRequest, _onShowRequest);
    _hub.registerHandler(MessageType.stageCommand, _onStageCommand);
  }

  // -------------------------------------------------------------------------
  // show_request
  // -------------------------------------------------------------------------

  Future<void> _onShowRequest(WsConnection conn, SignalMessage msg) async {
    final deviceId = conn.deviceId!;
    final streamId = msg.str('streamId');
    // Berkas/YouTube (B9.6) memakai sourceId; live disusun dari koneksi
    // pengirim sehingga HP tidak bisa meminta stream HP lain.
    final requested = msg.str('sourceId');
    final sourceId =
        requested ?? (streamId == null ? null : SourceId.live(deviceId, streamId));
    if (requested != null && !ref.read(contentRegistryProvider).containsKey(requested)) {
      conn.send(SignalMessage.showResponse(
        replyTo: msg.id,
        approved: false,
        reason: 'not_found',
      ));
      _log.warn(LogSource.stage, 'show_request untuk sumber tak dikenal ditolak',
          deviceId: deviceId);
      return;
    }
    final request = ShowRequest(
      id: msg.id,
      deviceId: deviceId,
      createdAt: DateTime.now(),
      streamId: streamId,
      message: msg.str('message'),
      sourceId: sourceId,
    );

    // Masuk daftar dulu, lalu (bila diizinkan) langsung disetujui.
    ref.read(showRequestRegistryProvider.notifier).add(request);

    final cfg = ref.read(configValueProvider);
    if (cfg.autoApproveShowRequest) {
      approve(request.id);
      return;
    }

    _log.info(LogSource.stage, 'permintaan tampil dari $deviceId', deviceId: deviceId);

    // Timeout 60 detik → tolak.
    _timers[request.id] = Timer(requestTimeout, () {
      _timers.remove(request.id);
      if (ref.read(showRequestRegistryProvider).any((r) => r.id == request.id)) {
        reject(request.id, reason: 'timeout');
      }
    });
  }

  /// Setujui permintaan: sumber masuk ke Preview (atau Program bila diminta).
  void approve(String requestId, {String target = 'preview'}) {
    final registry = ref.read(showRequestRegistryProvider.notifier);
    final request = registry.byId(requestId);
    if (request == null) return;
    registry.remove(requestId);
    _timers.remove(requestId)?.cancel();

    var slotIndex = -1;
    final sourceId = request.sourceId;
    if (sourceId != null) {
      final bus = target == 'program' ? StageBusId.program : StageBusId.preview;
      final state = ref.read(stageControllerProvider);
      final busState = bus == StageBusId.program ? state.program : state.preview;
      final empty = busState.firstEmptyIndex();
      slotIndex = empty ?? 0;
      _stage.assignSlot(bus, slotIndex, sourceId);
    }

    _hub.send(request.deviceId, SignalMessage.showResponse(
          replyTo: request.id,
          approved: true,
          target: target,
          slotIndex: slotIndex >= 0 ? slotIndex : null,
        ));
    _log.info(LogSource.stage, 'permintaan tampil disetujui ($target)',
        deviceId: request.deviceId);
    broadcastSnapshot();
  }

  /// Tolak permintaan.
  void reject(String requestId, {String reason = 'ditolak operator'}) {
    final registry = ref.read(showRequestRegistryProvider.notifier);
    final request = registry.byId(requestId);
    if (request == null) return;
    registry.remove(requestId);
    _timers.remove(requestId)?.cancel();
    _hub.send(request.deviceId, SignalMessage.showResponse(
          replyTo: request.id,
          approved: false,
          reason: reason,
        ));
    _log.info(LogSource.stage, 'permintaan tampil ditolak: $reason',
        deviceId: request.deviceId);
  }

  // -------------------------------------------------------------------------
  // stage_command (operator)
  // -------------------------------------------------------------------------

  Future<void> _onStageCommand(WsConnection conn, SignalMessage msg) async {
    final command = msg.str('command');
    if (command == null) return;
    final args = msg.payload['args'];
    final map = args is Map ? Map<String, dynamic>.from(args) : <String, dynamic>{};

    try {
      switch (command) {
        case 'setLayout':
          _stage.setLayout(_busOf(map), _str(map, 'layoutId') ?? defaultLayoutId);
        case 'assignSlot':
          _stage.assignSlot(
            _busOf(map),
            _int(map, 'slotIndex') ?? 0,
            map['sourceId'] is String ? map['sourceId'] as String : null,
          );
        case 'swapSlots':
          final a = _int(map, 'a');
          final b = _int(map, 'b');
          if (a != null && b != null) _stage.swapSlots(_busOf(map), a, b);
        case 'take':
          final transition = map['transition'] is String
              ? Transition.values.firstWhere(
                  (t) => t.name == map['transition'],
                  orElse: () => Transition.cut,
                )
              : null;
          if (transition != null) _stage.setTransition(transition);
          _stage.take();
        case 'showSingle':
          final sourceId = _str(map, 'sourceId');
          if (sourceId != null) _stage.showSingleNow(sourceId);
        case 'recallScene':
          final sceneId = _str(map, 'sceneId');
          final scene = sceneId == null
              ? null
              : ref.read(sceneRegistryProvider.notifier).byId(sceneId);
          if (scene != null) {
            _stage.recallScene(scene, _busOf(map), _resolveSource);
          }
        case 'saveScene':
          final name = _str(map, 'name') ?? 'Scene';
          _saveScene(name);
        case 'setMasterVolume':
          final value = _double(map, 'value');
          if (value != null) ref.read(audioMixerProvider.notifier).setMaster(value);
        case 'setSourceVolume':
          final sourceId = _str(map, 'sourceId');
          final value = _double(map, 'value');
          if (sourceId != null && value != null) {
            ref.read(audioMixerProvider.notifier).setSourceVolume(sourceId, value);
          }
          if (sourceId != null && map['mute'] is bool) {
            ref
                .read(audioMixerProvider.notifier)
                .setSourceMuted(sourceId, map['mute'] as bool);
          }
        default:
          _log.warn(LogSource.stage, 'stage_command tidak dikenal: $command');
      }
    } catch (e) {
      _log.error(LogSource.stage, 'gagal menjalankan stage_command $command: $e');
      conn.send(SignalMessage.error(
        code: ErrorCode.internal,
        message: 'gagal menjalankan $command',
        replyTo: msg.id,
      ));
      return;
    }

    broadcastSnapshot();
  }

  StageBusId _busOf(Map<String, dynamic> map) =>
      _str(map, 'target') == 'program' ? StageBusId.program : StageBusId.preview;

  String? _str(Map<String, dynamic> map, String key) {
    final v = map[key];
    return v is String ? v : null;
  }

  int? _int(Map<String, dynamic> map, String key) {
    final v = map[key];
    return v is int ? v : null;
  }

  double? _double(Map<String, dynamic> map, String key) {
    final v = map[key];
    return v is num ? v.toDouble() : null;
  }

  /// Cari sourceId live milik perangkat (paling sesuai dengan `kind`).
  String? _resolveSource(String deviceId, StreamKind? kind) {
    final live = ref.read(liveSourcesProvider);
    for (final source in live.values) {
      if (source.deviceId != deviceId) continue;
      if (kind != null && source.kind != kind) continue;
      return source.sourceId;
    }
    return null;
  }

  void _saveScene(String name) {
    final state = ref.read(stageControllerProvider);
    final id = 's${DateTime.now().millisecondsSinceEpoch}';
    final scene = sceneFromState(id: id, name: name, state: state);
    ref.read(sceneRegistryProvider.notifier).add(scene);
    ref.read(sceneStoreProvider).schedule(ref.read(sceneRegistryProvider));
  }

  // -------------------------------------------------------------------------
  // Snapshot untuk operator
  // -------------------------------------------------------------------------

  /// Kirim `stage_snapshot` ke semua operator.
  void broadcastSnapshot() {
    final state = ref.read(stageControllerProvider);
    final mix = ref.read(audioMixerProvider);
    final devices = ref.read(deviceRegistryProvider);
    final content = ref.read(contentRegistryProvider);
    final live = ref.read(liveSourcesProvider);

    final sources = <Map<String, dynamic>>[];
    for (final source in live.values) {
      sources.add({
        'sourceId': source.sourceId,
        'type': source.kind.name,
        'deviceName': devices[source.deviceId]?.name ?? source.deviceId,
        'deviceId': source.deviceId,
        'isLive': true,
      });
    }
    for (final c in content.values) {
      if (c.isLive) continue;
      sources.add({
        'sourceId': c.id,
        'type': c.type.name,
        'deviceName': c.title,
        'isLive': false,
      });
    }

    final snapshot = SignalMessage.stageSnapshot({
      'preview': _busJson(state.preview),
      'program': _busJson(state.program),
      'sources': sources,
      'scenes': [
        for (final s in ref.read(sceneRegistryProvider))
          {'id': s.id, 'name': s.name, 'hotkey': ?s.hotkey},
      ],
      'audio': {
        'master': mix.master,
        'mode': mix.mode.wire,
      },
    });

    _hub.broadcast(snapshot, onlyRole: Role.operator);
  }

  Map<String, dynamic> _busJson(StageBus bus) => {
        'layoutId': bus.layoutId,
        'slots': [for (final s in bus.slots) s.toJson()],
      };
}

final stageCommandServiceProvider = Provider<StageCommandService>((ref) {
  final service = StageCommandService(ref);
  ref.keepAlive();
  ref.onDispose(() {
    for (final t in service._timers.values) {
      t.cancel();
    }
    service._timers.clear();
  });
  return service;
});
