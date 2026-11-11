import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/upload/upload_service.dart'
    show remoteFilesProvider;
import 'package:media_remote/features/webrtc/hub_selector.dart';
import 'package:nsvc_shared/nsvc_shared.dart'
    show kHubHeartbeatTimeout, kHubMissedHeartbeats, hubConflict;

import 'fake_server.dart';

/// Bukti pemilihan hub & penerusan sinyal relay bisa diuji tanpa WebRTC.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  group('chain upload (Stage 5)', () {
    test('topology_update.chainUpload disimpan lalu dicabut', () {
      final c = container();
      addTearDown(c.dispose);
      final selector = c.read(hubSelectorProvider.notifier);

      selector.onTopology(
        'hub:1',
        SignalMessage.topologyUpdate(
          hubId: 'hub:1',
          role: RelayRole.hub,
          childIds: const ['leaf:1'],
          tier: 0,
          fanOutMax: 20,
          chainUpload: true,
        ),
      );
      expect(c.read(hubSelectorProvider).chainUpload, isTrue);

      // Hub mengumumkan ulang tanpa chainUpload (tree berubah / build lama):
      // HP harus kembali ke mesh, bukan menyimpan nilai lama.
      selector.onTopology(
        'hub:1',
        SignalMessage.topologyUpdate(
          hubId: 'hub:1',
          role: RelayRole.hub,
          childIds: const ['leaf:1'],
          tier: 0,
          fanOutMax: 20,
        ),
      );
      expect(c.read(hubSelectorProvider).chainUpload, isFalse);
    });

    test('server_info.chainUpload menandai dukungan tarik berantai', () async {
      final fake = await FakeServer.start();
      fake.onMessage(
        (msg, s) => _ackOnHello(msg, s, name: 'modern', chainUpload: true),
      );

      final c = container();
      addTearDown(() async {
        c.dispose();
        await fake.close();
      });

      final mgr = c.read(connectionManagerProvider.notifier);
      final serverId = '127.0.0.1:${fake.socketPort}';
      await mgr.connect(host: '127.0.0.1', port: fake.socketPort, pin: '1234');
      await waitFor(() => mgr.connection(serverId)?.isConnected ?? false);
      await waitFor(() => mgr.supportsFileChain(serverId));

      expect(mgr.chainSupportByServer[serverId], isTrue);
    });

    test('server tanpa chainUpload dianggap belum mendukung', () async {
      final fake = await FakeServer.start();
      fake.onMessage((msg, s) {
        if (msg.type != MessageType.hello) return;
        s.send(
          SignalMessage.helloAck(
            sessionToken: 'token-test-123',
            role: Role.source,
            serverName: 'lama',
            config: const {},
          ),
        );
        // Server versi Stage 4: tidak mengirim `chainUpload`.
        s.send(SignalMessage.serverInfo(os: 'macos', name: 'lama-2'));
      });

      final c = container();
      addTearDown(() async {
        c.dispose();
        await fake.close();
      });

      final mgr = c.read(connectionManagerProvider.notifier);
      final serverId = '127.0.0.1:${fake.socketPort}';
      await mgr.connect(host: '127.0.0.1', port: fake.socketPort, pin: '1234');
      await waitFor(() => mgr.connection(serverId)?.serverName == 'lama-2');

      expect(mgr.supportsFileChain(serverId), isFalse);
      expect(mgr.chainSupportByServer[serverId], isFalse);
    });

    test(
      'perintah tarik beralamat diteruskan tanpa menulis ulang from',
      () async {
        final hubFake = await FakeServer.start();
        final leafFake = await FakeServer.start();
        hubFake.onMessage(
          (msg, s) => _ackOnHello(msg, s, name: 'hub', chainUpload: true),
        );
        leafFake.onMessage((msg, s) => _ackOnHello(msg, s, name: 'leaf'));

        final c = container();
        addTearDown(() async {
          c.dispose();
          await hubFake.close();
          await leafFake.close();
        });

        final mgr = c.read(connectionManagerProvider.notifier);
        await mgr.connect(
          host: '127.0.0.1',
          port: hubFake.socketPort,
          pin: '1234',
        );
        await mgr.connect(
          host: '127.0.0.1',
          port: leafFake.socketPort,
          pin: '1234',
        );
        await waitFor(
          () => mgr.activeConnections.where((x) => x.isConnected).length == 2,
        );

        // Penerus dipasang saat provider pertama kali dibaca.
        c.read(hubSelectorProvider);
        final leafId = '127.0.0.1:${leafFake.socketPort}';

        hubFake.send(
          SignalMessage.fileUploaded(
            fileId: 'f1',
            name: 'a.mp4',
            size: 10,
            type: ContentType.file,
            checksum: 'a' * 64,
            sourceHubId: '10.0.0.1:45678',
            from: '10.0.0.1:45678',
            to: leafId,
            pullToken: 'tok-pull',
          ),
        );

        await waitFor(
          () => leafFake.receivedOfType(MessageType.fileUploaded).isNotEmpty,
        );
        final fwd = leafFake.receivedOfType(MessageType.fileUploaded).single;
        expect(
          fwd.str('from'),
          '10.0.0.1:45678',
          reason: 'from dipakai PC tujuan mencocokkan parentId',
        );
        expect(fwd.str('to'), leafId);
        expect(fwd.str('pullToken'), 'tok-pull');
        expect(fwd.str('checksum'), 'a' * 64);
        expect(fwd.str('fileId'), 'f1');
      },
    );

    test('broadcast file_uploaded tidak diteruskan ke PC lain', () async {
      final hubFake = await FakeServer.start();
      final leafFake = await FakeServer.start();
      hubFake.onMessage((msg, s) => _ackOnHello(msg, s, name: 'hub'));
      leafFake.onMessage((msg, s) => _ackOnHello(msg, s, name: 'leaf'));

      final c = container();
      addTearDown(() async {
        c.dispose();
        await hubFake.close();
        await leafFake.close();
      });

      final mgr = c.read(connectionManagerProvider.notifier);
      await mgr.connect(
        host: '127.0.0.1',
        port: hubFake.socketPort,
        pin: '1234',
      );
      await mgr.connect(
        host: '127.0.0.1',
        port: leafFake.socketPort,
        pin: '1234',
      );
      await waitFor(
        () => mgr.activeConnections.where((x) => x.isConnected).length == 2,
      );

      c.read(hubSelectorProvider);
      hubFake.send(
        SignalMessage.fileUploaded(
          fileId: 'f2',
          name: 'b.mp4',
          size: 4,
          type: ContentType.file,
          checksum: 'b' * 64,
        ),
      );

      // HP mencatat pengumuman itu...
      final hubId = '127.0.0.1:${hubFake.socketPort}';
      await waitFor(
        () => c.read(remoteFilesProvider).any((f) => f.fileId == 'f2'),
      );
      expect(
        c
            .read(remoteFilesProvider)
            .firstWhere((f) => f.fileId == 'f2')
            .serverId,
        hubId,
      );

      // ...tapi PC lain tidak dikirimi apa pun (bukan perintah tarik).
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(
        leafFake.receivedOfType(MessageType.fileUploaded),
        isEmpty,
        reason: 'broadcast tanpa `to` bukan perintah tarik',
      );
    });
  });
}

/// Balas `hello` dengan `hello_ack` (+ `server_info` bila diminta).
void _ackOnHello(
  SignalMessage msg,
  FakeServer server, {
  String name = 'pc',
  bool? chainUpload,
}) {
  if (msg.type != MessageType.hello) return;
  server.send(
    SignalMessage.helloAck(
      sessionToken: 'token-test-123',
      role: Role.source,
      serverName: name,
      config: const {},
    ),
  );
  if (chainUpload != null) {
    server.send(
      SignalMessage.serverInfo(
        os: 'macos',
        name: name,
        chainUpload: chainUpload,
      ),
    );
  }
}
