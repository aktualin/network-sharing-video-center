import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/config/config_store.dart';
import 'package:media_server/core/network/server_service.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/audio/audio_mixer.dart';
import 'package:media_server/features/content/content_registry.dart';
import 'package:media_server/features/pairing/pin_controller.dart';
import 'package:media_server/features/stage/scene.dart';
import 'package:media_server/features/stage/stage_commands.dart';
import 'package:media_server/features/stage/stage_controller.dart';
import 'package:media_server/features/stage/stage_state.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'helpers.dart';

/// Klien WS uji sederhana.
class TestClient {
  TestClient(this.ch) {
    ch.stream.listen(
      (d) {
        final m = SignalMessage.decode(d as String);
        if (m.type == MessageType.helloAck) token = m.str('sessionToken');
        // Jawab ping server supaya koneksi tidak kicked.
        if (m.type == MessageType.ping) {
          send(SignalMessage.pong(t: m.integer('t') ?? 0, replyTo: m.id));
        }
        if (_waiter != null && !_waiter!.isCompleted) {
          _waiter!.complete(m);
          _waiter = null;
        } else {
          _buffer.add(m);
        }
      },
      onError: (_) {},
    );
  }

  final WebSocketChannel ch;
  final _buffer = <SignalMessage>[];
  Completer<SignalMessage>? _waiter;

  /// sessionToken dari hello_ack; ditempel ke setiap pesan selain hello.
  String? token;

  void send(SignalMessage m) {
    final t = token;
    ch.sink.add((m.type != MessageType.hello && t != null ? m.withToken(t) : m).encode());
  }

  Future<SignalMessage> next({Duration timeout = const Duration(seconds: 3)}) {
    if (_buffer.isNotEmpty) return Future.value(_buffer.removeAt(0));
    _waiter = Completer<SignalMessage>();
    return _waiter!.future.timeout(timeout);
  }

  Future<SignalMessage> expectType(MessageType t) async {
    for (var i = 0; i < 10; i++) {
      final m = await next();
      if (m.type == t) return m;
      if (m.type == MessageType.ping) continue;
      if (m.type == MessageType.serverInfo) continue;
      fail('dapat ${m.type.wire}, berharap ${t.wire}: ${m.payload}');
    }
    fail('tidak ada ${t.wire}');
  }
}

void main() {
  group('scene', () {
    test('sceneFromState menyimpan deviceId untuk sumber live', () {
      final state = StageState(
        preview: StageBus(slots: const [Slot(index: 0, sourceId: 'perangkat-a:s1')]),
        program: StageBus(slots: const [Slot(index: 0, sourceId: 'perangkat-a:s1')]),
      );
      final scene = sceneFromState(id: 's1', name: 'Pembukaan', state: state);
      expect(scene.slots.length, 1);
      expect(scene.slots.first.deviceId, 'perangkat-a');
      expect(scene.slots.first.sourceId, isNull);
    });

    test('recallScene mengisi slot dari resolver, perangkat kosong → slot kosong', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final controller = container.read(stageControllerProvider.notifier);

      final scene = Scene(
        id: 's1',
        name: 'Uji',
        layoutId: 'side_by_side',
        slots: const [
          SceneSlot(index: 0, deviceId: 'devA'),
          SceneSlot(index: 1, deviceId: 'devB'),
        ],
      );

      controller.recallScene(scene, StageBusId.program, (deviceId, kind) {
        return deviceId == 'devA' ? 'perangkat-a:s1' : null;
      });

      final program = container.read(stageControllerProvider).program;
      expect(program.layoutId, 'side_by_side');
      expect(program.slots[0].sourceId, 'perangkat-a:s1');
      expect(program.slots[1].sourceId, isNull);
    });
  });

  group('audio mixer', () {
    test('volume efektif = master × volume sumber, dan bisukan = 0', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final mixer = container.read(audioMixerProvider.notifier);

      mixer.setMaster(0.5);
      mixer.setSourceVolume('perangkat-a:s1', 0.8);
      expect(mixer.effectiveVolume('perangkat-a:s1'), closeTo(0.4, 0.001));

      mixer.setSourceMuted('perangkat-a:s1', true);
      expect(mixer.effectiveVolume('perangkat-a:s1'), 0);

      mixer.setSourceMuted('perangkat-a:s1', false);
      expect(mixer.effectiveVolume('perangkat-a:s1'), closeTo(0.4, 0.001));
    });
  });

  group('perintah operator', () {
    late ProviderContainer c;
    late int port;

    setUp(() async {
      final (cc, _) = await testContainer();
      c = cc;
      // Port 0: OS memilih port bebas, tidak bentrok antar file test.
      await c.read(serverServiceProvider).start(0);
      port = c.read(serverServiceProvider).boundPort!;
      c.read(pinProvider.notifier).set('1234');
      await c.read(configProvider.notifier)
          .mutate((cfg) => cfg.copyWith(operatorDevices: {'operator-1'}));
      c.read(stageCommandServiceProvider).attach();
    });

    tearDown(() async {
      await c.read(serverServiceProvider).stop();
      c.dispose();
    });

    Future<TestClient> connectAs(String deviceId) async {
      final client = TestClient(
          WebSocketChannel.connect(Uri.parse('ws://127.0.0.1:$port/ws')));
      client.send(SignalMessage.hello(
        pin: '1234',
        deviceId: deviceId,
        name: deviceId,
        model: 'Test',
        osVersion: 'T',
        appVersion: '1',
      ));
      await client.expectType(MessageType.helloAck);
      return client;
    }

    test('operator bisa setLayout dan TAKE lewat stage_command', () async {
      final client = await connectAs('operator-1');

      client.send(SignalMessage.stageCommand(
        command: 'setLayout',
        args: {'target': 'preview', 'layoutId': 'grid2x2'},
      ));
      client.send(SignalMessage.stageCommand(
        command: 'assignSlot',
        args: {'target': 'preview', 'slotIndex': 0, 'sourceId': 'perangkat-a:s1'},
      ));
      client.send(SignalMessage.stageCommand(command: 'take'));

      // Tunggu perintah diproses server.
      await Future<void>.delayed(const Duration(milliseconds: 300));

      final state = c.read(stageControllerProvider);
      expect(state.program.layoutId, 'grid2x2');
      expect(state.program.slots.first.sourceId, 'perangkat-a:s1');

      // Snapshot dikirim ke operator.
      SignalMessage? last;
      for (var i = 0; i < 6; i++) {
        final m = await client.next(timeout: const Duration(seconds: 2));
        if (m.type == MessageType.stageSnapshot) last = m;
      }
      expect(last, isNotNull);
      final body = last!.payload;
      expect((body['program'] as Map)['layoutId'], 'grid2x2');
    });

    test('perangkat non-operator ditolak', () async {
      final client = await connectAs('perangkat-biasa');
      client.send(SignalMessage.stageCommand(command: 'take'));
      final err = await client.expectType(MessageType.error);
      expect(err.payload['code'], ErrorCode.forbidden.wire);
    });

    test('show_request masuk daftar dan bisa disetujui operator', () async {
      // Jalur pending hanya aktif bila autoApprove dimatikan.
      await c.read(configProvider.notifier)
          .mutate((cfg) => cfg.copyWith(autoApproveShowRequest: false));
      final client = await connectAs('perangkat-a');
      client.send(SignalMessage.showRequest(streamId: 's1', message: 'Tolong tampil'));
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final pending = c.read(showRequestRegistryProvider);
      expect(pending.length, 1);
      expect(pending.first.deviceId, 'perangkat-a');

      c.read(stageCommandServiceProvider).approve(pending.first.id);
      final response = await client.expectType(MessageType.showResponse);
      expect(response.payload['approved'], true);
      expect(response.payload['target'], 'preview');
      expect(c.read(stageControllerProvider).preview.slots.first.sourceId, 'perangkat-a:s1');
    });

    test('show_request otomatis disetujui secara default (autoApprove = true)', () async {
      expect(c.read(configValueProvider).autoApproveShowRequest, isTrue);
      final client = await connectAs('perangkat-b');
      client.send(SignalMessage.showRequest(streamId: 's2'));
      final response = await client.expectType(MessageType.showResponse);
      expect(response.payload['approved'], true);
      expect(c.read(showRequestRegistryProvider), isEmpty);
    });

    test('show_request berkas (sourceId file:) disetujui ke Preview', () async {
      await c.read(configProvider.notifier)
          .mutate((cfg) => cfg.copyWith(autoApproveShowRequest: false));
      c.read(contentRegistryProvider.notifier).addFile(
            fileId: 'abc123',
            type: ContentType.file,
            title: 'klip.mp4',
            size: 10,
          );
      final client = await connectAs('perangkat-a');
      client.send(SignalMessage.showRequest(sourceId: 'file:abc123'));
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final pending = c.read(showRequestRegistryProvider);
      expect(pending.single.sourceId, 'file:abc123');
      c.read(stageCommandServiceProvider).approve(pending.single.id);
      final response = await client.expectType(MessageType.showResponse);
      expect(response.payload['approved'], true);
      expect(c.read(stageControllerProvider).preview.slots.first.sourceId, 'file:abc123');
    });

    test('show_request sumber tak dikenal langsung ditolak not_found', () async {
      final client = await connectAs('perangkat-a');
      client.send(SignalMessage.showRequest(sourceId: 'yt:dQw4w9WgXcQ'));
      final response = await client.expectType(MessageType.showResponse);
      expect(response.payload['approved'], false);
      expect(response.payload['reason'], 'not_found');
      expect(c.read(showRequestRegistryProvider), isEmpty);
    });
  });
}
