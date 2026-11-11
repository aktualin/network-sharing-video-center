import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/config/app_config.dart';
import 'package:media_server/core/config/config_store.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/network/ice_server_probe.dart';
import 'package:media_server/features/network/network_settings.dart';

import 'helpers.dart';

void main() {
  group('IceUrl.parse', () {
    test('format umum', () {
      final stun = IceUrl.parse('stun:192.168.1.10:3478')!;
      expect(stun.isTurn, isFalse);
      expect(stun.port, 3478);
      expect(stun.transport, 'udp');

      final turnTcp = IceUrl.parse('turn:192.168.1.10:3478?transport=tcp')!;
      expect(turnTcp.isTurn, isTrue);
      expect(turnTcp.transport, 'tcp');

      final turns = IceUrl.parse('turns:turn.lan')!;
      expect(turns.port, 5349);
      expect(turns.transport, 'tcp');

      expect(IceUrl.parse('stun:host.lan')!.port, 3478);
    });

    test('format salah ditolak', () {
      expect(IceUrl.parse('http://x'), isNull);
      expect(IceUrl.parse('stun:'), isNull);
      expect(IceUrl.parse('stun:host:99999'), isNull);
      expect(IceUrl.parse('turn:host?transport=sctp'), isNull);
    });
  });

  group('NetworkDraft', () {
    NetworkDraft draft({
      TransportMode mode = TransportMode.auto,
      List<IceServerConfig> servers = const [],
      int budget = 25000,
      int streams = 9,
      bool relayHub = false,
      int leaves = 8,
    }) =>
        NetworkDraft(
          transportMode: mode,
          iceServers: servers,
          defaultProfile: QualityProfile.medium,
          budgetKbps: budget,
          maxStreams: streams,
          relayHubEnabled: relayHub,
          maxRelayLeaves: leaves,
        );

    test('default LAN tanpa ICE server valid', () {
      expect(draft().validate(), isEmpty);
      expect(draft().needsTurnWarning, isFalse);
    });

    test('tcp_only / relay_only tanpa TURN memberi peringatan', () {
      expect(draft(mode: TransportMode.tcpOnly).needsTurnWarning, isTrue);
      expect(draft(mode: TransportMode.relayOnly).needsTurnWarning, isTrue);
      final withTurn = draft(mode: TransportMode.relayOnly, servers: const [
        IceServerConfig(urls: ['turn:10.0.0.1:3478'], username: 'u', credential: 'p'),
      ]);
      expect(withTurn.needsTurnWarning, isFalse);
    });

    test('TURN tanpa kredensial, URL salah, dan batas angka ditolak', () {
      final errors = draft(
        servers: const [
          IceServerConfig(urls: ['turn:10.0.0.1']),
          IceServerConfig(urls: ['ftp://salah']),
        ],
        budget: 1000,
        streams: 40,
      ).validate();
      expect(errors.length, 4);
    });

    test('batas leaf relay divalidasi terpisah dari maxStreams', () {
      expect(draft().validate(), isEmpty);
      expect(draft(leaves: 0).validate(), hasLength(1));
      expect(draft(leaves: 26).validate(), hasLength(1));
      expect(draft(leaves: 25).validate(), isEmpty);
    });
  });

  group('NetworkSettingsService', () {
    test('save menyimpan ke config, draf tidak valid ditolak', () async {
      final (c, _) = await testContainer();
      addTearDown(c.dispose);
      final service = c.read(networkSettingsServiceProvider);
      final d = NetworkDraft.fromConfig(c.read(configValueProvider))
          .copyWith(transportMode: TransportMode.udpOnly, budgetKbps: 40000);
      await service.save(d);
      expect(c.read(configValueProvider).transportMode, TransportMode.udpOnly);
      expect(c.read(configValueProvider).budgetKbps, 40000);

      expect(() => service.save(d.copyWith(maxStreams: 0)), throwsArgumentError);
    });
  });

  group('IceServerProbe', () {
    test('STUN binding request dan response', () {
      final tx = Uint8List.fromList(List<int>.generate(12, (i) => i));
      final req = IceServerProbe.buildBindingRequest(tx);
      expect(req.length, 20);
      expect(req[0], 0x00);
      expect(req[1], 0x01);

      final resp = Uint8List.fromList(req)..[1] = 0x01..[0] = 0x01;
      expect(IceServerProbe.isBindingSuccess(resp, tx), isTrue);
      expect(IceServerProbe.isBindingSuccess(req, tx), isFalse);
    });

    test('server STUN lokal palsu menjawab', () async {
      final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((e) {
        if (e != RawSocketEvent.read) return;
        final dg = server.receive();
        if (dg == null) return;
        final resp = Uint8List.fromList(dg.data)..[0] = 0x01..[1] = 0x01;
        server.send(resp, dg.address, dg.port);
      });

      final r = await const IceServerProbe()
          .probe('stun:127.0.0.1:${server.port}');
      expect(r.ok, isTrue, reason: r.message);
      expect(r.rttMs, isNotNull);
    });

    test('server tidak menjawab → timeout', () async {
      final silent = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(silent.close);
      final r = await const IceServerProbe(timeout: Duration(milliseconds: 300))
          .probe('stun:127.0.0.1:${silent.port}');
      expect(r.ok, isFalse);
    });

    test('TCP terbuka dan tertutup', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((s) => s.destroy());
      final ok = await const IceServerProbe()
          .probe('turn:127.0.0.1:${server.port}?transport=tcp');
      expect(ok.ok, isTrue);

      final port = server.port;
      await server.close();
      final closed = await const IceServerProbe(timeout: Duration(milliseconds: 500))
          .probe('turn:127.0.0.1:$port?transport=tcp');
      expect(closed.ok, isFalse);
    });
  });
}
