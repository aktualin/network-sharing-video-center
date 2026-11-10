import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/protocol/protocol.dart';
import '../devices/device_registry.dart';
import '../output/output_manager.dart';
import '../webrtc/media_source.dart';
import 'stage_commands.dart';
import 'stage_controller.dart';
import 'stage_persistence.dart';
import 'stage_state.dart';

/// Sinkronisasi state stage ke perangkat (docs/08: stage_sync).
///
/// Menghitung status tiap perangkat (on_air / preview / standby) lalu
/// mengirim `stage_state` hanya ke perangkat yang statusnya berubah.
class StageSync {
  StageSync(this.ref);

  final Ref ref;
  Timer? _timer;

  /// Cache status terakhir per perangkat.
  final Map<String, _DeviceStage> _cache = {};

  AppLogger get _log => ref.read(loggerProvider.notifier);
  SignalingHub get _hub => ref.read(signalingHubProvider);

  void start() {
    ref.listen(stageControllerProvider, (prev, next) {
      broadcast(next);
      ref.read(stagePersistenceProvider).schedule(next);
    });
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      // Kosongkan slot sumber yang hilang lebih lama dari grace period.
      ref.read(stageControllerProvider.notifier).tick();
    });
    unawaited(_restore());
  }

  /// Pulihkan state stage dari stage.json saat server start.
  Future<void> _restore() async {
    final saved = await ref.read(stagePersistenceProvider).load();
    if (saved == null) return;
    ref.read(stageControllerProvider.notifier).replace(saved);
    _log.info(LogSource.stage, 'State stage dipulihkan dari stage.json');
    broadcast(saved);
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Kirim status stage ke semua perangkat.
  void broadcast(StageState state) {
    final devices = ref.read(deviceRegistryProvider);
    for (final device in devices.values) {
      if (!device.online) {
        _cache.remove(device.deviceId);
        continue;
      }
      final live = ref.read(liveSourcesProvider);
      final info = computeDeviceStage(
        state,
        device.deviceId,
        kindOf: (id) => live[id]?.kind.name,
      );

      final cache = _cache[device.deviceId];
      final changed =
          cache == null ||
          cache.status != info.status ||
          cache.programKey != _key(info.programSlots) ||
          cache.previewKey != _key(info.previewSlots);
      if (!changed) continue;

      _cache[device.deviceId] = _DeviceStage(
        status: info.status,
        programKey: _key(info.programSlots),
        previewKey: _key(info.previewSlots),
      );

      _hub.send(
        device.deviceId,
        SignalMessage.stageState(
          status: info.status,
          layoutId: state.program.layoutId,
          slots: info.programSlots,
          previewSlots: info.previewSlots,
        ),
      );

      // Perbarui badge di halaman Perangkat & Konten.
      ref
          .read(deviceRegistryProvider.notifier)
          .setStageStatus(device.deviceId, info.status);
    }

    // Kirim snapshot penuh ke HP operator.
    ref.read(stageCommandServiceProvider).broadcastSnapshot();
  }

  String _key(List<Map<String, dynamic>> slots) =>
      slots.map((s) => '${s['index']}:${s['sourceId']}').join(',');

  /// Dipanggil saat sumber baru masuk (dari PeerManager).
  ///
  /// Auto-show: HP yang mulai share LANGSUNG tampil di Program + output PC
  /// otomatis fullscreen, tanpa operator menekan apa pun.
  void onSourceAdded(String sourceId) {
    _remapReconnectedDevice(sourceId);
    final videoIds = _liveVideoSourceIds();
    final controller = ref.read(stageControllerProvider.notifier);
    controller.autoShowSources(videoIds);
    // Fallback autoFill lama tetap jalan bila tidak ada sumber video (mis. mic).
    if (videoIds.isEmpty) controller.onSourceAdded(sourceId);
    broadcast(ref.read(stageControllerProvider));
    // Otomatis fullscreen saat ada sumber video (bisa di-Esc / diperkecil).
    // Hanya bila ada monitor kedua — dengan satu monitor, dashboard
    // operator ikut tertutup dan aplikasi terlihat hitam.
    if (videoIds.isNotEmpty) {
      unawaited(ref.read(outputManagerProvider.notifier).autoEnable());
    }
  }

  /// ID semua sumber live yang punya video (layar/kamera), terurut stabil.
  List<String> _liveVideoSourceIds() {
    final live = ref.read(liveSourcesProvider);
    final ids =
        live.values.where((s) => s.hasVideo).map((s) => s.sourceId).toList()
          ..sort();
    return ids;
  }

  /// Kalau HP reconnect dengan streamId baru, slot yang menunjuk stream lama
  /// diarahkan ke stream baru (biar layout tidak hilang).
  void _remapReconnectedDevice(String sourceId) {
    final deviceId = SourceId.deviceOf(sourceId);
    if (deviceId == null) return;
    final live = ref.read(liveSourcesProvider);
    final state = ref.read(stageControllerProvider);
    final stale = <String>{};
    for (final bus in [state.preview, state.program]) {
      for (final slot in bus.slots) {
        final id = slot.sourceId;
        if (id == null) continue;
        if (SourceId.deviceOf(id) != deviceId) continue;
        if (live.containsKey(id)) continue;
        stale.add(id);
      }
    }
    final controller = ref.read(stageControllerProvider.notifier);
    for (final old in stale) {
      controller.remapSource(old, sourceId);
      _log.info(LogSource.stage, 'Slot dipulihkan: $old → $sourceId');
    }
  }

  /// Dipanggil saat perangkat/sumber hilang.
  ///
  /// Auto-show: susun ulang Program dari sumber video yang tersisa. Bila sudah
  /// tidak ada sumber video sama sekali, keluar dari output fullscreen.
  void onSourceLost(String sourceId) {
    ref.read(stageControllerProvider.notifier).onSourceLost(sourceId);
    final videoIds = _liveVideoSourceIds();
    if (videoIds.isNotEmpty) {
      ref.read(stageControllerProvider.notifier).autoShowSources(videoIds);
    } else if (ref.read(outputManagerProvider).active) {
      unawaited(ref.read(outputManagerProvider.notifier).disable());
    }
    broadcast(ref.read(stageControllerProvider));
  }
}

/// Status stage untuk satu perangkat (dihitung murni, mudah diuji).
class DeviceStageInfo {
  const DeviceStageInfo({
    required this.status,
    required this.programSlots,
    required this.previewSlots,
  });

  final StageStatus status;
  final List<Map<String, dynamic>> programSlots;
  final List<Map<String, dynamic>> previewSlots;
}

/// Slot milik satu perangkat pada sebuah bus.
List<Map<String, dynamic>> slotsOfDevice(
  StageBus bus,
  String deviceId, {
  String? Function(String sourceId)? kindOf,
}) {
  final out = <Map<String, dynamic>>[];
  for (final slot in bus.slots) {
    final sourceId = slot.sourceId;
    if (sourceId == null) continue;
    if (SourceId.deviceOf(sourceId) != deviceId) continue;
    final kind = kindOf?.call(sourceId);
    out.add({
      'sourceId': sourceId,
      'deviceId': deviceId,
      'index': slot.index,
      'kind': ?kind,
      if (slot.label != null) 'label': slot.label,
    });
  }
  return out;
}

/// Hitung status on_air / preview / standby untuk satu perangkat
/// (docs/08-stage-design.md).
DeviceStageInfo computeDeviceStage(
  StageState state,
  String deviceId, {
  String? Function(String sourceId)? kindOf,
}) {
  final programSlots = slotsOfDevice(state.program, deviceId, kindOf: kindOf);
  final previewSlots = slotsOfDevice(state.preview, deviceId, kindOf: kindOf);
  final status = programSlots.isNotEmpty
      ? StageStatus.onAir
      : previewSlots.isNotEmpty
      ? StageStatus.preview
      : StageStatus.standby;
  return DeviceStageInfo(
    status: status,
    programSlots: programSlots,
    previewSlots: previewSlots,
  );
}

class _DeviceStage {
  _DeviceStage({
    required this.status,
    required this.programKey,
    required this.previewKey,
  });

  final StageStatus status;
  final String programKey;
  final String previewKey;
}

final stageSyncProvider = Provider<StageSync>((ref) {
  final sync = StageSync(ref);
  ref.keepAlive();
  ref.onDispose(sync.stop);
  return sync;
});
