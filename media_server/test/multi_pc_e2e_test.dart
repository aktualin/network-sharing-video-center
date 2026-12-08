import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/signaling/connection_state.dart';
import 'package:media_server/core/network/server_service.dart';
import 'package:media_server/features/devices/device_registry.dart';
import 'package:media_server/features/pairing/pin_controller.dart';
import 'package:media_server/features/webrtc/resolution_requests.dart';

import 'helpers.dart';

/// Uji integrasi lintas-paket: **remote asli**规范性 satu HP → **dua server asli**.
///
/// Semua lewat WebSocket sungguhan di localhost — bukan mock. Menguji inti
/// fitur v2: satu remote dapat menyambung ke beberapa PC sekaligus, dan tiap
/// PC melihat perangkat yang sama.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Multi-PC: satu remote → dua server', () {
    late ProviderContainer serverA;
    late ProviderContainer serverB;
    late ProviderContainer remote;
    late Directory dirA;
    late Directory dirB;

    setUp(() async {
      final (a, da) = await testContainer();
      final (b, db) = await testContainer();
      serverA = a;
      dirA = da;
      serverB = b;
      dirB = db;

      await serverA.read(serverServiceProvider).start(0);
      await serverB.read(serverServiceProvider).start(0);
      serverA.read(pinProvider.notifier).set('1234');
      serverB.read(pinProvider.notifier).set('1234');
      // Daftarkan handler resolution_request (normalnya lewat ServerRuntime).
      serverA.read(resolutionRequestsProvider);
      serverB.read(resolutionRequestsProvider);

      remote = ProviderContainer(
        overrides: [
          sessionStoreProvider
              .overrideWithValue(SessionStore(MemorySessionBackend())),
          deviceIdProvider.overrideWith((ref) async => 'hp-e2e-0001'),
        ],
      );
    });

    tearDown(() async {
      await remote.read(connectionManagerProvider.notifier).disconnectAll();
      remote.dispose();
      await serverA.read(serverServiceProvider).stop();
      await serverB.read(serverServiceProvider).stop();
      await disposeTestContainer(serverA);
      await disposeTestContainer(serverB);
      await dirA.delete(recursive: true);
      await dirB.delete(recursive: true);
    });

    int portOf(ProviderContainer c) => c.read(serverServiceProvider).boundPort!;

    Future<void> waitFor(
      bool Function() condition, {
      Duration timeout = const Duration(seconds: 10),
    }) async {
      final deadline = DateTime.now().add(timeout);
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('timeout menunggu kondisi');
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }

    test('remote tersambung ke kedua server secara bersamaan', () async {
      final mgr = remote.read(connectionManagerProvider.notifier);

      expect(
        await mgr.connect(host: '127.0.0.1', port: portOf(serverA), pin: '1234'),
        isTrue,
      );
      expect(
        await mgr.connect(host: '127.0.0.1', port: portOf(serverB), pin: '1234'),
        isTrue,
      );

      await waitFor(() => remote.read(connectionManagerProvider).connectedCount == 2);

      final state = remote.read(connectionManagerProvider);
      expect(state.connectedCount, 2);
      expect(state.hasConnected, true);
      expect(state.connections.keys.length, 2);
      // Tiap koneksi punya serverId sendiri (host:port).
      expect(state.connections.keys.toSet().length, 2);
    });

    test('kedua server melihat perangkat yang sama', () async {
      final mgr = remote.read(connectionManagerProvider.notifier);
      await mgr.connect(host: '127.0.0.1', port: portOf(serverA), pin: '1234');
      await mgr.connect(host: '127.0.0.1', port: portOf(serverB), pin: '1234');

      await waitFor(() =>
          serverA.read(deviceRegistryProvider).values.any((d) => d.online) &&
          serverB.read(deviceRegistryProvider).values.any((d) => d.online));

      final regA = serverA.read(deviceRegistryProvider);
      final regB = serverB.read(deviceRegistryProvider);
      expect(regA.length, 1);
      expect(regB.length, 1);
      // deviceId sama persis di kedua server.
      expect(regA.keys.first, regB.keys.first);
      expect(regA.values.first.online, true);
      expect(regB.values.first.online, true);
    });

    test('broadcast dari HP diterima SEMUA server (fondasi share ke semua)',
        () async {
      final mgr = remote.read(connectionManagerProvider.notifier);
      await mgr.connect(host: '127.0.0.1', port: portOf(serverA), pin: '1234');
      await mgr.connect(host: '127.0.0.1', port: portOf(serverB), pin: '1234');
      await waitFor(() =>
          serverA.read(deviceRegistryProvider).values.any((d) => d.online) &&
          serverB.read(deviceRegistryProvider).values.any((d) => d.online));

      // Satu pesan broadcast — seperti saat HP mulai share — harus sampai ke
      // kedua server. Pakai resolution_request karena tercatat per perangkat.
      mgr.broadcast(SignalMessage.resolutionRequest(preset: ResolutionPreset.p480));

      await waitFor(() =>
          serverA.read(resolutionRequestsProvider).requests.isNotEmpty &&
          serverB.read(resolutionRequestsProvider).requests.isNotEmpty);

      // Kedua server menerima & memproses pesan yang sama.
      expect(serverA.read(resolutionRequestsProvider).requests.values.first,
          ResolutionPreset.p480);
      expect(serverB.read(resolutionRequestsProvider).requests.values.first,
          ResolutionPreset.p480);
    });

    test('putus satu server tidak mengganggu yang lain', () async {
      final mgr = remote.read(connectionManagerProvider.notifier);
      await mgr.connect(host: '127.0.0.1', port: portOf(serverA), pin: '1234');
      await mgr.connect(host: '127.0.0.1', port: portOf(serverB), pin: '1234');
      await waitFor(() => remote.read(connectionManagerProvider).connectedCount == 2);

      final idA = '127.0.0.1:${portOf(serverA)}';
      await mgr.disconnect(idA);

      await waitFor(() => remote.read(connectionManagerProvider).connectedCount == 1);
      expect(remote.read(connectionManagerProvider).connectedCount, 1);
      expect(remote.read(connectionManagerProvider).hasConnected, true);

      // Server B masih punya perangkatnya.
      expect(serverB.read(deviceRegistryProvider).values.first.online, true);
      // Server A melihat perangkatnya lepas.
      await waitFor(
        () => serverA.read(deviceRegistryProvider).values.first.online == false,
      );
    });

    test('PIN salah pada satu server tidak menggagalkan yang lain', () async {
      final mgr = remote.read(connectionManagerProvider.notifier);
      await mgr.connect(host: '127.0.0.1', port: portOf(serverA), pin: '1234');
      // `connect` hanya membuka WS + kirim hello; hasil auth datang asinkron.
      // PIN salah ditandai lewat phase `failed`, bukan nilai balik connect().
      await mgr.connect(host: '127.0.0.1', port: portOf(serverB), pin: '9999');

      // Server A connected, server B gagal auth.
      await waitFor(() =>
          remote.read(connectionManagerProvider).connectedCount == 1 &&
          remote.read(connectionManagerProvider).connections.values
              .any((s) => s.phase == ConnectionPhase.failed));

      final state = remote.read(connectionManagerProvider);
      final failed = state.connections.values
          .firstWhere((s) => s.phase == ConnectionPhase.failed);
      expect(failed.lastError, isNotNull);
      // Koneksi ke server A tetap hidup — kegagalan satu server terisolasi.
      expect(state.hasConnected, true);
      expect(state.connectedCount, 1);
    });
  });
}
