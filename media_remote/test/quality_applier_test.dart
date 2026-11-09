import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/webrtc/quality_applier.dart';

void main() {
  SignalMessage req({double scale = 2.25}) => SignalMessage.qualityRequest(
        streamId: 's1',
        profile: QualityProfile.low,
        maxBitrateKbps: 600,
        maxFps: 20,
        scaleDown: scale,
      );

  test('quality_request → target encoder', () {
    final t = QualityTarget.fromMessage(req(), kind: StreamKind.camera)!;
    expect(t.streamId, 's1');
    expect(t.profile, QualityProfile.low);
    expect(t.maxBitrateBps, 600000);
    expect(t.maxFramerate, 20);
    expect(t.scaleResolutionDownBy, closeTo(2.25, 0.001));
  });

  test('layar mempertahankan resolusi', () {
    final t = QualityTarget.fromMessage(req(), kind: StreamKind.screen)!;
    expect(t.scaleResolutionDownBy, 1.0);
  });

  test('scaleDown < 1 dinaikkan ke 1, pesan tidak lengkap → null', () {
    expect(QualityTarget.fromMessage(req(scale: 0.5))!.scaleResolutionDownBy, 1.0);
    final broken = SignalMessage(type: MessageType.qualityRequest, payload: {'streamId': 's1'});
    expect(QualityTarget.fromMessage(broken), isNull);
  });
}
