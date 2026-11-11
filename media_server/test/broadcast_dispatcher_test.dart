import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/network/broadcast_dispatcher.dart';
import 'package:nsvc_shared/nsvc_shared.dart';

/// Uji antrean broadcast ber-rate-limit (Stage 6).
///
/// Dispatcher sengaja tanpa I/O: target dan fungsi kirim disuntikkan, jadi
/// tes tidak perlu jaringan.
void main() {
  SignalMessage ping() => SignalMessage.stageCommand(command: 'ping');

  test('tanpa target → laporan kosong, tidak ada yang dikirim', () async {
    var sent = 0;
    final d = BroadcastDispatcher(
      ({Role? onlyRole}) => const <String>[],
      send: (id, msg) {
        sent++;
        return true;
      },
    );

    final report = await d.enqueue(ping());
    expect(report.targets, 0);
    expect(report.sent, 0);
    expect(sent, 0);
  });

  test('semua target terkirim dan dilaporkan', () async {
    final targets = List<String>.generate(10, (i) => 'dev-$i');
    final got = <String>[];
    final d = BroadcastDispatcher(
      ({Role? onlyRole}) => targets,
      send: (id, msg) {
        got.add(id);
        return true;
      },
    );

    final report = await d.enqueue(ping());
    expect(report.targets, 10);
    expect(report.sent, 10);
    expect(report.failed, 0);
    expect(report.allOk, true);
    expect(got, targets);
  });

  test('target yang gagal kirim dihitung failed, tidak Rethrow', () async {
    final targets = List<String>.generate(4, (i) => 'dev-$i');
    final d = BroadcastDispatcher(
      ({Role? onlyRole}) => targets,
      send: (id, msg) => id != 'dev-2',
    );

    final report = await d.enqueue(ping());
    expect(report.sent, 3);
    expect(report.failed, 1);
    expect(report.allOk, false);
  });

  test('filter role diteruskan ke pengambilan target', () async {
    Role? seen;
    final d = BroadcastDispatcher(({Role? onlyRole}) {
      seen = onlyRole;
      return const <String>[];
    }, send: (id, msg) => true);

    await d.enqueue(ping(), onlyRole: Role.operator);
    expect(seen, Role.operator);
  });

  test('beberapa pesan diproses berurutan (FIFO)', () async {
    final order = <String>[];
    final d = BroadcastDispatcher(
      ({Role? onlyRole}) => const ['a', 'b'],
      send: (id, msg) {
        order.add(id);
        return true;
      },
    );

    final f1 = d.enqueue(ping());
    final f2 = d.enqueue(ping());
    await Future.wait([f1, f2]);

    expect(order, ['a', 'b', 'a', 'b']);
  });

  test('laju dibatasi: 200 target dengan 50/detik butuh waktu', () async {
    final targets = List<String>.generate(200, (i) => 'dev-$i');
    var count = 0;
    final d = BroadcastDispatcher(
      ({Role? onlyRole}) => targets,
      send: (id, msg) {
        count++;
        return true;
      },
      maxPerSecond: 100,
      batchSize: 25,
    );

    final started = DateTime.now();
    final report = await d.enqueue(ping());
    final elapsed = DateTime.now().difference(started);

    expect(report.sent, 200);
    expect(count, 200);
    // Token bucket 100/detik → 200 pesan butuh ≥ ~1 s (burst 100 pertama
    // gratis, sisanya 100 token → ~1 detik).
    expect(elapsed.inMilliseconds, greaterThanOrEqualTo(700));
  });

  test('timeout → target yang belum terkirim dihitung skipped', () async {
    final targets = List<String>.generate(30, (i) => 'dev-$i');
    final d = BroadcastDispatcher(
      ({Role? onlyRole}) => targets,
      send: (id, msg) => true,
      maxPerSecond: 2,
      batchSize: 1,
    );

    final report = await d.enqueue(
      ping(),
      timeout: const Duration(milliseconds: 200),
    );
    expect(report.targets, 30);
    expect(report.sent + report.failed + report.skipped, 30);
    expect(report.skipped, greaterThan(0));
  });

  test('lastReport menyimpan hasil broadcast terakhir', () async {
    final d = BroadcastDispatcher(
      ({Role? onlyRole}) => const ['a'],
      send: (id, msg) => true,
    );
    await d.enqueue(ping());
    expect(d.lastReport.targets, 1);
    expect(d.lastReport.sent, 1);
  });
}
