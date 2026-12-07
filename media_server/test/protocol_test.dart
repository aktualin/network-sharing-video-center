import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';

void main() {
  group('amplop', () {
    test('round-trip encode/decode mempertahankan semua field', () {
      final m = SignalMessage.ping(t: 123);
      final back = SignalMessage.decode(m.encode());
      expect(back.v, protocolVersion);
      expect(back.type, MessageType.ping);
      expect(back.id, m.id);
      expect(back.payload['t'], 123);
    });

    test('token ikut round-trip; withToken mempertahankan id', () {
      final m = SignalMessage.ping(t: 1).withToken('tok-abc');
      final json = m.toJson();
      expect(json['token'], 'tok-abc');
      final back = SignalMessage.decode(m.encode());
      expect(back.token, 'tok-abc');
      expect(back.id, m.id);
      expect(back.payload['t'], 1);
    });

    test('token null tidak ditulis ke JSON', () {
      final m = SignalMessage.ping(t: 1);
      expect(m.token, isNull);
      expect(m.toJson().containsKey('token'), isFalse);
      expect(SignalMessage.decode(m.encode()).token, isNull);
    });

    test('token bukan string ditolak dengan BAD_MESSAGE', () {
      final json = {
        'v': protocolVersion,
        'type': 'ping',
        'id': 'x',
        'token': 5,
        'payload': {'t': 1},
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(
          isA<ProtocolException>().having(
            (e) => e.code,
            'code',
            ErrorCode.badMessage,
          ),
        ),
      );
    });

    test('versi lama (v1) ditolak dengan UNSUPPORTED_VERSION', () {
      final json = {
        'v': 1,
        'type': 'ping',
        'id': 'x',
        'payload': {'t': 1},
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(
          isA<ProtocolException>().having(
            (e) => e.code,
            'code',
            ErrorCode.unsupportedVersion,
          ),
        ),
      );
    });

    test('versi protokol saat ini adalah 2', () {
      expect(protocolVersion, 2);
    });

    test('pesan versi lama menyuruh perbarui APK dan server', () {
      final json = {
        'v': 1,
        'type': 'ping',
        'id': 'x',
        'payload': {'t': 1},
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(
          isA<ProtocolException>()
              .having((e) => e.code, 'code', ErrorCode.unsupportedVersion)
              .having((e) => e.message, 'message', contains('perbarui')),
        ),
      );
    });

    test('field hilang ditolak dengan BAD_MESSAGE', () {
      for (final json in [
        {
          'type': 'ping',
          'id': 'x',
          'payload': {'t': 1},
        },
        {
          'v': protocolVersion,
          'id': 'x',
          'payload': {'t': 1},
        },
        {
          'v': protocolVersion,
          'type': 'ping',
          'payload': {'t': 1},
        },
        {'v': protocolVersion, 'type': 'ping', 'id': 'x'},
        {
          'v': protocolVersion,
          'type': 'ping',
          'id': 'x',
          'payload': 'bukan objek',
        },
      ]) {
        expect(
          () => SignalMessage.fromJson(Map<String, dynamic>.from(json)),
          throwsA(
            isA<ProtocolException>().having(
              (e) => e.code,
              'code',
              ErrorCode.badMessage,
            ),
          ),
          reason: jsonEncode(json),
        );
      }
    });

    test('type tidak dikenal ditolak', () {
      expect(
        () => SignalMessage.decode(
          '{"v":$protocolVersion,"type":"nope","id":"x","payload":{}}',
        ),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('JSON rusak ditolak', () {
      expect(
        () => SignalMessage.decode('{oops'),
        throwsA(isA<ProtocolException>()),
      );
      expect(
        () => SignalMessage.decode('[1,2]'),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('id unik antar pesan', () {
      final ids = {for (var i = 0; i < 500; i++) SignalMessage.ping().id};
      expect(ids.length, 500);
    });
  });

  group('enum wire', () {
    test('MessageType wire name sesuai spesifikasi', () {
      expect(MessageType.helloAck.wire, 'hello_ack');
      expect(MessageType.streamStarted.wire, 'stream_started');
      expect(MessageType.qualityRequest.wire, 'quality_request');
      expect(MessageType.stageSnapshot.wire, 'stage_snapshot');
      expect(MessageType.ping.wire, 'ping');
      expect(MessageType.fromWire('stage_command'), MessageType.stageCommand);
      expect(MessageType.fromWire('unknown'), isNull);
    });

    test('StageStatus & TransportMode', () {
      expect(StageStatus.onAir.wire, 'on_air');
      expect(StageStatus.fromWire('on_air'), StageStatus.onAir);
      expect(StageStatus.fromWire('x'), StageStatus.standby);
      expect(TransportMode.udpOnly.wire, 'udp_only');
      expect(TransportMode.fromWire('relay_only'), TransportMode.relayOnly);
      expect(TransportMode.fromWire(null), TransportMode.auto);
    });

    test('ErrorCode', () {
      expect(ErrorCode.fromWire('FORBIDDEN'), ErrorCode.forbidden);
      expect(ErrorCode.fromWire('???'), ErrorCode.internal);
    });
  });

  group('validasi payload', () {
    test('hello valid', () {
      final m = SignalMessage.hello(
        pin: '4821',
        deviceId: 'abcdefgh-1234',
        name: 'Tablet Budi',
        capabilities: {'screen': true},
      );
      final back = SignalMessage.decode(m.encode());
      expect(back.str('pin'), '4821');
      expect(back.obj('capabilities')?['screen'], true);
    });

    test('hello PIN bukan 4 digit ditolak', () {
      final json = SignalMessage.hello(
        pin: '12',
        deviceId: 'abcdefgh',
        name: 'A',
      ).toJson();
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('hello tanpa PIN (pin kosong) valid - hanya pairing memory', () {
      final json = SignalMessage.hello(
        pin: '',
        deviceId: 'abcdefgh',
        name: 'A',
      ).toJson();
      expect(() => SignalMessage.fromJson(json), returnsNormally);
      expect(SignalMessage.fromJson(json).str('pin'), '');
    });

    test('hello deviceId terlalu pendek ditolak', () {
      final json = SignalMessage.hello(
        pin: '1234',
        deviceId: 'abc',
        name: 'A',
      ).toJson();
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('stream_started kind tidak valid ditolak', () {
      final json = {
        'v': protocolVersion,
        'type': 'stream_started',
        'id': 'x',
        'payload': {'streamId': 's1', 'kind': 'hologram'},
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('stream_started kind mic ditolak (berbagi mic dihapus)', () {
      final json = {
        'v': protocolVersion,
        'type': 'stream_started',
        'id': 'x',
        'payload': {'streamId': 's1', 'kind': 'mic'},
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('StreamKind hanya screen dan camera', () {
      expect(StreamKind.values.map((k) => k.name), ['screen', 'camera']);
      expect(StreamKind.fromWire('screen'), StreamKind.screen);
      expect(StreamKind.fromWire('camera'), StreamKind.camera);
      expect(StreamKind.fromWire('mic'), isNull);
    });

    test('youtube videoId format', () {
      expect(
        () => SignalMessage.decode(
          SignalMessage.youtubeOpen(videoId: 'dQw4w9WgXcQ').encode(),
        ),
        returnsNormally,
      );
      expect(
        () => SignalMessage.decode(
          SignalMessage.youtubeOpen(videoId: 'short').encode(),
        ),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('web url format', () {
      expect(
        () => SignalMessage.decode(
          SignalMessage.webOpen(url: 'https://example.com/a').encode(),
        ),
        returnsNormally,
      );
      // Skema selain http(s) ditolak.
      final bad = {
        'v': protocolVersion,
        'type': 'web_open',
        'id': 'x',
        'payload': {'url': 'ftp://example.com/a'},
      };
      expect(
        () => SignalMessage.fromJson(bad),
        throwsA(isA<ProtocolException>()),
      );
      // Bukan URL sama sekali ditolak.
      final junk = {
        'v': protocolVersion,
        'type': 'web_open',
        'id': 'x',
        'payload': {'url': 'bukan url'},
      };
      expect(
        () => SignalMessage.fromJson(junk),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('show_request sourceId web valid', () {
      final json = SignalMessage.showRequest(sourceId: 'web:abc123').toJson();
      expect(() => SignalMessage.fromJson(json), returnsNormally);
      expect(SourceId.isWeb('web:abc123'), isTrue);
      expect(SourceId.isLive('web:abc123'), isFalse);
    });

    test('pong wajib t int', () {
      final json = {
        'v': protocolVersion,
        'type': 'pong',
        'id': 'x',
        'payload': {'t': 'abc'},
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('field tak dikenal diabaikan', () {
      final json = {
        'v': protocolVersion,
        'type': 'ping',
        'id': 'x',
        'payload': {'t': 1, 'extraFutureField': 'ok'},
      };
      expect(SignalMessage.fromJson(json).payload['extraFutureField'], 'ok');
    });
  });

  group('factory', () {
    test('semua factory menghasilkan pesan yang lolos validasi', () {
      final all = <SignalMessage>[
        SignalMessage.hello(pin: '0000', deviceId: 'deviceid-1', name: 'n'),
        SignalMessage.helloAck(
          sessionToken: 'tokentoken',
          role: Role.operator,
          serverName: 's',
          config: {},
        ),
        SignalMessage.offer(streamId: 's', sdp: 'v=0'),
        SignalMessage.answer(streamId: 's', sdp: 'v=0'),
        SignalMessage.ice(
          streamId: 's',
          candidate: 'candidate:1',
          sdpMid: '0',
          sdpMLineIndex: 0,
        ),
        SignalMessage.streamStarted(
          streamId: 's',
          kind: StreamKind.screen,
          width: 1,
          height: 1,
        ),
        SignalMessage.streamStop(streamId: 's'),
        SignalMessage.ping(),
        SignalMessage.pong(t: 1, replyTo: 'x'),
        SignalMessage.stats({'rttMs': 1}),
        SignalMessage.configUpdate(
          transportMode: TransportMode.auto,
          iceServers: [],
        ),
        SignalMessage.qualityRequest(
          streamId: 's',
          profile: QualityProfile.low,
          maxBitrateKbps: 600,
          maxFps: 20,
        ),
        SignalMessage.stageState(status: StageStatus.onAir, slots: []),
        SignalMessage.showRequest(),
        SignalMessage.showResponse(replyTo: 'x', approved: false),
        SignalMessage.control(sourceId: 'file:1', action: 'play'),
        SignalMessage.stageCommand(command: 'take'),
        SignalMessage.stageSnapshot({}),
        SignalMessage.wallpaperSet(fileId: 'f'),
        SignalMessage.wallpaperResult(ok: true),
        SignalMessage.youtubeOpen(videoId: 'dQw4w9WgXcQ'),
        SignalMessage.youtubeClose(videoId: 'dQw4w9WgXcQ'),
        SignalMessage.webOpen(url: 'https://example.com/page'),
        SignalMessage.webClose(url: 'https://example.com/page'),
        SignalMessage.fileUploaded(
          fileId: 'f',
          name: 'a.mp4',
          size: 1,
          type: ContentType.file,
          checksum: '0' * 64,
          sourceHubId: 'hub-1',
          from: 'hub-1',
          to: 'leaf-1',
          pullToken: 'pull-token-1234567890',
        ),
        SignalMessage.kick(),
        SignalMessage.serverInfo(
          os: 'windows',
          name: 'Studio',
          serverName: 'PC-01',
          macAddress: 'aa:bb:cc',
          version: '1.0',
          chainUpload: true,
        ),
        SignalMessage.serverRename(name: 'PC-02'),
        SignalMessage.windowCommand(command: WindowCommand.minimize),
        SignalMessage.windowState(state: WindowState.minimized),
        SignalMessage.resolutionRequest(preset: ResolutionPreset.p720),
        SignalMessage.talkbackOffer(streamId: 'tb', sdp: 'v=0'),
        SignalMessage.talkbackAnswer(streamId: 'tb', sdp: 'v=0'),
        SignalMessage.talkbackIce(streamId: 'tb', candidate: 'candidate:1'),
        SignalMessage.topologyUpdate(
          hubId: 'hub-1',
          role: RelayRole.hub,
          childIds: ['c1', 'c2'],
          tier: 0,
          fanOutMax: 20,
          chainUpload: true,
        ),
        SignalMessage.relayOffer(streamId: 'rl-1', sdp: 'v=0'),
        SignalMessage.relayAnswer(streamId: 'rl-1', sdp: 'v=0'),
        SignalMessage.relayIce(streamId: 'rl-1', candidate: 'candidate:1'),
        SignalMessage.hubFailover(
          newHubId: 'hub-2',
          newHubHost: '192.168.1.20',
          newHubPort: 45678,
          graceDeadlineMs: 1500,
        ),
        SignalMessage.hubElect(candidateId: 'pc-3', loadPct: 42.5),
        SignalMessage.hubHeartbeat(hubId: 'hub-1', seq: 7, loadPct: 12.5),
        SignalMessage.error(code: ErrorCode.forbidden, message: 'no'),
      ];
      for (final m in all) {
        expect(
          () => SignalMessage.decode(m.encode()),
          returnsNormally,
          reason: m.type.wire,
        );
      }
      // Pastikan setiap MessageType tercakup.
      final covered = all.map((m) => m.type).toSet();
      expect(covered, containsAll(MessageType.values));
    });

    test('error membawa replyTo dan extra', () {
      final m = SignalMessage.error(
        code: ErrorCode.authFailed,
        message: 'x',
        replyTo: 'r1',
        extra: {'retryAfterSec': 300},
      );
      expect(m.payload['replyTo'], 'r1');
      expect(m.payload['retryAfterSec'], 300);
      expect(m.payload['code'], 'AUTH_FAILED');
    });
  });

  group('v3 — hub/relay', () {
    test('RelayRole wire name & fromWire', () {
      expect(RelayRole.none.wire, 'none');
      expect(RelayRole.hub.wire, 'hub');
      expect(RelayRole.subRelay.wire, 'sub_relay');
      expect(RelayRole.leaf.wire, 'leaf');
      expect(RelayRole.fromWire('sub_relay'), RelayRole.subRelay);
      expect(RelayRole.fromWire('hub'), RelayRole.hub);
      expect(RelayRole.fromWire('leaf'), RelayRole.leaf);
      expect(RelayRole.fromWire('nope'), RelayRole.none);
      expect(RelayRole.fromWire(null), RelayRole.none);
    });

    test('MessageType wire name v3', () {
      expect(MessageType.topologyUpdate.wire, 'topology_update');
      expect(MessageType.relayOffer.wire, 'relay_offer');
      expect(MessageType.relayAnswer.wire, 'relay_answer');
      expect(MessageType.relayIce.wire, 'relay_ice');
      expect(MessageType.hubFailover.wire, 'hub_failover');
      expect(MessageType.hubElect.wire, 'hub_elect');
      expect(MessageType.hubHeartbeat.wire, 'hub_heartbeat');
      expect(
        MessageType.fromWire('topology_update'),
        MessageType.topologyUpdate,
      );
      expect(MessageType.fromWire('hub_heartbeat'), MessageType.hubHeartbeat);
    });

    test('ErrorCode v3', () {
      expect(ErrorCode.fromWire('HUB_UNREACHABLE'), ErrorCode.hubUnreachable);
      expect(
        ErrorCode.fromWire('TOPOLOGY_CONFLICT'),
        ErrorCode.topologyConflict,
      );
      expect(ErrorCode.hubUnreachable.wire, 'HUB_UNREACHABLE');
      expect(ErrorCode.topologyConflict.wire, 'TOPOLOGY_CONFLICT');
    });

    test('topology_update round-trip', () {
      final m = SignalMessage.topologyUpdate(
        hubId: 'hub-1',
        role: RelayRole.subRelay,
        parentId: 'hub-1',
        childIds: ['leaf-a', 'leaf-b'],
        tier: 1,
        fanOutMax: 20,
      );
      final back = SignalMessage.decode(m.encode());
      expect(back.v, protocolVersion);
      expect(back.type, MessageType.topologyUpdate);
      expect(back.str('hubId'), 'hub-1');
      expect(back.str('role'), 'sub_relay');
      expect(back.str('parentId'), 'hub-1');
      expect(back.payload['childIds'], ['leaf-a', 'leaf-b']);
      expect(back.integer('tier'), 1);
      expect(back.integer('fanOutMax'), 20);
    });

    test('topology_update tanpa parentId (hub) tetap valid', () {
      final m = SignalMessage.topologyUpdate(
        hubId: 'hub-1',
        role: RelayRole.hub,
        tier: 0,
      );
      final back = SignalMessage.decode(m.encode());
      expect(back.str('parentId'), isNull);
      expect(back.str('role'), 'hub');
      expect(back.payload.containsKey('parentId'), isFalse);
    });

    test('topology_update beralamat (Stage 3) round-trip', () {
      final m = SignalMessage.topologyUpdate(
        hubId: 'hub-1',
        role: RelayRole.subRelay,
        parentId: 'hub-1',
        childIds: ['leaf-a'],
        tier: 1,
        fanOutMax: 20,
        from: 'hub-1',
        to: 'relay-1',
        childOwners: {'leaf-a': 'phone-1'},
      );
      final back = SignalMessage.decode(m.encode());
      expect(back.str('from'), 'hub-1');
      expect(back.str('to'), 'relay-1');
      expect(back.payload['childOwners'], {'leaf-a': 'phone-1'});
    });

    test('topology_update backupId (Stage 4) round-trip', () {
      final m = SignalMessage.topologyUpdate(
        hubId: 'hub-1',
        role: RelayRole.hub,
        tier: 0,
        backupId: '192.168.1.20:45678',
      );
      final back = SignalMessage.decode(m.encode());
      expect(back.str('backupId'), '192.168.1.20:45678');
    });

    test('topology_update tanpa backupId tidak mengirim field', () {
      final m = SignalMessage.topologyUpdate(
        hubId: 'hub-1',
        role: RelayRole.hub,
        tier: 0,
      );
      expect(m.payload.containsKey('backupId'), isFalse);
    });

    test('topology_update chainUpload (Stage 5) round-trip', () {
      final m = SignalMessage.topologyUpdate(
        hubId: 'hub-1',
        role: RelayRole.hub,
        tier: 0,
        chainUpload: true,
      );
      final back = SignalMessage.decode(m.encode());
      expect(back.payload['chainUpload'], isTrue);
    });

    test('topology_update tanpa chainUpload tidak mengirim field', () {
      final m = SignalMessage.topologyUpdate(
        hubId: 'hub-1',
        role: RelayRole.hub,
        tier: 0,
      );
      expect(m.payload.containsKey('chainUpload'), isFalse);
    });

    test('topology_update chainUpload bukan bool ditolak', () {
      final json = {
        'v': protocolVersion,
        'type': 'topology_update',
        'id': 'x',
        'payload': {
          'hubId': 'hub-1',
          'role': 'hub',
          'childIds': <String>[],
          'tier': 0,
          'fanOutMax': 20,
          'chainUpload': 'yes',
        },
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('topology_update backupId bukan string ditolak', () {
      final json = {
        'v': protocolVersion,
        'type': 'topology_update',
        'id': 'x',
        'payload': {
          'hubId': 'hub-1',
          'role': 'hub',
          'childIds': <String>[],
          'tier': 0,
          'fanOutMax': 20,
          'backupId': 42,
        },
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('topology_update childOwners tidak valid ditolak', () {
      final json = {
        'v': protocolVersion,
        'type': 'topology_update',
        'id': 'x',
        'payload': {
          'hubId': 'hub-1',
          'role': 'leaf',
          'parentId': 'hub-1',
          'childIds': <String>[],
          'tier': 1,
          'fanOutMax': 20,
          'childOwners': {'leaf-a': 1},
        },
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('topology_update role tidak valid ditolak', () {
      final json = {
        'v': protocolVersion,
        'type': 'topology_update',
        'id': 'x',
        'payload': {
          'hubId': 'hub-1',
          'role': 'boss',
          'childIds': <String>[],
          'tier': 0,
          'fanOutMax': 20,
        },
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('topology_update tanpa tier/fanOutMax ditolak', () {
      final base = {
        'v': protocolVersion,
        'type': 'topology_update',
        'id': 'x',
        'payload': {
          'hubId': 'hub-1',
          'role': 'hub',
          'childIds': <String>[],
          'tier': 0,
          'fanOutMax': 20,
        },
      };
      for (final drop in ['tier', 'fanOutMax', 'childIds', 'hubId']) {
        final payload = Map<String, dynamic>.from(base['payload'] as Map)
          ..remove(drop);
        final json = Map<String, dynamic>.from(base)..['payload'] = payload;
        expect(
          () => SignalMessage.fromJson(json),
          throwsA(isA<ProtocolException>()),
          reason: 'tanpa $drop',
        );
      }
    });

    test('file_uploaded Stage 5 round-trip', () {
      final m = SignalMessage.fileUploaded(
        fileId: 'f',
        name: 'a.mp4',
        size: 10,
        type: ContentType.file,
        checksum: 'a' * 64,
        sourceHubId: 'hub-1',
        from: 'hub-1',
        to: 'leaf-1',
        pullToken: 'pull-token-1234567890',
      );
      final back = SignalMessage.decode(m.encode());
      expect(back.str('checksum'), 'a' * 64);
      expect(back.str('sourceHubId'), 'hub-1');
      expect(back.str('from'), 'hub-1');
      expect(back.str('to'), 'leaf-1');
      expect(back.str('pullToken'), 'pull-token-1234567890');
    });

    test('file_uploaded tanpa field Stage 5 tetap valid', () {
      final m = SignalMessage.fileUploaded(
        fileId: 'f',
        name: 'a.mp4',
        size: 10,
        type: ContentType.file,
      );
      final back = SignalMessage.decode(m.encode());
      expect(back.payload.containsKey('checksum'), isFalse);
      expect(back.payload.containsKey('pullToken'), isFalse);
    });

    test('file_uploaded checksum bukan hex ditolak', () {
      for (final bad in ['x' * 64, 'A' * 64, 'a' * 63, 'a' * 65]) {
        final json = {
          'v': protocolVersion,
          'type': 'file_uploaded',
          'id': 'x',
          'payload': {
            'fileId': 'f',
            'name': 'a.mp4',
            'size': 10,
            'type': 'file',
            'checksum': bad,
          },
        };
        expect(
          () => SignalMessage.fromJson(json),
          throwsA(isA<ProtocolException>()),
          reason: bad,
        );
      }
    });

    test('server_info chainUpload (Stage 5) round-trip', () {
      final m = SignalMessage.serverInfo(
        os: 'windows',
        name: 'Studio',
        chainUpload: true,
      );
      final back = SignalMessage.decode(m.encode());
      expect(back.payload['chainUpload'], isTrue);
    });

    test('relay offer/answer/ice round-trip', () {
      final offer = SignalMessage.relayOffer(streamId: 'rl-1', sdp: 'v=0');
      final backOffer = SignalMessage.decode(offer.encode());
      expect(backOffer.type, MessageType.relayOffer);
      expect(backOffer.str('streamId'), 'rl-1');
      expect(backOffer.str('sdp'), 'v=0');

      final answer = SignalMessage.relayAnswer(streamId: 'rl-1', sdp: 'v=0-a');
      final backAnswer = SignalMessage.decode(answer.encode());
      expect(backAnswer.type, MessageType.relayAnswer);
      expect(backAnswer.str('sdp'), 'v=0-a');

      final ice = SignalMessage.relayIce(
        streamId: 'rl-1',
        candidate: 'candidate:1',
        sdpMid: '0',
        sdpMLineIndex: 0,
      );
      final backIce = SignalMessage.decode(ice.encode());
      expect(backIce.type, MessageType.relayIce);
      expect(backIce.str('candidate'), 'candidate:1');
      expect(backIce.integer('sdpMLineIndex'), 0);
    });

    test('relay offer tanpa sdp ditolak', () {
      final json = {
        'v': protocolVersion,
        'type': 'relay_offer',
        'id': 'x',
        'payload': {'streamId': 'rl-1'},
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('relay offer/answer/ice membawa from/to/kind opsional', () {
      final offer = SignalMessage.relayOffer(
        streamId: 'relay:a:b',
        sdp: 'v=0',
        from: '192.168.1.10:45678',
        to: '192.168.1.20:45678',
        kind: 'camera',
      );
      final backOffer = SignalMessage.decode(offer.encode());
      expect(backOffer.str('from'), '192.168.1.10:45678');
      expect(backOffer.str('to'), '192.168.1.20:45678');
      expect(backOffer.str('kind'), 'camera');

      final answer = SignalMessage.relayAnswer(
        streamId: 'relay:a:b',
        sdp: 'v=0-a',
        from: '192.168.1.20:45678',
        to: '192.168.1.10:45678',
      );
      final backAnswer = SignalMessage.decode(answer.encode());
      expect(backAnswer.str('from'), '192.168.1.20:45678');
      expect(backAnswer.str('to'), '192.168.1.10:45678');

      final ice = SignalMessage.relayIce(
        streamId: 'relay:a:b',
        candidate: 'candidate:1',
        from: '192.168.1.20:45678',
        to: '192.168.1.10:45678',
      );
      final backIce = SignalMessage.decode(ice.encode());
      expect(backIce.str('from'), '192.168.1.20:45678');
      expect(backIce.str('to'), '192.168.1.10:45678');
    });

    test('field relay opsional harus valid bila ada', () {
      Map<String, dynamic> offer(Map<String, dynamic> extra) => {
        'v': protocolVersion,
        'type': 'relay_offer',
        'id': 'x',
        'payload': {'streamId': 'rl-1', 'sdp': 'v=0', ...extra},
      };

      expect(
        () => SignalMessage.fromJson(offer({'kind': 'mic'})),
        throwsA(isA<ProtocolException>()),
      );
      // Bukan string: harus ditolak sebagai BAD_MESSAGE, bukan cast error.
      expect(
        () => SignalMessage.fromJson(offer({'kind': 5})),
        throwsA(isA<ProtocolException>()),
      );
      expect(
        () => SignalMessage.fromJson(offer({'from': ''})),
        throwsA(isA<ProtocolException>()),
      );
      expect(
        () => SignalMessage.fromJson(offer({'to': 5})),
        throwsA(isA<ProtocolException>()),
      );
      expect(
        SignalMessage.fromJson(offer({'kind': 'screen'})).str('kind'),
        'screen',
      );
    });

    test('hub_failover round-trip', () {
      final m = SignalMessage.hubFailover(
        newHubId: 'hub-2',
        newHubHost: '192.168.1.20',
        newHubPort: 45678,
        graceDeadlineMs: 1500,
      );
      final back = SignalMessage.decode(m.encode());
      expect(back.type, MessageType.hubFailover);
      expect(back.str('newHubId'), 'hub-2');
      expect(back.str('newHubHost'), '192.168.1.20');
      expect(back.integer('newHubPort'), 45678);
      expect(back.integer('graceDeadlineMs'), 1500);
    });

    test('hub_failover tanpa port ditolak', () {
      final json = {
        'v': protocolVersion,
        'type': 'hub_failover',
        'id': 'x',
        'payload': {
          'newHubId': 'hub-2',
          'newHubHost': '192.168.1.20',
          'graceDeadlineMs': 1500,
        },
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('hub_elect & hub_heartbeat round-trip', () {
      final elect = SignalMessage.hubElect(candidateId: 'pc-3', loadPct: 42.5);
      final backElect = SignalMessage.decode(elect.encode());
      expect(backElect.type, MessageType.hubElect);
      expect(backElect.str('candidateId'), 'pc-3');
      expect(backElect.dbl('loadPct'), 42.5);

      final hb = SignalMessage.hubHeartbeat(
        hubId: 'hub-1',
        seq: 7,
        loadPct: 12.5,
      );
      final backHb = SignalMessage.decode(hb.encode());
      expect(backHb.type, MessageType.hubHeartbeat);
      expect(backHb.str('hubId'), 'hub-1');
      expect(backHb.integer('seq'), 7);
      expect(backHb.dbl('loadPct'), 12.5);
    });

    test('hub_heartbeat tanpa seq ditolak', () {
      final json = {
        'v': protocolVersion,
        'type': 'hub_heartbeat',
        'id': 'x',
        'payload': {'hubId': 'hub-1', 'loadPct': 1.0},
      };
      expect(
        () => SignalMessage.fromJson(json),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('pesan hub/relay tidak bisa dikirim ke server sebagai sumber', () {
      // Sanity: type baru punya wire unik, tidak bentrok dengan type lama.
      final wires = MessageType.values.map((t) => t.wire).toSet();
      expect(wires.length, MessageType.values.length);
    });
  });

  group('helper', () {
    test('akses payload bertipe', () {
      final m = SignalMessage(
        type: MessageType.stats,
        payload: {
          'a': 'x',
          'b': 2,
          'c': 2.7,
          'd': true,
          'e': {'k': 1},
          'f': [
            {'i': 1},
            'junk',
          ],
        },
      );
      expect(m.str('a'), 'x');
      expect(m.str('b'), isNull);
      expect(m.integer('b'), 2);
      expect(m.integer('c'), 3);
      expect(m.dbl('b'), 2.0);
      expect(m.boolean('d'), true);
      expect(m.obj('e')?['k'], 1);
      expect(m.objList('f').length, 1);
      expect(m.objList('zzz'), isEmpty);
    });

    test('SourceId', () {
      expect(SourceId.live('dev', 'scr-1'), 'dev:scr-1');
      expect(SourceId.deviceOf('dev:scr-1'), 'dev');
      expect(SourceId.streamOf('dev:scr-1'), 'scr-1');
      expect(SourceId.isLive('file:abc'), isFalse);
      expect(SourceId.isYoutube('yt:dQw4w9WgXcQ'), isTrue);
      expect(SourceId.deviceOf('file:abc'), isNull);
    });
  });
  test('show_request sourceId hanya file:/yt:/web:', () {
    final ok = SignalMessage.showRequest(sourceId: 'file:abc').encode();
    expect(SignalMessage.decode(ok).str('sourceId'), 'file:abc');
    final live = SignalMessage.showRequest(sourceId: 'hp-lain:s1').encode();
    expect(() => SignalMessage.decode(live), throwsA(isA<ProtocolException>()));
  });

  group('nama alias server', () {
    Map<String, dynamic> raw(String type, Map<String, dynamic> payload) => {
      'v': protocolVersion,
      'type': type,
      'id': 'x',
      'payload': payload,
    };

    test('sanitizeServerName merapikan spasi & karakter kontrol', () {
      expect(sanitizeServerName('  PC-01  '), 'PC-01');
      expect(sanitizeServerName('Lab\t\n  Utama'), 'Lab Utama');
      expect(sanitizeServerName('   '), isNull);
      expect(sanitizeServerName(''), isNull);
      expect(sanitizeServerName('\u0000\u0007'), isNull);
    });

    test('sanitizeServerName memotong ke 40 tanpa memecah emoji', () {
      expect(sanitizeServerName('a' * 50), 'a' * maxServerNameLength);
      // 39 huruf + emoji 2 unit UTF-16 = 41 → emoji dibuang utuh.
      final cut = sanitizeServerName('${'b' * 39}😀')!;
      expect(cut, 'b' * 39);
      expect(cut.length, lessThanOrEqualTo(maxServerNameLength));
    });

    test('server_rename round-trip', () {
      final m = SignalMessage.serverRename(name: 'PC-01');
      final back = SignalMessage.decode(m.encode());
      expect(back.type, MessageType.serverRename);
      expect(m.type.wire, 'server_rename');
      expect(back.str('name'), 'PC-01');
    });

    test('server_rename tanpa nama / kosong / > 40 ditolak', () {
      for (final payload in [
        <String, dynamic>{},
        {'name': ''},
        {'name': '   '},
        {'name': 5},
        {'name': 'x' * 41},
      ]) {
        expect(
          () => SignalMessage.fromJson(raw('server_rename', payload)),
          throwsA(isA<ProtocolException>()),
          reason: '$payload',
        );
      }
    });

    test('server_info membawa hostname (name) & alias (serverName)', () {
      final m = SignalMessage.serverInfo(
        os: 'windows',
        name: 'DESKTOP-ABC',
        serverName: 'PC-01',
      );
      final back = SignalMessage.decode(m.encode());
      expect(back.str('name'), 'DESKTOP-ABC');
      expect(back.str('serverName'), 'PC-01');
    });

    test('server_info tanpa serverName tetap valid (server lama)', () {
      final m = SignalMessage.serverInfo(os: 'windows', name: 'DESKTOP-ABC');
      expect(m.payload.containsKey('serverName'), isFalse);
      expect(SignalMessage.decode(m.encode()).str('serverName'), isNull);
    });

    test('server_info dengan serverName tidak valid ditolak', () {
      for (final alias in ['', '  ', 'x' * 41, 7]) {
        expect(
          () => SignalMessage.fromJson(
            raw('server_info', {'os': 'w', 'name': 'h', 'serverName': alias}),
          ),
          throwsA(isA<ProtocolException>()),
          reason: '$alias',
        );
      }
    });
  });
}
