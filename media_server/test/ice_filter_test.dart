import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/webrtc/ice_filter.dart';

void main() {
  const udpHost =
      'candidate:842163049 1 udp 1677729535 192.168.1.5 54321 typ host generation 0';
  const tcpHost =
      'candidate:123 1 tcp 1518280447 192.168.1.5 9 typ host tcptype active';

  group('candidateProtocol', () {
    test('membaca udp', () {
      expect(candidateProtocol(udpHost), 'udp');
    });

    test('membaca tcp', () {
      expect(candidateProtocol(tcpHost), 'tcp');
    });

    test('tidak membaca protocol bila tidak ada', () {
      expect(candidateProtocol('candidate:1 1 1677729535 192.168.1.5 54321'), isNull);
    });
  });

  group('allowCandidateString', () {
    test('auto menerima semua protocol', () {
      expect(allowCandidateString(udpHost, TransportMode.auto), isTrue);
      expect(allowCandidateString(tcpHost, TransportMode.auto), isTrue);
    });

    test('udp_only hanya menerima udp', () {
      expect(allowCandidateString(udpHost, TransportMode.udpOnly), isTrue);
      expect(allowCandidateString(tcpHost, TransportMode.udpOnly), isFalse);
    });

    test('tcp_only hanya menerima tcp', () {
      expect(allowCandidateString(tcpHost, TransportMode.tcpOnly), isTrue);
      expect(allowCandidateString(udpHost, TransportMode.tcpOnly), isFalse);
    });

    test('relay_only tidak memfilter manual (libwebrtc yang menangani)', () {
      expect(allowCandidateString(udpHost, TransportMode.relayOnly), isTrue);
    });
  });
}
