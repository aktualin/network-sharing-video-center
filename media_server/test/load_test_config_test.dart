import 'package:flutter_test/flutter_test.dart';

import '../tool/load_test_config.dart';

void main() {
  group('LoadTestOptions.parse', () {
    test('default saat tanpa argumen', () {
      final opts = LoadTestOptions.parse(const []);
      expect(opts, isNotNull);
      expect(opts!.clients, 100);
      expect(opts.nodes, 0);
      expect(opts.mode, LoadTestMode.all);
      expect(opts.portBase, 47200);
      expect(opts.pin, '1234');
      expect(opts.keep, isFalse);
    });

    test('membaca semua opsi', () {
      final opts = LoadTestOptions.parse(const [
        '--clients',
        '40',
        '--nodes',
        '3',
        '--mode',
        'tree',
        '--binary',
        '/tmp/server',
        '--port-base',
        '48000',
        '--pin',
        '4321',
        '--out',
        'build/out',
        '--kill-nodes',
        '2',
        '--outage-s',
        '7',
        '--measure-s',
        '15',
        '--timeout-s',
        '60',
        '--keep',
      ]);
      expect(opts, isNotNull);
      expect(opts!.clients, 40);
      expect(opts.nodes, 3);
      expect(opts.mode, LoadTestMode.tree);
      expect(opts.binary, '/tmp/server');
      expect(opts.portBase, 48000);
      expect(opts.pin, '4321');
      expect(opts.outDir, 'build/out');
      expect(opts.killNodes, 2);
      expect(opts.outageSeconds, 7);
      expect(opts.measureSeconds, const Duration(seconds: 15));
      expect(opts.timeout, const Duration(seconds: 60));
      expect(opts.keep, isTrue);
    });

    test('--help mengembalikan null', () {
      expect(LoadTestOptions.parse(const ['--help']), isNull);
      expect(LoadTestOptions.parse(const ['-h']), isNull);
    });

    test('opsi tak dikenal melempar FormatException', () {
      expect(
        () => LoadTestOptions.parse(const ['--tidak-ada']),
        throwsA(isA<FormatException>()),
      );
    });

    test('nilai angka tak valid melempar FormatException', () {
      expect(
        () => LoadTestOptions.parse(const ['--clients', 'banyak']),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => LoadTestOptions.parse(const ['--clients']),
        throwsA(isA<FormatException>()),
      );
    });

    test('mode tak dikenal melempar FormatException', () {
      expect(
        () => LoadTestOptions.parse(const ['--mode', 'ngawur']),
        throwsA(isA<FormatException>()),
      );
    });

    test('nilai negatif ditolak', () {
      expect(
        () => LoadTestOptions.parse(const ['--clients', '-1']),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => LoadTestOptions.parse(const ['--outage-s', '-5']),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => LoadTestOptions.parse(const ['--timeout-s', '0']),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('serverCount & ports', () {
    test('mode signaling butuh 1 server', () {
      final opts = LoadTestOptions.parse(const ['--mode', 'signaling'])!;
      expect(opts.serverCount, 1);
      expect(opts.ports, [47200]);
    });

    test('mode tree butuh nodes + 1', () {
      final opts = LoadTestOptions.parse(const [
        '--mode',
        'tree',
        '--nodes',
        '4',
      ])!;
      expect(opts.serverCount, 5);
      expect(opts.ports, [47200, 47201, 47202, 47203, 47204]);
    });

    test('mode failover butuh 2', () {
      final opts = LoadTestOptions.parse(const ['--mode', 'failover'])!;
      expect(opts.serverCount, 2);
    });

    test('mode all menggabungkan semua fase', () {
      final opts = LoadTestOptions.parse(const ['--nodes', '2'])!;
      // signaling 1 + tree (nodes + 1 = 3) + failover 2
      expect(opts.serverCount, 6);
    });
  });

  group('ChaosPlan', () {
    LoadTestOptions optsFor({
      int clients = 100,
      int nodes = 8,
      int killNodes = 0,
      int outageSeconds = 0,
    }) => LoadTestOptions.parse([
      '--clients',
      '$clients',
      '--nodes',
      '$nodes',
      '--kill-nodes',
      '$killNodes',
      '--outage-s',
      '$outageSeconds',
    ])!;

    test('tanpa chaos tidak ada korban', () {
      final plan = ChaosPlan.from(optsFor());
      expect(plan.killIndices, isEmpty);
      expect(plan.outageIndices, isEmpty);
    });

    test('node yang dibunuh tersebar, bukan selalu yang awal', () {
      final plan = ChaosPlan.from(optsFor(nodes: 8, killNodes: 3));
      expect(plan.killIndices.length, 3);
      expect(plan.killIndices.first, greaterThan(0));
      expect(plan.killIndices.last, lessThan(8));
      expect(plan.killIndices.toSet().length, 3);
    });

    test('kill lebih banyak dari node dibatasi', () {
      final plan = ChaosPlan.from(optsFor(nodes: 4, killNodes: 10));
      expect(plan.killIndices.length, lessThanOrEqualTo(4));
      for (final i in plan.killIndices) {
        expect(i, inInclusiveRange(0, 3));
      }
    });

    test('outage menutup 10 persen klien', () {
      final plan = ChaosPlan.from(optsFor(clients: 100, outageSeconds: 10));
      expect(plan.outageIndices.length, 10);
      for (final i in plan.outageIndices) {
        expect(i, inInclusiveRange(0, 99));
      }
    });

    test('outage pada sedikit klien tetap minimal satu', () {
      final plan = ChaosPlan.from(optsFor(clients: 5, outageSeconds: 10));
      expect(plan.outageIndices.length, 1);
    });

    test('tanpa klien tidak ada outage', () {
      final plan = ChaosPlan.from(optsFor(clients: 0, outageSeconds: 10));
      expect(plan.outageIndices, isEmpty);
    });
  });

  group('percentile', () {
    test('daftar kosong memberi -1', () {
      expect(loadTestPercentile(const [], 95), -1);
      expect(loadTestPercentiles(const [])['max'], -1);
    });

    test('satu elemen', () {
      expect(loadTestPercentile(const [7], 95), 7);
    });

    test('interpolasi linear', () {
      final data = [1, 2, 3, 4];
      expect(loadTestPercentile(data, 50), 3);
      expect(loadTestPercentile(data, 0), 1);
      expect(loadTestPercentile(data, 100), 4);
    });

    test('ringkasan berisi p50/p95/p99/maks', () {
      final data = List<int>.generate(100, (i) => i + 1);
      final summary = loadTestPercentiles(data);
      expect(summary['p50'], 51);
      expect(summary['p95'], 95);
      expect(summary['p99'], 99);
      expect(summary['max'], 100);
    });
  });
}
