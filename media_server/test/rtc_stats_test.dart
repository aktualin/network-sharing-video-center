import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/webrtc/rtc_stats.dart';

StatsEntry e(String id, String type, Map<String, Object?> v) =>
    StatsEntry(id: id, type: type, values: v);

List<StatsEntry> inboundReport({
  int bytes = 0,
  int packets = 0,
  int lost = 0,
  String protocol = 'udp',
  String localType = 'host',
  String remoteType = 'host',
}) =>
    [
      e('T1', 'transport', {'selectedCandidatePairId': 'P1'}),
      e('P1', 'candidate-pair', {
        'localCandidateId': 'L1',
        'remoteCandidateId': 'R1',
        'state': 'succeeded',
        'nominated': true,
        'currentRoundTripTime': 0.023,
      }),
      e('P2', 'candidate-pair', {
        'localCandidateId': 'L2',
        'remoteCandidateId': 'R1',
        'state': 'failed',
      }),
      e('L1', 'local-candidate', {'protocol': protocol, 'candidateType': localType}),
      e('L2', 'local-candidate', {'protocol': 'tcp', 'candidateType': 'host'}),
      e('R1', 'remote-candidate', {'protocol': protocol, 'candidateType': remoteType}),
      e('V1', 'inbound-rtp', {
        'kind': 'video',
        'bytesReceived': bytes,
        'packetsReceived': packets,
        'packetsLost': lost,
        'framesPerSecond': 29.7,
        'frameWidth': 1280,
        'frameHeight': 720,
        'jitter': 0.006,
      }),
      e('A1', 'inbound-rtp', {'kind': 'audio', 'audioLevel': 0.12}),
    ];

void main() {
  test('transport dibaca dari candidate-pair terpilih, bukan config', () {
    final s = parseStats(inboundReport(), inbound: true, nowMs: 0);
    expect(s.protocol, 'udp');
    expect(s.candidateType, 'host');
    expect(s.label, 'UDP host');
    expect(s.rttMs, 23);
    expect(s.fps, 30);
    expect(s.width, 1280);
    expect(s.jitterMs, 6);
    expect(s.audioLevel, 0.12);
  });

  test('relay di salah satu sisi → candidateType relay', () {
    final s = parseStats(
        inboundReport(protocol: 'tcp', remoteType: 'relay'), inbound: true, nowMs: 0);
    expect(s.label, 'TCP relay');
  });

  test('tanpa transport.selectedCandidatePairId: pakai nominated+succeeded', () {
    final reports = inboundReport()..removeWhere((r) => r.type == 'transport');
    expect(selectedPair(reports)!.id, 'P1');
  });

  test('belum ada pasangan aktif → transport null', () {
    final reports = inboundReport()
      ..removeWhere((r) => r.type == 'transport' || r.type == 'candidate-pair');
    final s = parseStats(reports, inbound: true, nowMs: 0);
    expect(s.protocol, isNull);
    expect(s.label, isNull);
  });

  test('bitrate dan loss dari dua sampel', () {
    final a = parseStats(inboundReport(bytes: 0, packets: 0), inbound: true, nowMs: 0);
    // 2 detik, 500 000 byte → 2000 kbps; 95 diterima + 5 hilang → 5%.
    final b = parseStats(inboundReport(bytes: 500000, packets: 95, lost: 5),
        inbound: true, nowMs: 2000);
    final d = deltaBetween(a, b);
    expect(d.bitrateKbps, 2000);
    expect(d.lossPct, 5.0);

    final payload = statsPayload(b, a, streamId: 'scr-1');
    expect(payload['streamId'], 'scr-1');
    expect(payload['bitrateKbps'], 2000);
    expect(payload['transport'], 'udp');
    expect(payload['candidateType'], 'host');
  });

  test('counter mundur (PC baru) tidak menghasilkan angka negatif', () {
    final a = parseStats(inboundReport(bytes: 9000), inbound: true, nowMs: 0);
    final b = parseStats(inboundReport(bytes: 100), inbound: true, nowMs: 2000);
    expect(deltaBetween(a, b).bitrateKbps, isNull);
    expect(deltaBetween(null, b).bitrateKbps, isNull);
  });

  test('pengirim membaca outbound-rtp dan loss dari remote-inbound-rtp', () {
    final reports = [
      e('P1', 'candidate-pair', {
        'localCandidateId': 'L1',
        'remoteCandidateId': 'R1',
        'selected': true,
        'currentRoundTripTime': 0.010,
      }),
      e('L1', 'local-candidate', {'protocol': 'udp', 'candidateType': 'host'}),
      e('R1', 'remote-candidate', {'protocol': 'udp', 'candidateType': 'host'}),
      e('O1', 'outbound-rtp', {
        'kind': 'video',
        'bytesSent': 1000,
        'packetsSent': 10,
        'frameWidth': 854,
        'frameHeight': 480,
        'framesPerSecond': 20,
      }),
      e('RI1', 'remote-inbound-rtp', {'kind': 'video', 'packetsLost': 2}),
    ];
    final s = parseStats(reports, inbound: false, nowMs: 0);
    expect(s.bytes, 1000);
    expect(s.packetsLost, 2);
    expect(s.height, 480);
    expect(s.rttMs, 10);
  });
}
