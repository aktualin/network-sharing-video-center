import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/features/webrtc/sdp_utils.dart';

const sdpA = 'v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\n'
    'a=ice-ufrag:abcd\r\n'
    'a=fingerprint:sha-256 AA:BB:CC\r\n'
    'm=video 9 UDP/TLS/RTP/SAVPF 96\r\n';

void main() {
  test('fingerprint dan ufrag dibaca dari SDP', () {
    expect(sdpFingerprint(sdpA), 'sha-256 aa:bb:cc');
    expect(sdpIceUfrag(sdpA), 'abcd');
  });

  test('SDP tanpa atribut → null', () {
    expect(sdpFingerprint('v=0\r\n'), isNull);
    expect(sdpIceUfrag('v=0\r\n'), isNull);
  });

  test('ICE restart: ufrag berubah, fingerprint sama', () {
    final restart = sdpA.replaceAll('ice-ufrag:abcd', 'ice-ufrag:wxyz');
    expect(sdpFingerprint(restart), sdpFingerprint(sdpA));
    expect(sdpIceUfrag(restart), isNot(sdpIceUfrag(sdpA)));
  });
}
