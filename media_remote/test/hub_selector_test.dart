import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/webrtc/hub_selector.dart';
import 'package:nsvc_shared/nsvc_shared.dart'
    show kHubHeartbeatTimeout, kHubMissedHeartbeats, hubConflict;

/// Bukti pemilihan hub & penerusan sinyal relay bisa diuji tanpa WebRTC.
void main() {
  ProviderContainer container() => ProviderContainer(
    overrides: [
      sessionStoreProvider.overrideWithValue(
        SessionStore(MemorySessionBackend()),
      ),
      deviceIdProvider.overrideWith((ref) async => 'test-device'),
    ],
  );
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

  group('HubSelector.onTopology', () {
    test('topology_update beralamat bukan pilihan hub HP ini', () {
      final c = container();
      addTearDown(c.dispose);
      final selector = c.read(hubSelectorProvider.notifier);

      // Penugasan hub → PC lain: HP hanya meneruskan, tidak mengubah hub.
      selector.onTopology(
        'hub:1',
        SignalMessage.topologyUpdate(
          hubId: 'hub:1',
          role: RelayRole.leaf,
          parentId: 'hub:1',
          tier: 1,
          fanOutMax: 20,
          from: 'hub:1',
          to: 'leaf-1:1',
        ),
      );
      expect(c.read(hubSelectorProvider).relayActive, isFalse);
    });

    test('broadcast role hub menjadikan server itu hub', () {
      final c = container();
      addTearDown(c.dispose);
      final selector = c.read(hubSelectorProvider.notifier);

      selector.onTopology(
        'hub:1',
        SignalMessage.topologyUpdate(
          hubId: 'hub:1',
          role: RelayRole.hub,
          childIds: const ['leaf-1:1'],
          tier: 0,
          fanOutMax: 20,
        ),
      );
      final state = c.read(hubSelectorProvider);
      expect(state.hubServerId, 'hub:1');
      expect(state.childIds, ['leaf-1:1']);
    });

    test('backupId hub disimpan untuk failover', () {
      final c = container();
      addTearDown(c.dispose);
      final selector = c.read(hubSelectorProvider.notifier);

      selector.onTopology(
        'hub:1',
        SignalMessage.topologyUpdate(
          hubId: 'hub:1',
          role: RelayRole.hub,
          tier: 0,
          fanOutMax: 20,
          backupId: '192.168.1.20:45678',
        ),
      );
      expect(c.read(hubSelectorProvider).backupHubId, '192.168.1.20:45678');
    });
  });

  group('failover hub (Stage 4)', () {
    SignalMessage hubRole(String hubId, {String? backupId}) =>
        SignalMessage.topologyUpdate(
          hubId: hubId,
          role: RelayRole.hub,
          tier: 0,
          fanOutMax: 20,
          backupId: backupId,
        );

    SignalMessage heartbeat(String hubId, int seq) =>
        SignalMessage.hubHeartbeat(hubId: hubId, seq: seq, loadPct: 0);

    test('heartbeat hub aktif dicatat', () {
      final c = container();
      addTearDown(c.dispose);
      final selector = c.read(hubSelectorProvider.notifier);

      selector.onTopology('hub:1', hubRole('hub:1'));
      expect(selector.hubHeartbeatSeen, isFalse);

      selector.onHubHeartbeat('hub:1', heartbeat('hub:1', 1));
      expect(selector.hubHeartbeatSeen, isTrue);
      expect(selector.lastHubHeartbeat, isNotNull);
    });

    test('heartbeat dari PC yang bukan hub aktif diabaikan', () {
      final c = container();
      addTearDown(c.dispose);
      final selector = c.read(hubSelectorProvider.notifier);

      selector.onTopology('hub:1', hubRole('hub:1'));
      selector.onHubHeartbeat('hub:2', heartbeat('hub:2', 1));
      expect(selector.hubHeartbeatSeen, isFalse);
    });

    test('tanpa heartbeat (hub Stage 3), watchdog tidak failover', () {
      final c = container();
      addTearDown(c.dispose);
      final selector = c.read(hubSelectorProvider.notifier);

      selector.onTopology('hub:1', hubRole('hub:1'));
      selector.checkHeartbeatTimeout(
        now: DateTime.now().add(const Duration(hours: 1)),
      );
      expect(c.read(hubSelectorProvider).hubServerId, 'hub:1');
    });

    test('heartbeat belum kedaluwarsa → tetap di hub', () {
      final c = container();
      addTearDown(c.dispose);
      final selector = c.read(hubSelectorProvider.notifier);

      selector.onTopology('hub:1', hubRole('hub:1'));
      selector.onHubHeartbeat('hub:1', heartbeat('hub:1', 1));
      selector.checkHeartbeatTimeout(
        now: DateTime.now().add(
          kHubHeartbeatTimeout - const Duration(milliseconds: 1),
        ),
      );
      expect(c.read(hubSelectorProvider).hubServerId, 'hub:1');
    });

    test('3 heartbeat hilang tanpa backup → kembali ke mesh', () {
      final c = container();
      addTearDown(c.dispose);
      final selector = c.read(hubSelectorProvider.notifier);

      selector.onTopology('hub:1', hubRole('hub:1'));
      selector.onHubHeartbeat('hub:1', heartbeat('hub:1', 1));
      selector.checkHeartbeatTimeout(
        now: DateTime.now().add(kHubHeartbeatTimeout),
      );
      expect(c.read(hubSelectorProvider).relayActive, isFalse);
      expect(selector.hubHeartbeatSeen, isFalse);
    });

    test('backup tidak terhubung → mesh, bukan menunggu alamat mati', () {
      final c = container();
      addTearDown(c.dispose);
      final selector = c.read(hubSelectorProvider.notifier);

      selector.onTopology(
        'hub:1',
        hubRole('hub:1', backupId: '192.168.1.20:45678'),
      );
      selector.onHubHeartbeat('hub:1', heartbeat('hub:1', 1));
      selector.checkHeartbeatTimeout(
        now: DateTime.now().add(kHubHeartbeatTimeout),
      );
      expect(c.read(hubSelectorProvider).relayActive, isFalse);
    });

    test('hub baru menggantikan hub lama yang sudah putus', () {
      final c = container();
      addTearDown(c.dispose);
      final selector = c.read(hubSelectorProvider.notifier);

      selector.onTopology('hub:1', hubRole('hub:1'));
      selector.onTopology('hub:2', hubRole('hub:2'));
      expect(c.read(hubSelectorProvider).hubServerId, 'hub:2');
    });
  });

  group('hubConflict — dua hub aktif', () {
    test('id terkecil menang tanpa melihat urutan', () {
      final p = hubConflict(current: 'b:1', candidate: 'a:1');
      expect(p?.winner, 'a:1');
      expect(p?.loser, 'b:1');
    });

    test('tiga heartbeat = 1,5 s', () {
      expect(kHubHeartbeatTimeout.inMilliseconds, 500 * kHubMissedHeartbeats);
    });
  });
}
