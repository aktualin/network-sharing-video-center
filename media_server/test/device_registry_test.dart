import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/config/config_store.dart';
import 'package:media_server/core/network/signaling_hub.dart';
import 'package:media_server/core/network/ws_connection.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/devices/connected_device.dart';
import 'package:media_server/features/devices/device_registry.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'helpers.dart';

/// Hub palsu: mencatat pesan terkirim tanpa WebSocket.
class FakeHub extends SignalingHub {
  FakeHub(super.ref);
  final sent = <(String, SignalMessage)>[];
  final kicked = <String>[];
  final connected = <String>{};

  @override
  bool send(String deviceId, SignalMessage msg) {
    if (!connected.contains(deviceId)) return false;
    sent.add((deviceId, msg));
    return true;
  }

  @override
  Future<void> kick(String deviceId, {String reason = 'operator'}) async {
    kicked.add(deviceId);
    connected.remove(deviceId);
  }
}

void main() {
  late FakeHub hub;

  Future<(DeviceRegistry, FakeHub)> setup() async {
    final (c, _) = await testContainer(
      overrides: [
        signalingHubProvider.overrideWith((ref) => hub = FakeHub(ref)),
      ],
    );
    c.read(signalingHubProvider);
    return (c.read(deviceRegistryProvider.notifier), hub);
  }

  WsConnection conn(String id, {Role role = Role.source}) {
    // WsConnection membutuhkan channel; untuk registry hanya field metadata yang dibaca.
    final c = WsConnection(_FakeWs(), '192.168.1.${id.hashCode % 200 + 2}');
    c.deviceId = id;
    c.sessionToken = 'tok-$id';
    c.role = role;
    return c;
  }

  test('onConnected menambah perangkat dengan metadata hello', () async {
    final (reg, _) = await setup();
    reg.onConnected(conn('dev-00000001'), {
      'model': 'SM-T510',
      'osVersion': 'Android 14',
      'appVersion': '1.0.0',
      'capabilities': {'screen': true, 'camera': false},
    }, displayName: 'Tablet Budi');
    final d = reg['dev-00000001']!;
    expect(d.name, 'Tablet Budi');
    expect(d.model, 'SM-T510');
    expect(d.online, isTrue);
    expect(d.capabilities['screen'], isTrue);
    expect(d.capabilities['camera'], isFalse);
  });

  test(
    'onPong menghitung rata-rata bergerak 5 sampel dan memotong riwayat 30',
    () async {
      final (reg, _) = await setup();
      reg.onConnected(conn('dev-00000001'), {}, displayName: 'A');
      // RTT: 10,20,30,40,50,60,70 → window 5 terakhir = 30..70 → avg 50
      for (final rtt in [10, 20, 30, 40, 50, 60, 70]) {
        // Timestamp diambil saat pemanggilan supaya tidak mengukur waktu eksekusi test.
        reg.onPong('dev-00000001', DateTime.now().millisecondsSinceEpoch - rtt);
      }
      final d = reg['dev-00000001']!;
      expect(d.wsPingMs, inInclusiveRange(48, 52));
      expect(d.pingHistory.length, 7);
      for (var i = 0; i < 40; i++) {
        reg.onPong('dev-00000001', DateTime.now().millisecondsSinceEpoch - 5);
      }
      expect(
        reg['dev-00000001']!.pingHistory.length,
        DeviceRegistry.historyLen,
      );
    },
  );

  test('onPong RTT tidak masuk akal diabaikan', () async {
    final (reg, _) = await setup();
    reg.onConnected(conn('dev-00000001'), {}, displayName: 'A');
    reg.onPong(
      'dev-00000001',
      DateTime.now().millisecondsSinceEpoch + 5000,
    ); // negatif
    expect(reg['dev-00000001']!.wsPingMs, isNull);
  });

  test('onStats mengisi metrik WebRTC', () async {
    final (reg, _) = await setup();
    reg.onConnected(conn('dev-00000001'), {}, displayName: 'A');
    reg.onStats('dev-00000001', {
      'rttMs': 23,
      'lossPct': 0.4,
      'bitrateKbps': 1450,
      'fps': 29,
      'width': 1280,
      'height': 720,
      'transport': 'udp',
      'candidateType': 'host',
    });
    final d = reg['dev-00000001']!;
    expect(d.rtcRttMs, 23);
    expect(d.packetLoss, 0.4);
    expect(d.bitrateKbps, 1450);
    expect(d.fps, 29);
    expect(d.resolution, '1280x720');
    expect(d.transport, 'udp');
    expect(d.isRelay, isFalse);
  });

  test(
    'onDisconnected menandai offline dan membersihkan metrik transient',
    () async {
      final (reg, _) = await setup();
      reg.onConnected(conn('dev-00000001'), {}, displayName: 'A');
      reg.onPong('dev-00000001', DateTime.now().millisecondsSinceEpoch - 10);
      reg.setStageStatus('dev-00000001', StageStatus.onAir);
      reg.onDisconnected('dev-00000001');
      final d = reg['dev-00000001']!;
      expect(d.online, isFalse);
      expect(d.wsPingMs, isNull);
      expect(d.stageStatus, StageStatus.standby);
      expect(d.activeStreams, isEmpty);
    },
  );

  test('stream add/remove', () async {
    final (reg, _) = await setup();
    reg.onConnected(conn('dev-00000001'), {}, displayName: 'A');
    reg.addStream(
      'dev-00000001',
      const ActiveStream(streamId: 's1', kind: StreamKind.screen),
    );
    reg.addStream(
      'dev-00000001',
      const ActiveStream(streamId: 's2', kind: StreamKind.camera),
    );
    reg.addStream(
      'dev-00000001',
      const ActiveStream(streamId: 's1', kind: StreamKind.camera),
    ); // ganti
    expect(reg['dev-00000001']!.activeStreams.length, 2);
    expect(
      reg['dev-00000001']!.activeStreams
          .firstWhere((s) => s.streamId == 's1')
          .kind,
      StreamKind.camera,
    );
    reg.removeStream('dev-00000001', 's1');
    expect(reg['dev-00000001']!.activeStreams.map((s) => s.streamId), ['s2']);
  });

  test('sortedDevicesProvider: online dulu lalu nama', () async {
    final (c, _) = await testContainer(
      overrides: [
        signalingHubProvider.overrideWith((ref) => hub = FakeHub(ref)),
      ],
    );
    final reg = c.read(deviceRegistryProvider.notifier);
    reg.onConnected(conn('dev-0000000b'), {}, displayName: 'Zed');
    reg.onConnected(conn('dev-0000000a'), {}, displayName: 'Amy');
    reg.onConnected(conn('dev-0000000c'), {}, displayName: 'Bob');
    reg.onDisconnected('dev-0000000a');
    final names = c.read(sortedDevicesProvider).map((d) => d.name).toList();
    expect(names, ['Bob', 'Zed', 'Amy']);
    expect(c.read(onlineCountProvider), 2);
  });

  test('rename & setRole mempersist ke config dan memperbarui state', () async {
    final (c, _) = await testContainer(
      overrides: [
        signalingHubProvider.overrideWith((ref) => hub = FakeHub(ref)),
      ],
    );
    c.read(signalingHubProvider);
    final reg = c.read(deviceRegistryProvider.notifier);
    reg.onConnected(conn('dev-00000001'), {}, displayName: 'A');
    await reg.rename('dev-00000001', '  Tablet Kelas  ');
    expect(reg['dev-00000001']!.name, 'Tablet Kelas');
    await reg.setRole('dev-00000001', Role.operator);
    expect(reg['dev-00000001']!.role, Role.operator);
    expect(
      hub.kicked,
      contains('dev-00000001'),
    ); // remote reconnect untuk role baru
    final cfg = c.read(configValueProvider);
    expect(cfg.deviceNames['dev-00000001'], 'Tablet Kelas');
    expect(cfg.operatorDevices, contains('dev-00000001'));
  });

  test('block menyimpan ke config, kick, dan menghapus dari daftar', () async {
    final (c, _) = await testContainer(
      overrides: [
        signalingHubProvider.overrideWith((ref) => hub = FakeHub(ref)),
      ],
    );
    c.read(signalingHubProvider);
    final reg = c.read(deviceRegistryProvider.notifier);
    reg.onConnected(conn('dev-00000001'), {}, displayName: 'A');
    await reg.block('dev-00000001');
    expect(reg['dev-00000001'], isNull);
    expect(hub.kicked, contains('dev-00000001'));
    expect(
      c.read(configValueProvider).blockedDevices,
      contains('dev-00000001'),
    );
    await reg.unblock('dev-00000001');
    expect(c.read(configValueProvider).blockedDevices, isEmpty);
  });
}

/// Channel WebSocket dummy; tidak pernah dipakai mengirim di test registry.
class _FakeWs implements WebSocketChannel {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
