import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStreamTrack;
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/relay/relay_fanout.dart';
import 'package:media_server/features/webrtc/media_source.dart';

import 'webrtc_fakes.dart';

/// Fan-out chunked relay — planning chunk & antrean.
///
/// Fan-out relay NSVC dilayani per chunk supaya CPU/uplink hub naik bertahap
/// dan beban SDP/ICE ke HP tidak menumpuk dalam satu hembusan. Modul ini
/// murni (tanpa WebRTC native) sehingga bisa diuji penuh di `flutter test`.
///
/// Yang **tidak** diuji di sini: pembuatan `RTCPeerConnection` nyata dan
/// encode video — butuh native. Lihat catatan "TIDAK TERUJI" di TODO.md.
void main() {
  group('planRelayChunks', () {
    test('membagi anak menjadi chunk berukuran tetap', () {
      expect(planRelayChunks(['a', 'b', 'c', 'd', 'e'], chunkSize: 2), [
        ['a', 'b'],
        ['c', 'd'],
        ['e'],
      ]);
    });

    test('chunk terakhir boleh lebih pendek', () {
      final chunks = planRelayChunks(['a', 'b', 'c'], chunkSize: 2);
      expect(chunks.length, 2);
      expect(chunks.last, ['c']);
    });

    test('chunkSize <= 0 diperlakukan sebagai 1', () {
      expect(planRelayChunks(['a', 'b'], chunkSize: 0), [
        ['a'],
        ['b'],
      ]);
      expect(planRelayChunks(['a', 'b'], chunkSize: -3), [
        ['a'],
        ['b'],
      ]);
    });

    test('daftar kosong menghasilkan nol chunk', () {
      expect(planRelayChunks(const [], chunkSize: 4), isEmpty);
    });

    test('jumlah anak selalu utuh (tidak ada yang hilang)', () {
      const ids = ['a', 'b', 'c', 'd', 'e', 'f', 'g'];
      final chunks = planRelayChunks(ids, chunkSize: 3);
      expect(chunks.expand((c) => c).toList(), ids);
    });
  });

  group('RelayFanoutPolicy', () {
    test('effectiveChunkSize minimal 1', () {
      const p = RelayFanoutPolicy(chunkSize: 0);
      expect(p.effectiveChunkSize, 1);
      expect(const RelayFanoutPolicy().effectiveChunkSize, 4);
    });

    test('copyWith mempertahankan nilai lain', () {
      const p = RelayFanoutPolicy(
        chunkSize: 2,
        chunkInterval: Duration(milliseconds: 100),
        childMaxBitrateKbps: 1500,
        childScaleDown: 2.0,
      );
      final q = p.copyWith(chunkSize: 8);
      expect(q.chunkSize, 8);
      expect(q.chunkInterval, p.chunkInterval);
      expect(q.childMaxBitrateKbps, p.childMaxBitrateKbps);
      expect(q.childScaleDown, p.childScaleDown);
    });
  });

  group('RelayFanout', () {
    test('takeNextChunk membatasi ukuran chunk', () {
      final f = RelayFanout(policy: const RelayFanoutPolicy(chunkSize: 2));
      f.setDesired(['a', 'b', 'c']);
      expect(f.takeNextChunk(), ['a', 'b']);
      expect(f.takeNextChunk(), ['c']);
      expect(f.takeNextChunk(), isNull);
    });

    test('setDesired tidak mengulang anak yang sudah dilayani', () {
      final f = RelayFanout(policy: const RelayFanoutPolicy(chunkSize: 1));
      f.setDesired(['a', 'b']);
      f.takeNextChunk();
      f.markAdmitted('a');
      // Panggil ulang dengan daftar sama → anak admitted tidak diantrekan lagi.
      f.setDesired(['a', 'b']);
      expect(f.takeNextChunk(), ['b']);
    });

    test('markFailed mencegah anak dicoba lagi', () {
      final f = RelayFanout(policy: const RelayFanoutPolicy(chunkSize: 1));
      f.setDesired(['a', 'b']);
      f.takeNextChunk();
      f.markFailed('a');
      f.setDesired(['a', 'b']);
      expect(f.takeNextChunk(), ['b']);
      expect(f.failed, contains('a'));
      expect(f.admitted, isEmpty);
    });

    test('release membuat anak boleh dicoba lagi', () {
      final f = RelayFanout(policy: const RelayFanoutPolicy(chunkSize: 1));
      f.setDesired(['a']);
      f.takeNextChunk();
      f.markAdmitted('a');
      expect(f.admitted, contains('a'));

      f.release('a');
      expect(f.admitted, isEmpty);
      expect(f.failed, isEmpty);

      f.setDesired(['a']);
      expect(f.takeNextChunk(), ['a']);
    });

    test('release anak yang gagal juga menghapus status gagal', () {
      final f = RelayFanout(policy: const RelayFanoutPolicy(chunkSize: 1));
      f.setDesired(['a']);
      f.takeNextChunk();
      f.markFailed('a');
      f.release('a');
      expect(f.failed, isEmpty);
    });

    test('setDesired membuang anak yang tidak lagi diinginkan', () {
      final f = RelayFanout(policy: const RelayFanoutPolicy(chunkSize: 1));
      f.setDesired(['a', 'b', 'c']);
      f.takeNextChunk(); // ambil 'a'
      f.setDesired(['a']); // b dan c dibuang
      expect(f.takeNextChunk(), isNull);
    });

    test('inFlight tidak bisa diambil dua kali', () {
      final f = RelayFanout(policy: const RelayFanoutPolicy(chunkSize: 2));
      f.setDesired(['a', 'b']);
      final chunk = f.takeNextChunk();
      expect(chunk, ['a', 'b']);
      expect(f.inFlight, containsAll(['a', 'b']));
      // Antrean kosong sekarang, tapi anak in-flight tidak diantrekan ulang.
      f.setDesired(['a', 'b']);
      expect(f.takeNextChunk(), isNull);
    });

    test('reset mengosongkan semua status', () {
      final f = RelayFanout(policy: const RelayFanoutPolicy(chunkSize: 1));
      f.setDesired(['a', 'b']);
      f.takeNextChunk();
      f.markAdmitted('a');
      f.reset();
      final s = f.state;
      expect(s.desired, 0);
      expect(s.admitted, 0);
      expect(s.failed, 0);
      expect(s.pending, 0);
      expect(s.chunksServed, 0);
    });

    test('state menghitung pending termasuk anak in-flight', () {
      final f = RelayFanout(policy: const RelayFanoutPolicy(chunkSize: 2));
      f.setDesired(['a', 'b', 'c']);
      f.takeNextChunk(); // 'a','b' in-flight, 'c' pending
      final s = f.state;
      expect(s.desired, 3);
      expect(s.pending, 3);
      expect(s.chunksServed, 1);
      expect(s.chunksTotal, 2);
      expect(s.isComplete, isFalse);
    });

    test('state lengkap setelah semua anak dilayani', () {
      final f = RelayFanout(policy: const RelayFanoutPolicy(chunkSize: 2));
      f.setDesired(['a', 'b']);
      f.takeNextChunk();
      f.markAdmitted('a');
      f.markAdmitted('b');
      final s = f.state;
      expect(s.admitted, 2);
      expect(s.pending, 0);
      expect(s.isComplete, isTrue);
    });

    test('isComplete benar saat antrean kosong', () {
      final f = RelayFanout();
      expect(f.isComplete, isTrue);
    });
  });

  group('MediaSource.hasAudio', () {
    MediaSource build(List<MediaStreamTrack> tracks) => MediaSource(
      sourceId: 'dev:stream',
      deviceId: 'dev',
      streamId: 'stream',
      kind: StreamKind.screen,
      stream: FakeMediaStream('stream-1', tracks),
    );

    test('false bila stream tidak punya track audio', () {
      final source = build([FakeMediaStreamTrack('v1', 'video')]);
      expect(source.hasAudio, isFalse);
    });

    test('true bila stream punya track audio', () {
      final source = build([
        FakeMediaStreamTrack('v1', 'video'),
        FakeMediaStreamTrack('a1', 'audio'),
      ]);
      expect(source.hasAudio, isTrue);
    });

    test('false bila stream kosong (getDisplayMedia Android)', () {
      expect(build([]).hasAudio, isFalse);
    });
  });
}
