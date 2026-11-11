import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/features/webrtc/hub_selector.dart';

/// Bukti pemilihan hub & penerusan sinyal relay bisa diuji tanpa WebRTC.
void main() {
  group('sessionTargets — jumlah PeerSession di HP', () {
    test('mesh: semua PC terhubung jadi target', () {
      expect(sessionTargets(connected: ['a', 'b', 'c']), ['a', 'b', 'c']);
    });

    test('relay aktif: hanya hub yang jadi target', () {
      expect(sessionTargets(connected: ['a', 'b', 'c'], hubServerId: 'b'), [
        'b',
      ]);
    });

    test('hub sudah putus: tidak ada target (bukan jatuh ke mesh)', () {
      expect(sessionTargets(connected: ['a', 'c'], hubServerId: 'b'), isEmpty);
    });

    test('tanpa PC terhubung: kosong', () {
      expect(sessionTargets(connected: const []), isEmpty);
    });
  });

  group('relayTarget — penerusan pesan relay lewat HP', () {
    const connected = ['hub', 'leaf-1', 'leaf-2'];

    test('to valid dan terhubung → diteruskan', () {
      expect(
        relayTarget(fromServerId: 'hub', to: 'leaf-1', connected: connected),
        'leaf-1',
      );
    });

    test('tanpa to → dibuang (hub tidak menebak tujuan)', () {
      expect(
        relayTarget(fromServerId: 'hub', to: null, connected: connected),
        isNull,
      );
      expect(
        relayTarget(fromServerId: 'hub', to: '', connected: connected),
        isNull,
      );
    });

    test('echo ke pengirim sendiri → dibuang', () {
      expect(
        relayTarget(fromServerId: 'hub', to: 'hub', connected: connected),
        isNull,
      );
    });

    test('tujuan tidak terhubung ke HP ini → dibuang', () {
      expect(
        relayTarget(fromServerId: 'hub', to: 'leaf-9', connected: connected),
        isNull,
      );
    });

    test('leaf menjawab hub → diteruskan', () {
      expect(
        relayTarget(fromServerId: 'leaf-2', to: 'hub', connected: connected),
        'hub',
      );
    });
  });

  group('HubSelection', () {
    test('tanpa hub berarti relay nonaktif', () {
      const s = HubSelection.inactive;
      expect(s.relayActive, isFalse);
      expect(s.childIds, isEmpty);
    });

    test('hub terpilih menyimpan daftar anak', () {
      const s = HubSelection(
        hubServerId: '192.168.1.10:45678',
        childIds: ['192.168.1.20:45678'],
      );
      expect(s.relayActive, isTrue);
      expect(s.childIds, hasLength(1));
    });
  });
}
