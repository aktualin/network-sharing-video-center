import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/relay/relay_identity.dart';
import 'package:media_server/features/relay/relay_leaf.dart';
import 'package:media_server/features/relay/relay_manager.dart';

/// Bagian relay yang murni: penyaringan kandidat & identitas sumber.
///
/// Pembuatan `RTCPeerConnection` tidak bisa diuji di `flutter test` (butuh
/// native WebRTC), jadi yang diuji di sini adalah keputusan sebelum/sesudah
/// link dibuat — lihat catatan "TIDAK TERUJI" di TODO.md.
void main() {
  group('RelayManager.normalizeCandidates', () {
    test('membuang alamat sendiri, duplikat, dan mengurutkan', () {
      expect(
        RelayManager.normalizeCandidates([
          '192.168.1.20:45678',
          '192.168.1.10:45678',
          '192.168.1.20:45678',
        ], self: '192.168.1.10:45678'),
        ['192.168.1.20:45678'],
      );
    });

    test('membuang string kosong', () {
      expect(RelayManager.normalizeCandidates(['', 'b', 'a']), ['a', 'b']);
    });

    test('self null: alamat tetap dipakai', () {
      expect(RelayManager.normalizeCandidates(['a'], self: null), ['a']);
    });
  });

  group('RelayManager.plannedLinks', () {
    final candidates = [for (var i = 1; i <= 10; i++) '192.168.1.$i:45678'];

    test('dibatasi maxLeaves', () {
      final plan = RelayManager.plannedLinks(
        candidates: candidates,
        failed: const {},
        maxLeaves: 3,
      );
      expect(plan, candidates.take(3));
    });

    test('anak yang gagal dilewati, sisa kuota tetap dipakai', () {
      final plan = RelayManager.plannedLinks(
        candidates: candidates,
        failed: {candidates[0], candidates[1]},
        maxLeaves: 3,
      );
      expect(plan, [candidates[2], candidates[3], candidates[4]]);
    });

    test('maxLeaves 0 tidak membuat link', () {
      expect(
        RelayManager.plannedLinks(
          candidates: candidates,
          failed: const {},
          maxLeaves: 0,
        ),
        isEmpty,
      );
    });
  });

  group('nodeIdsFor — pencocokan field to', () {
    test('IP, hostname pendek, dan hostname .local diterima', () {
      final ids = nodeIdsFor(
        ip: '192.168.1.10',
        hostname: 'studio-pc',
        port: 45678,
      );
      expect(
        ids,
        containsAll([
          '192.168.1.10:45678',
          'studio-pc:45678',
          'studio-pc.local:45678',
        ]),
      );
      expect(ids, hasLength(3));
    });

    test('port berbeda bukan PC ini', () {
      final ids = nodeIdsFor(
        ip: '192.168.1.10',
        hostname: 'studio-pc',
        port: 45678,
      );
      expect(ids.contains('studio-pc:45679'), isFalse);
      expect(ids.contains('192.168.1.10:45679'), isFalse);
    });
  });

  group('RelayLeaf identitas sumber', () {
    const hub = '192.168.1.10:45678';

    test('deviceId sintetis tetap satu potong saat dipecah SourceId', () {
      final deviceId = RelayLeaf.deviceIdFor(hub);
      expect(deviceId, 'relay-192.168.1.10_45678');

      final sourceId = RelayLeaf.sourceIdFor(hub, 'relay:abc:1');
      expect(SourceId.deviceOf(sourceId), deviceId);
      expect(SourceId.streamOf(sourceId), 'relay:abc:1');
      expect(SourceId.isLive(sourceId), isTrue);
    });

    test('hub berbeda menghasilkan deviceId berbeda', () {
      expect(
        RelayLeaf.deviceIdFor('192.168.1.10:45678'),
        isNot(RelayLeaf.deviceIdFor('192.168.1.11:45678')),
      );
    });
  });
}
