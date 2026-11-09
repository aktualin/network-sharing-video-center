import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/webrtc/ice_filter.dart';

void main() {
  const udpHost =
      'candidate:842163049 1 udp 1677729535 192.168.1.5 54321 typ host generation 0';
  const tcpHost =
      'candidate:123 1 tcp 1518280447 192.168.1.5 9 typ host tcptype active';

  test('candidateProtocol membaca udp dan tcp', () {
    expect(candidateProtocol(udpHost), 'udp');
    expect(candidateProtocol(tcpHost), 'tcp');
    expect(candidateProtocol('candidate:1 1 1677729535 192.168.1.5 54321'), isNull);
  });

  test('filter sesuai mode transport', () {
    expect(allowCandidateString(udpHost, TransportMode.auto), isTrue);
    expect(allowCandidateString(udpHost, TransportMode.udpOnly), isTrue);
    expect(allowCandidateString(tcpHost, TransportMode.udpOnly), isFalse);
    expect(allowCandidateString(tcpHost, TransportMode.tcpOnly), isTrue);
    expect(allowCandidateString(udpHost, TransportMode.tcpOnly), isFalse);
  });
}
