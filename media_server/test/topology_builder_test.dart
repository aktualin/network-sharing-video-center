import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/relay/topology_builder.dart';

/// Tree relay murni: bentuk, kedalaman, fan-out, HP penerus, reflow.
///
/// Tidak ada WebRTC di sini — semua keputusan tree diuji sebagai fungsi murni.
void main() {
  const hub = '10.0.0.1:45678';

  List<String> pcs(int n) => [
    for (var i = 1; i <= n; i++) '10.0.0.${i + 1}:45678',
  ];

  RelayTopology build(
    int count, {
    int fanOut = 20,
    String hubId = hub,
    Map<String, List<String>>? reports,
  }) => buildRelayTopology(
    hubId: hubId,
    reports: reports == null
        ? [TopologyReport(phoneId: 'phone-1', pcIds: pcs(count))]
        : [
            for (final e in reports.entries)
              TopologyReport(phoneId: e.key, pcIds: e.value),
          ],
    fanOutMax: fanOut,
  );

  /// Semua invarian tree: satu induk, tier naik 1, tidak ada siklus,
  /// fan-out tidak terlampaui, peran konsisten.
  void expectValidTree(RelayTopology t) {
    expect(t.nodeOf(t.hubId), isNotNull, reason: 'hub wajib ada');
    expect(t.hub.parentId, isNull);
    expect(t.hub.role, RelayRole.hub);
    expect(t.hub.tier, 0);

    for (final node in t.nodes.values) {
      expect(
        node.childIds.length,
        lessThanOrEqualTo(t.fanOutMax),
        reason: '${node.id} melebihi fan-out',
      );
      expect(
        node.childOwners.keys.toSet(),
        node.childIds.toSet(),
        reason: '${node.id}: tiap anak wajib punya HP penerus',
      );
      if (node.isHub) continue;
      final parent = t.nodeOf(node.parentId!);
      expect(parent, isNotNull, reason: '${node.id} tanpa induk');
      expect(parent!.childIds, contains(node.id));
      expect(node.tier, parent.tier + 1);
      expect(
        node.role,
        node.childIds.isEmpty ? RelayRole.leaf : RelayRole.subRelay,
      );

      // Telusuri induk sampai hub; batasi langkah supaya siklus ketahuan.
      var current = node;
      var steps = 0;
      while (!current.isHub) {
        current = t.nodeOf(current.parentId!)!;
        steps++;
        expect(steps, lessThanOrEqualTo(t.nodes.length));
      }
    }
  }

  group('bentuk tree', () {
    test('1 PC: hub + 1 leaf, kedalaman 1', () {
      final t = build(1, fanOut: 20);
      expectValidTree(t);
      expect(t.pcCount, 1);
      expect(t.depth, 1);
      expect(t.hub.childIds, pcs(1));
      expect(t.nodeOf(pcs(1).first)!.role, RelayRole.leaf);
    });

    test('8 PC fan-out 20: semua anak hub, kedalaman 1', () {
      final t = build(8, fanOut: 20);
      expectValidTree(t);
      expect(t.pcCount, 8);
      expect(t.depth, 1);
      expect(t.hub.childIds, pcs(8));
      expect(t.nodes.values.where((n) => n.isLeaf).length, 8);
    });

    test('20 PC fan-out 16: 16 di lapis 1, 4 di lapis 2', () {
      final t = build(20, fanOut: 16);
      expectValidTree(t);
      expect(t.pcCount, 20);
      expect(t.depth, 2);
      expect(t.hub.childIds.length, 16);
      final tier1 = t.nodes.values.where((n) => n.tier == 1).length;
      final tier2 = t.nodes.values.where((n) => n.tier == 2).length;
      expect(tier1, 16);
      expect(tier2, 4);
    });

    test('21 PC fan-out 16: 16 di lapis 1, 5 di lapis 2', () {
      final t = build(21, fanOut: 16);
      expectValidTree(t);
      expect(t.pcCount, 21);
      expect(t.depth, 2);
      expect(t.nodes.values.where((n) => n.tier == 1).length, 16);
      expect(t.nodes.values.where((n) => n.tier == 2).length, 5);
    });

    test('50 PC fan-out 20: kedalaman 2', () {
      final t = build(50, fanOut: 20);
      expectValidTree(t);
      expect(t.pcCount, 50);
      expect(t.depth, 2);
      expect(t.hub.childIds.length, 20);
    });

    test('100 PC: fan-out 16/20/25 semuanya kedalaman 2', () {
      for (final fanOut in [16, 20, 25]) {
        final t = build(100, fanOut: fanOut);
        expectValidTree(t);
        expect(t.pcCount, 100, reason: 'fan-out $fanOut');
        expect(t.depth, 2, reason: 'fan-out $fanOut');
        expect(t.isComplete, isTrue, reason: 'fan-out $fanOut');
      }
    });

    test('100 PC fan-out 4: kedalaman 4 dan semua terjangkau', () {
      final t = build(100, fanOut: 4);
      expectValidTree(t);
      expect(t.pcCount, 100);
      expect(t.depth, 4);
      expect(t.isComplete, isTrue);
    });

    test('fan-out 1 membentuk rantai', () {
      final t = build(5, fanOut: 1);
      expectValidTree(t);
      expect(t.depth, 5);
      expect(t.hub.childIds.length, 1);
    });
  });

  group('determinisme', () {
    test('urutan laporan & id tidak mengubah hasil', () {
      final forward = buildRelayTopology(
        hubId: hub,
        reports: const [
          TopologyReport(phoneId: 'phone-b', pcIds: ['b:1', 'a:1', 'c:1']),
          TopologyReport(phoneId: 'phone-a', pcIds: ['d:1', 'c:1']),
        ],
        fanOutMax: 2,
      );
      final backward = buildRelayTopology(
        hubId: hub,
        reports: const [
          TopologyReport(phoneId: 'phone-a', pcIds: ['c:1', 'd:1', 'd:1']),
          TopologyReport(phoneId: 'phone-b', pcIds: ['c:1', 'a:1', 'b:1']),
        ],
        fanOutMax: 2,
      );
      expect(
        forward.nodes.map((k, v) => MapEntry(k, '${v.parentId}|${v.childIds}')),
        backward.nodes.map(
          (k, v) => MapEntry(k, '${v.parentId}|${v.childIds}'),
        ),
      );
      expect(forward.ownerByNode, backward.ownerByNode);
    });

    test('hub tidak pernah muncul sebagai anak', () {
      final t = buildRelayTopology(
        hubId: hub,
        reports: const [
          TopologyReport(phoneId: 'p', pcIds: [hub, 'a:1']),
        ],
        fanOutMax: 20,
      );
      expect(t.pcCount, 1);
      expect(t.hub.childIds, ['a:1']);
    });
  });

  group('HP penerus sinyal', () {
    const hubId = 'hub:1';
    const a1 = 'a1:1';
    const a2 = 'a2:1';
    const b1 = 'b1:1';
    const b2 = 'b2:1';

    test('hub→anak memakai HP yang melaporkan anak itu', () {
      final t = buildRelayTopology(
        hubId: hubId,
        reports: const [
          TopologyReport(phoneId: 'phone-a', pcIds: [a1, a2]),
          // phone-b menghubungkan a1 dengan b1/b2 → edge a1→b1 sah.
          TopologyReport(phoneId: 'phone-b', pcIds: [a1, b1, b2]),
        ],
        fanOutMax: 2,
      );
      // Dua anak hub yang terkecil: a1 dan a2.
      expect(t.hub.childIds, [a1, a2]);
      expect(t.hub.childOwners, {a1: 'phone-a', a2: 'phone-a'});
      expect(t.nodeOf(b1)!.parentId, a1);
      expect(t.nodeOf(b2)!.parentId, a1);
      // b1/b2 hanya bisa dijangkau lewat phone-b.
      expect(t.nodeOf(a1)!.childOwners, {b1: 'phone-b', b2: 'phone-b'});
    });

    test('edge antar-PC hanya sah bila satu HP melaporkan keduanya', () {
      final t = buildRelayTopology(
        hubId: hubId,
        reports: const [
          TopologyReport(phoneId: 'phone-a', pcIds: [a1]),
          TopologyReport(phoneId: 'phone-b', pcIds: [b1]),
        ],
        fanOutMax: 1,
      );
      // Kapasitas hub hanya 1 → b1 tidak terjangkau (tidak ada HP yang
      // menghubungkan a1 dengan b1).
      expect(t.hub.childIds, [a1]);
      expect(t.unassigned, [b1]);
      expect(t.isComplete, isFalse);
    });

    test('ownerByNode menunjuk HP yang melaporkan tiap node', () {
      final t = buildRelayTopology(
        hubId: hubId,
        reports: const [
          TopologyReport(phoneId: 'phone-a', pcIds: [a1, a2]),
          TopologyReport(phoneId: 'phone-b', pcIds: [b1]),
        ],
        fanOutMax: 20,
      );
      expect(t.ownerByNode[a1], 'phone-a');
      expect(t.ownerByNode[b1], 'phone-b');
      expect(t.ownerByNode.containsKey(hubId), isFalse);
    });

    test('HP terkecil dipilih bila beberapa HP melaporkan PC yang sama', () {
      final t = buildRelayTopology(
        hubId: hubId,
        reports: const [
          TopologyReport(phoneId: 'phone-z', pcIds: [a1]),
          TopologyReport(phoneId: 'phone-a', pcIds: [a1]),
        ],
        fanOutMax: 20,
      );
      expect(t.ownerByNode[a1], 'phone-a');
      expect(t.hub.childOwners[a1], 'phone-a');
    });
  });

  group('reflow', () {
    test('node hilang: subtree dibentuk ulang tanpa node itu', () {
      final first = build(20, fanOut: 16);
      final victim = first.hub.childIds.first;
      final remaining = pcs(20).where((id) => id != victim).toList();

      final next = buildRelayTopology(
        hubId: hub,
        reports: [TopologyReport(phoneId: 'phone-1', pcIds: remaining)],
        fanOutMax: 16,
      );
      expectValidTree(next);
      expect(next.nodeOf(victim), isNull);
      expect(next.pcCount, 19);
      expect(next.depth, 2);
      expect(next.hub.childIds.length, 16);
      expect(next.nodes.values.where((n) => n.tier == 2).length, 3);
    });

    test('node baru masuk langsung mengisi kapasitas yang tersisa', () {
      final before = build(20, fanOut: 16);
      expect(before.depth, 2);
      final after = build(21, fanOut: 16);
      expectValidTree(after);
      expect(after.pcCount, 21);
      expect(after.depth, 2);
      expect(after.nodes.length, before.nodes.length + 1);
    });

    test('semua node hilang: tree tinggal hub', () {
      final t = build(0, fanOut: 20);
      expect(t.pcCount, 0);
      expect(t.depth, 0);
      expect(t.hub.childIds, isEmpty);
    });
  });

  test('hubId kosong ditolak', () {
    expect(
      () => buildRelayTopology(hubId: '', reports: const [], fanOutMax: 20),
      throwsArgumentError,
    );
  });
}
