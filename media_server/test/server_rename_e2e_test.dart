import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/signaling/connection_state.dart';
import 'package:media_server/core/config/config_store.dart';
import 'package:media_server/core/network/server_service.dart';
import 'package:media_server/core/network/signaling_hub.dart';
import 'package:media_server/features/discovery/mdns_broadcaster.dart';
import 'package:media_server/features/pairing/pin_controller.dart';
import 'package:media_server/features/server_runtime.dart';

import 'helpers.dart';

/// Uji end-to-end nama alias server: **server asli** (lewat `ServerRuntime`,
/// jalur yang sama dengan aplikasi) + **dua HP asli** (`ConnectionManager`
/// media_remote) di atas WebSocket sungguhan.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer server;
  late Directory dir;
  late ProviderContainer hpA;
  late ProviderContainer hpB;

  ProviderContainer phone(String deviceId) => ProviderContainer(
    overrides: [
      sessionStoreProvider.overrideWithValue(
        SessionStore(MemorySessionBackend()),
      ),
      deviceIdProvider.overrideWith((ref) async => deviceId),
    ],
  );

  Future<void> waitFor(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) fail('timeout menunggu kondisi');
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }

  int port() => server.read(serverServiceProvider).boundPort!;
  String serverId() => '127.0.0.1:${port()}';
  SignalingStatus? statusOn(ProviderContainer hp) =>
      hp.read(connectionManagerProvider).connections[serverId()];

  /// Fase apa pun selain `connected` yang pernah terlihat setelah pairing.
  final drops = <String>[];

  Future<void> pair(ProviderContainer hp, String label) async {
    final mgr = hp.read(connectionManagerProvider.notifier);
    final phase = await mgr.connectAndAwait(
      host: '127.0.0.1',
      port: port(),
      pin: '1234',
    );
    expect(phase, ConnectionPhase.connected, reason: label);
    hp.listen(connectionManagerProvider, (_, next) {
      final p = next.connections[serverId()]?.phase;
      if (p != ConnectionPhase.connected) drops.add('$label: $p');
    });
  }

  setUp(() async {
    drops.clear();
    final (c, d) = await testContainer();
    server = c;
    dir = d;
    // Port 0: OS memilih port bebas supaya tidak bentrok antar test.
    await server
        .read(configProvider.notifier)
        .mutate((x) => x.copyWith(serverName: 'PC-01', port: 0));
    await server.read(serverRuntimeProvider).start();
    server.read(pinProvider.notifier).set('1234');

    hpA = phone('hp-rename-000a');
    hpB = phone('hp-rename-000b');
    await pair(hpA, 'HP A');
    await pair(hpB, 'HP B');
  });

  tearDown(() async {
    for (final hp in [hpA, hpB]) {
      await hp.read(connectionManagerProvider.notifier).disconnectAll();
      hp.dispose();
    }
    await server.read(serverRuntimeProvider).stop();
    await disposeTestContainer(server);
    await dir.delete(recursive: true);
  });

  test('nama PC tampil di semua HP, lengkap dengan IP:port', () async {
    for (final hp in [hpA, hpB]) {
      final s = statusOn(hp)!;
      expect(s.serverName, 'PC-01');
      expect('${s.host}:${s.port}', serverId());
    }
  });

  test(
    'HP A ganti nama → PC & HP B ikut berubah, tanpa ada yang terputus',
    () async {
      final portBefore = port();
      final result = await hpA
          .read(connectionManagerProvider.notifier)
          .renameServer(serverId(), 'Lab Utama');

      expect(result, RenameServerResult.renamed);
      expect(server.read(configValueProvider).serverName, 'Lab Utama');
      expect(server.read(signalingHubProvider).serverName, 'Lab Utama');
      await waitFor(() => statusOn(hpB)?.serverName == 'Lab Utama');
      expect(statusOn(hpA)?.serverName, 'Lab Utama');

      // Beri waktu: bila rename me-restart server, HP akan ditendang.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(port(), portBefore);
      expect(server.read(signalingHubProvider).connectedCount, 2);
      expect(drops, isEmpty, reason: 'rename tidak boleh memutus HP');
    },
  );

  test('PC ganti nama (Settings) → semua HP ikut berubah', () async {
    await server.read(signalingHubProvider).renameServer('Studio Depan');

    await waitFor(
      () =>
          statusOn(hpA)?.serverName == 'Studio Depan' &&
          statusOn(hpB)?.serverName == 'Studio Depan',
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(server.read(signalingHubProvider).connectedCount, 2);
    expect(drops, isEmpty);
  });

  test('ganti nama bolak-balik tetap konsisten di PC dan kedua HP', () async {
    final mgrA = hpA.read(connectionManagerProvider.notifier);
    final mgrB = hpB.read(connectionManagerProvider.notifier);
    expect(
      await mgrA.renameServer(serverId(), 'PC-1'),
      RenameServerResult.renamed,
    );
    expect(
      await mgrB.renameServer(serverId(), 'PC-2'),
      RenameServerResult.renamed,
    );
    await server.read(signalingHubProvider).renameServer('PC-3');
    expect(
      await mgrA.renameServer(serverId(), 'PC-4'),
      RenameServerResult.renamed,
    );

    await waitFor(
      () =>
          statusOn(hpA)?.serverName == 'PC-4' &&
          statusOn(hpB)?.serverName == 'PC-4',
    );
    expect(server.read(configValueProvider).serverName, 'PC-4');
    expect(drops, isEmpty);
  });

  test(
    'HP yang tersambung setelah rename langsung melihat nama baru',
    () async {
      await server.read(signalingHubProvider).renameServer('Ruang Rapat');
      final hpC = phone('hp-rename-000c');
      addTearDown(() async {
        await hpC.read(connectionManagerProvider.notifier).disconnectAll();
        hpC.dispose();
      });
      await pair(hpC, 'HP C');
      expect(statusOn(hpC)?.serverName, 'Ruang Rapat');
    },
  );

  test('mDNS diumumkan ulang dengan nama baru', () async {
    await server.read(signalingHubProvider).renameServer('PC-Lab-07');
    // Di mesin uji plugin nsd tidak tersedia, jadi status bisa `error`;
    // yang diuji: ServerRuntime memanggil ulang mDNS, bukan restart server.
    await waitFor(() => server.read(mdnsProvider).state != MdnsState.stopped);
    expect(server.read(signalingHubProvider).connectedCount, 2);
  });
}
