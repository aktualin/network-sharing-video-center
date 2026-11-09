import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/signaling/connection_state.dart';
import 'package:media_remote/features/signaling/signaling_client.dart';
import 'package:media_remote/features/stage/stage_status.dart';

/// Server NSVC palsu berbasis dart:io (tanpa dependensi tambahan).
class FakeServer {
  FakeServer._(this._server, this.socketPort);

  static Future<FakeServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeServer._(server, server.port);
    server.listen((request) async {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = 404;
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      fake._sockets.add(socket);
      socket.listen((raw) {
        if (raw is! String) return;
        final msg = SignalMessage.decode(raw);
        fake.received.add(msg);
        fake._onMessage?.call(msg, fake);
      });
    });
    return fake;
  }

  final HttpServer _server;
  final int socketPort;
  final List<WebSocket> _sockets = [];
  final List<SignalMessage> received = [];

  void Function(SignalMessage msg, FakeServer server)? _onMessage;

  void onMessage(void Function(SignalMessage msg, FakeServer server) handler) {
    _onMessage = handler;
  }

  void send(SignalMessage msg) {
    for (final s in _sockets) {
      s.add(jsonEncode(msg.toJson()));
    }
  }

  Future<void> close() async {
    for (final s in _sockets) {
      await s.close();
    }
    await _server.close(force: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer makeContainer() => ProviderContainer(
        overrides: [
          sessionStoreProvider.overrideWithValue(
            SessionStore(MemorySessionBackend()),
          ),
        ],
      );

  Future<void> waitFor(bool Function() condition, {Duration timeout = const Duration(seconds: 5)}) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('timeout menunggu kondisi');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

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
