import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/features/discovery/discovered_server.dart';
import 'package:nsd/nsd.dart' as nsd;

void main() {
  group('DiscoveredServer', () {
    test('fromManual menerima host saja', () {
      final s = DiscoveredServer.fromManual('192.168.1.10');
      expect(s, isNotNull);
      expect(s!.host, '192.168.1.10');
      expect(s.port, kDefaultPort);
      expect(s.wsUrl, 'ws://192.168.1.10:$kDefaultPort/ws');
    });

    test('fromManual menerima host:port', () {
      final s = DiscoveredServer.fromManual(' 10.0.0.5:9090 ');
      expect(s!.host, '10.0.0.5');
      expect(s.port, 9090);
    });

    test('fromManual menolak input kosong atau tidak valid', () {
      expect(DiscoveredServer.fromManual(''), isNull);
      expect(DiscoveredServer.fromManual('   '), isNull);
    });

    test('fromService membaca host, port, dan TXT ver', () {
      final service = nsd.Service(
        name: 'Studio PC',
        type: '_mediaserver._tcp',
        host: '192.168.1.20',
        port: 8080,
        txt: {'ver': utf8.encode('1')},
      );
      final s = DiscoveredServer.fromService(service);
      expect(s, isNotNull);
      expect(s!.host, '192.168.1.20');
      expect(s.port, 8080);
      expect(s.name, 'Studio PC');
      expect(s.version, '1');
    });

    test('fromService menolak service tanpa host atau port', () {
      expect(DiscoveredServer.fromService(const nsd.Service(name: 'x')), isNull);
      expect(
        DiscoveredServer.fromService(const nsd.Service(name: 'x', host: 'h')),
        isNull,
      );
    });

    test('perbandingan memakai host dan port', () {
      final a = DiscoveredServer.fromManual('1.2.3.4:8080')!;
      final b = DiscoveredServer.fromManual('1.2.3.4:8080')!;
      final c = DiscoveredServer.fromManual('1.2.3.4:9000')!;
      expect(a, b);
      expect(a, isNot(c));
    });
  });
}
