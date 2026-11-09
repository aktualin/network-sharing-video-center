import '../../core/protocol/protocol.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Protokol ICE dari string candidate.
///
/// Format: `candidate:<foundation> <component> <protocol> <priority> <ip> <port> typ <type>`
String? candidateProtocol(String candidate) {
  for (final token in candidate.split(RegExp(r'\s+'))) {
    if (token == 'udp' || token == 'tcp') return token;
  }
  return null;
}

/// Saring candidate sesuai mode transport (docs/07-transport-modes.md).
///
/// Dipakai di dua titik: (1) `pc.onIceCandidate` sebelum mengirim `ice`;
/// (2) saat menerima `ice` sebelum `pc.addCandidate`.
bool allowCandidate(RTCIceCandidate candidate, TransportMode mode) {
  final text = candidate.candidate;
  if (text == null || text.isEmpty) return true;
  return allowCandidateString(text, mode);
}

/// Versi string dari [allowCandidate] (dipakai server & remote).
bool allowCandidateString(String candidate, TransportMode mode) {
  final proto = candidateProtocol(candidate);
  switch (mode) {
    case TransportMode.udpOnly:
      return proto == 'udp';
    case TransportMode.tcpOnly:
      return proto == 'tcp';
    case TransportMode.auto:
    case TransportMode.relayOnly:
      return true;
  }
}
