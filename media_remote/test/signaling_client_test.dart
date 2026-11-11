import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/signaling/connection_state.dart';
import 'package:media_remote/features/signaling/signaling_client.dart';
import 'package:media_remote/features/stage/stage_status.dart';

import 'fake_server.dart';

/// Server NSVC palsu berbasis dart:io (tanpa dependensi tambahan).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer makeContainer() => ProviderContainer(
        overrides: [
          sessionStoreProvider.overrideWithValue(
            SessionStore(MemorySessionBackend()),
          ),
        ],
      );

  test('pairing sukses -> state connected dengan role dan nama server', () async {
    final server = await FakeServer.start();
    server.onMessage((msg, s) {
      if (msg.type == MessageType.hello) {
        s.send(SignalMessage.helloAck(
          sessionToken: 'token-abc',
          role: Role.operator,
          serverName: 'Studio PC',
          config: {'transportMode': 'udp_only', 'defaultProfile': 'high', 'maxStreams': 4},
        ));
      }
    });

    final container = makeContainer();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    final client = container.read(signalingClientProvider.notifier);
    await client.connect(host: '127.0.0.1', port: server.socketPort, pin: '1234');

    await waitFor(() => container.read(signalingClientProvider).isConnected);

    final state = container.read(signalingClientProvider);
    expect(state.serverName, 'Studio PC');
    expect(state.role, Role.operator);
    expect(state.isOperator, isTrue);
    expect(client.sessionToken, 'token-abc');

    // Hello harus membawa deviceId, pin, dan capabilities.
    final hello = server.received.firstWhere((m) => m.type == MessageType.hello);
    expect(hello.str('pin'), '1234');
    expect(hello.str('deviceId'), isNotNull);
    expect(hello.payload['capabilities'], isA<Map>());
    // hello dikirim sebelum hello_ack: tidak membawa token.
    expect(hello.token, isNull);

    // Config dari hello_ack tersimpan.
    final config = container.read(remoteConfigProvider);
    expect(config.transportMode, TransportMode.udpOnly);
    expect(config.defaultProfile, QualityProfile.high);
  });

  test('server ping dibalas dengan pong memakai t yang sama', () async {
    final server = await FakeServer.start();
    server.onMessage((msg, s) {
      if (msg.type == MessageType.hello) {
        s.send(SignalMessage.helloAck(
          sessionToken: 'token-123456',
          role: Role.source,
          serverName: 'S',
          config: const {},
        ));
      }
    });

    final container = makeContainer();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    await container.read(signalingClientProvider.notifier)
        .connect(host: '127.0.0.1', port: server.socketPort, pin: '1234');
    await waitFor(() => container.read(signalingClientProvider).isConnected);

    server.send(SignalMessage.ping(t: 123456));

    await waitFor(() => server.received.any((m) => m.type == MessageType.pong));
    final pong = server.received.firstWhere((m) => m.type == MessageType.pong);
    expect(pong.integer('t'), 123456);
    // Pesan setelah hello_ack membawa token sesi.
    expect(pong.token, 'token-123456');
  });

  test('pesan lewat send() setelah hello_ack membawa token', () async {
    final server = await FakeServer.start();
    server.onMessage((msg, s) {
      if (msg.type == MessageType.hello) {
        s.send(SignalMessage.helloAck(
          sessionToken: 'token-xyz789',
          role: Role.source,
          serverName: 'S',
          config: const {},
        ));
      }
    });

    final container = makeContainer();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    final client = container.read(signalingClientProvider.notifier);
    await client.connect(host: '127.0.0.1', port: server.socketPort, pin: '1234');
    await waitFor(() => container.read(signalingClientProvider).isConnected);

    expect(client.send(SignalMessage.showRequest(message: 'halo')), isTrue);
    await waitFor(() => server.received.any((m) => m.type == MessageType.showRequest));
    final m = server.received.firstWhere((m) => m.type == MessageType.showRequest);
    expect(m.token, 'token-xyz789');
    expect(server.received.firstWhere((m) => m.type == MessageType.hello).token, isNull);
  });

  test('pesan sebelum hello_ack dibuang (tidak dikirim)', () async {
    final server = await FakeServer.start();
    // Server sengaja tidak membalas hello.
    final container = makeContainer();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    final client = container.read(signalingClientProvider.notifier);
    await client.connect(host: '127.0.0.1', port: server.socketPort, pin: '1234');
    await waitFor(() => server.received.any((m) => m.type == MessageType.hello));

    expect(client.send(SignalMessage.showRequest(message: 'terlalu cepat')), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(server.received.map((m) => m.type), [MessageType.hello]);
  });

  test('kick dari server membuat state kicked', () async {
    final server = await FakeServer.start();
    server.onMessage((msg, s) {
      if (msg.type == MessageType.hello) {
        s.send(SignalMessage.helloAck(
          sessionToken: 'token-123456',
          role: Role.source,
          serverName: 'S',
          config: const {},
        ));
      }
    });

    final container = makeContainer();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    await container.read(signalingClientProvider.notifier)
        .connect(host: '127.0.0.1', port: server.socketPort, pin: '1234');
    await waitFor(() => container.read(signalingClientProvider).isConnected);

    server.send(SignalMessage.kick(reason: 'dikeluarkan operator'));
    await waitFor(() => container.read(signalingClientProvider).phase == ConnectionPhase.kicked);
    expect(container.read(signalingClientProvider).lastError, 'dikeluarkan operator');
  });

  test('PIN salah -> state failed dengan pesan error', () async {
    final server = await FakeServer.start();
    server.onMessage((msg, s) {
      if (msg.type == MessageType.hello) {
        s.send(SignalMessage.error(
          code: ErrorCode.authFailed,
          message: 'PIN salah',
          replyTo: msg.id,
        ));
      }
    });

    final container = makeContainer();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    await container.read(signalingClientProvider.notifier)
        .connect(host: '127.0.0.1', port: server.socketPort, pin: '0000');
    await waitFor(() => container.read(signalingClientProvider).phase == ConnectionPhase.failed);
    expect(container.read(signalingClientProvider).lastError, 'PIN salah');
  });

  test('server menolak versi (UNSUPPORTED_VERSION) -> failed, tidak retry', () async {
    final server = await FakeServer.start();
    server.onMessage((msg, s) {
      if (msg.type == MessageType.hello) {
        s.send(SignalMessage.error(
          code: ErrorCode.unsupportedVersion,
          message: 'versi protokol 1 tidak didukung (server memakai v2)',
          replyTo: msg.id,
        ));
      }
    });

    final container = makeContainer();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    await container.read(signalingClientProvider.notifier)
        .connect(host: '127.0.0.1', port: server.socketPort, pin: '1234');
    await waitFor(
      () => container.read(signalingClientProvider).phase == ConnectionPhase.failed,
    );

    final state = container.read(signalingClientProvider);
    expect(state.lastError, contains('Versi tidak cocok'));

    final conn = container
        .read(connectionManagerProvider.notifier)
        .connection('127.0.0.1:${server.socketPort}');
    expect(conn?.versionRejected, isTrue);
    // Bukan masalah PIN — jangan minta user memasukkan PIN lagi.
    expect(conn?.authRejected, isFalse);

    // Server tidak boleh menerima hello kedua: percobaan ulang tak akan
    // pernah berhasil, jadi remote tidak boleh mencoba otomatis.
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(server.receivedOfType(MessageType.hello).length, 1);
    expect(container.read(signalingClientProvider).phase, ConnectionPhase.failed);
  });

  test('amplop versi lain dari server -> failed, tidak retry', () async {
    final server = await FakeServer.start();
    server.onMessage((msg, s) {
      if (msg.type == MessageType.hello) {
        // Server versi lama membalas memakai amplop v1. Decoder lokal (v2)
        // menolaknya dengan UNSUPPORTED_VERSION saat decode.
        s.sendRaw(jsonEncode({
          'v': 1,
          'type': 'hello_ack',
          'id': 'ack-old',
          'payload': {
            'sessionToken': 'token-lama',
            'role': 'source',
            'serverName': 'S',
            'config': <String, dynamic>{},
          },
        }));
      }
    });

    final container = makeContainer();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    await container.read(signalingClientProvider.notifier)
        .connect(host: '127.0.0.1', port: server.socketPort, pin: '1234');
    await waitFor(
      () => container.read(signalingClientProvider).phase == ConnectionPhase.failed,
    );

    expect(
      container.read(signalingClientProvider).lastError,
      contains('Versi tidak cocok'),
    );
    final conn = container
        .read(connectionManagerProvider.notifier)
        .connection('127.0.0.1:${server.socketPort}');
    expect(conn?.versionRejected, isTrue);

    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(server.receivedOfType(MessageType.hello).length, 1);
  });

  test('stage_state memperbarui snapshot dan status on air perangkat ini', () async {
    final server = await FakeServer.start();
    server.onMessage((msg, s) {
      if (msg.type == MessageType.hello) {
        s.send(SignalMessage.helloAck(
          sessionToken: 'token-123456',
          role: Role.source,
          serverName: 'S',
          config: const {},
        ));
      }
    });

    final container = makeContainer();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    final client = container.read(signalingClientProvider.notifier);
    await client.connect(host: '127.0.0.1', port: server.socketPort, pin: '1234');
    await waitFor(() => container.read(signalingClientProvider).isConnected);

    final deviceId = container.read(sessionStoreProvider).deviceId();
    final id = await deviceId;

    server.send(SignalMessage.stageState(
      status: StageStatus.onAir,
      layoutId: 'single',
      slots: [
        {'sourceId': '$id:s1', 'deviceId': id, 'kind': 'screen'},
      ],
      previewSlots: const [],
    ));

    await waitFor(() => container.read(stageSnapshotProvider).status == StageStatus.onAir);
    final snapshot = container.read(stageSnapshotProvider);
    expect(snapshot.layoutId, 'single');
    expect(snapshot.isDeviceOnAir(id), isTrue);
    expect(snapshot.isDeviceInPreview(id), isFalse);
  });
}
