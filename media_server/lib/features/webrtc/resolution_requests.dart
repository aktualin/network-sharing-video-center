import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../devices/connected_device.dart';
import '../devices/device_registry.dart';
import 'quality_manager.dart';

/// Menyimpan preset resolusi yang diminta tiap HP (`resolution_request`, R→S).
///
/// Resolusi yang diminta menjadi **batas atas** profil kualitas: HP yang
/// menangkap 480p tidak mungkin memenuhi permintaan bitrate profil `high`
/// (3.5 Mbps @ 1080p), jadi server tidak perlu membuang budget untuk itu.
///
/// `auto` tidak membatasi apa pun — server yang memutuskan lewat QualityManager.
class ResolutionRequests {
  ResolutionRequests(this.ref);

  final Ref ref;

  final Map<String, ResolutionPreset> _byDevice = {};

  AppLogger get _log => ref.read(loggerProvider.notifier);

  /// Preset terakhir yang diminta tiap perangkat.
  Map<String, ResolutionPreset> get requests => Map.unmodifiable(_byDevice);

  /// Profil maksimum yang boleh diberikan ke perangkat, berdasarkan
  /// resolusi yang diminta. `null` = tidak ada batas.
  QualityProfile? profileCap(String deviceId) {
    switch (_byDevice[deviceId]) {
      case ResolutionPreset.p480:
        return QualityProfile.low;
      case ResolutionPreset.p720:
        return QualityProfile.medium;
      case ResolutionPreset.p1080:
      case ResolutionPreset.auto:
      case null:
        return null;
    }
  }

  void attach() {
    ref.read(signalingHubProvider).registerHandler(
          MessageType.resolutionRequest,
          _handle,
        );
    // Buang permintaan perangkat yang sudah tidak terhubung.
    ref.listen<Map<String, ConnectedDevice>>(deviceRegistryProvider, (_, next) {
      for (final id in _byDevice.keys.toList()) {
        if (next[id]?.online != true) forget(id);
      }
    });
  }

  Future<void> _handle(WsConnection conn, SignalMessage msg) async {
    final deviceId = conn.deviceId;
    if (deviceId == null) return;
    await apply(deviceId, ResolutionPreset.fromWire(msg.str('preset')));
  }

  /// Terapkan permintaan resolusi dari satu perangkat.
  Future<void> apply(String deviceId, ResolutionPreset preset) async {
    final previous = _byDevice[deviceId];
    if (previous == preset) return;

    _byDevice[deviceId] = preset;
    _log.info(
      LogSource.webrtc,
      'perangkat minta resolusi ${preset.name}',
      deviceId: deviceId,
    );
    // Batas profil berubah → rencana kualitas dihitung ulang.
    final qm = ref.read(qualityManagerProvider);
    qm.setResolutionCap(deviceId, profileCap(deviceId));
    qm.evaluate();
  }

  void forget(String deviceId) {
    _byDevice.remove(deviceId);
    ref.read(qualityManagerProvider).setResolutionCap(deviceId, null);
  }
}

final resolutionRequestsProvider = Provider<ResolutionRequests>((ref) {
  final r = ResolutionRequests(ref);
  r.attach();
  return r;
});
