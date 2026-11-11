import '../../core/protocol/protocol.dart';
import '../webrtc/capture_sizing.dart';

/// Pengaturan yang bertahan antar aplikasi dibuka ulang.
class RemoteSettings {
  const RemoteSettings({
    this.resolutionPreset = ResolutionPreset.auto,
    this.captureScale = CaptureScale.full,
    this.micEnabled = true,
  });

  final ResolutionPreset resolutionPreset;
  final CaptureScale captureScale;

  /// Mikrofon ikut pada share layar/kamera.
  final bool micEnabled;

  RemoteSettings copyWith({
    ResolutionPreset? resolutionPreset,
    CaptureScale? captureScale,
    bool? micEnabled,
  }) => RemoteSettings(
    resolutionPreset: resolutionPreset ?? this.resolutionPreset,
    captureScale: captureScale ?? this.captureScale,
    micEnabled: micEnabled ?? this.micEnabled,
  );
}
