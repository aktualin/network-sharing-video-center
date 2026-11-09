import '../../core/protocol/protocol.dart';

/// Target encoder dari `quality_request` (B10.3), tanpa plugin native
/// supaya bisa diuji. Diterapkan lewat `RTCRtpSender.setParameters`.
class QualityTarget {
  const QualityTarget({
    required this.streamId,
    required this.profile,
    required this.maxBitrateBps,
    required this.maxFramerate,
    required this.scaleResolutionDownBy,
  });

  final String streamId;
  final QualityProfile profile;
  final int maxBitrateBps;
  final int maxFramerate;
  final double scaleResolutionDownBy;

  /// Null kalau pesan tidak lengkap.
  static QualityTarget? fromMessage(SignalMessage msg, {StreamKind? kind}) {
    final streamId = msg.str('streamId');
    final kbps = msg.payload['maxBitrateKbps'];
    final fps = msg.payload['maxFps'];
    if (streamId == null || kbps is! num || fps is! num) return null;
    var scale = msg.payload['scaleDown'] is num
        ? (msg.payload['scaleDown'] as num).toDouble()
        : 1.0;
    if (scale < 1.0) scale = 1.0;
    // Layar: teks harus tetap terbaca → resolusi dipertahankan, fps/bitrate
    // yang turun (docs/06: degradationPreference maintain-resolution).
    if (kind == StreamKind.screen) scale = 1.0;
    return QualityTarget(
      streamId: streamId,
      profile: QualityProfile.fromWire(msg.str('profile')),
      maxBitrateBps: (kbps * 1000).round().clamp(50000, 20000000),
      maxFramerate: fps.round().clamp(1, 60),
      scaleResolutionDownBy: scale,
    );
  }

}
