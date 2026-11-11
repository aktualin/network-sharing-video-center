import 'package:nsvc_shared/nsvc_shared.dart';

/// Satu node di tree relay (hub, sub-relay, atau leaf).
///
/// Node **tidak** membuka koneksi ke node lain; semua sinyal lewat HP. Karena
/// itu setiap anak membawa [childOwners]: `deviceId` HP yang meneruskan
/// `relay_offer` / `relay_ice` dari node ini ke anak tersebut.
class TopologyNode {
  const TopologyNode({
    required this.id,
    required this.parentId,
    required this.childIds,
    required this.childOwners,
    required this.tier,
    required this.role,
  });

  /// `host:port` PC ini seperti yang dikenal HP.
  final String id;

  /// Induk node; null hanya untuk hub.
  final String? parentId;

  /// Anak yang dilayani node ini (urut, ≤ `fanOutMax`).
  final List<String> childIds;

  /// anak → `deviceId` HP penerus sinyal (hanya untuk anak yang ada).
  final Map<String, String> childOwners;

  /// 0 = hub, 1 = anak hub, dst.
  final int tier;

  final RelayRole role;

  bool get isHub => role == RelayRole.hub;
  bool get isSubRelay => role == RelayRole.subRelay;
  bool get isLeaf => role == RelayRole.leaf;

  /// `true` bila node ini menerima stream dari induk (semua selain hub).
  bool get hasParent => parentId != null;

  @override
  String toString() =>
      'TopologyNode($id, tier $tier, ${role.wire}, '
      'parent: ${parentId ?? '-'}, children: ${childIds.length})';
}

/// Hasil [buildRelayTopology]: seluruh tree + peran tiap node.
class RelayTopology {
  const RelayTopology({
    required this.hubId,
    required this.fanOutMax,
    required this.nodes,
    required this.unassigned,
    required this.ownerByNode,
  });

  final String hubId;
  final int fanOutMax;

  /// Semua node termasuk hub (`nodes[hubId]` selalu ada).
  final Map<String, TopologyNode> nodes;

  /// PC yang tidak bisa dijangkau karena kapasitas fan-out habis.
  ///
  /// Normalnya kosong: setiap kandidat dilaporkan sebuah HP yang juga
  /// terhubung ke hub, jadi ia minimal bisa menjadi anak hub.
  final List<String> unassigned;

  /// node → `deviceId` HP yang meneruskan penugasan ke node itu.
  ///
  /// Hub mengirim `topology_update` per node lewat HP ini; tanpa peta ini hub
  /// tidak tahu koneksi mana yang harus dipakai.
  final Map<String, String> ownerByNode;

  TopologyNode get hub => nodes[hubId]!;

  /// Jumlah PC (tanpa hub).
  int get pcCount => nodes.length - 1;

  /// Kedalaman tree = tier maksimum (hub = 0).
  int get depth => nodes.values.fold(0, (d, n) => n.tier > d ? n.tier : d);

  bool get isComplete => unassigned.isEmpty;

  TopologyNode? nodeOf(String id) => nodes[id];

  List<String> childrenOf(String id) => nodes[id]?.childIds ?? const [];

  String? parentOf(String id) => nodes[id]?.parentId;

  /// Node terurut: tier lalu id — deterministik untuk UI dan test.
  List<TopologyNode> get ordered {
    final list = nodes.values.toList()
      ..sort((a, b) {
        final t = a.tier.compareTo(b.tier);
        return t != 0 ? t : a.id.compareTo(b.id);
      });
    return list;
  }

  /// Angka ringkas untuk log/UI.
  String get summary =>
      '$pcCount PC, kedalaman $depth, fan-out maks $fanOutMax';

  @override
  String toString() =>
      'RelayTopology(hub: $hubId, $summary'
      '${unassigned.isEmpty ? '' : ', tak terjangkau: ${unassigned.length}'})';
}

/// Laporan satu HP: PC yang terhubung ke HP itu, selain hub.
class TopologyReport {
  const TopologyReport({required this.phoneId, required this.pcIds});

  /// `deviceId` HP pelapor (stabil selama sesi).
  final String phoneId;

  /// `host:port` PC yang dijangkau HP ini (boleh termasuk hub; dibuang).
  final List<String> pcIds;
}

/// Bangun tree relay dari laporan HP.
///
/// Model konektivitas: HP adalah satu-satunya jalur sinyal, jadi edge
/// `hub ↔ PC` ada bila ada HP yang melaporkan PC itu, dan edge `PC A ↔ PC B`
/// ada bila satu HP melaporkan keduanya. Tree dibangun dengan BFS dari hub
/// (kedalaman minimal) dan tiap node menerima paling banyak [fanOutMax] anak.
///
/// Fungsi murni: tidak menyentuh WebRTC, config, atau Riverpod — supaya
/// bentuk tree untuk 100 PC bisa diuji tanpa jaringan.
RelayTopology buildRelayTopology({
  required String hubId,
  required Iterable<TopologyReport> reports,
  int fanOutMax = 20,
}) {
  if (hubId.isEmpty) {
    throw ArgumentError.value(hubId, 'hubId', 'tidak boleh kosong');
  }
  final limit = fanOutMax < 1 ? 1 : fanOutMax;

  // 1. Normalisasi laporan: buang hub, kosong, duplikat; urutkan.
  final byPhone = <String, List<String>>{};
  for (final report in reports) {
    final ids = <String>{
      for (final id in report.pcIds)
        if (id.isNotEmpty && id != hubId) id,
    }.toList()..sort();
    byPhone[report.phoneId] = ids;
  }

  // 2. Adjacency + HP penerus untuk tiap edge.
  final adjacency = <String, Set<String>>{hubId: <String>{}};
  final ownerOf = <String, String>{}; // PC → HP yang melaporkannya (terkecil)
  final coReported = <String, Map<String, String>>{}; // A → B → HP

  void connect(String a, String b, String via) {
    (adjacency[a] ??= <String>{}).add(b);
    (adjacency[b] ??= <String>{}).add(a);
    final viaByPeer = (coReported[a] ??= <String, String>{});
    final existing = viaByPeer[b];
    if (existing == null || via.compareTo(existing) < 0) viaByPeer[b] = via;
    final back = (coReported[b] ??= <String, String>{});
    final existingBack = back[a];
    if (existingBack == null || via.compareTo(existingBack) < 0) {
      back[a] = via;
    }
  }

  for (final phone in byPhone.keys.toList()..sort()) {
    final ids = byPhone[phone]!;
    for (final pc in ids) {
      ownerOf.putIfAbsent(pc, () => phone);
      connect(hubId, pc, phone);
    }
    for (var i = 0; i < ids.length; i++) {
      for (var j = i + 1; j < ids.length; j++) {
        connect(ids[i], ids[j], phone);
      }
    }
  }

  // 3. BFS deterministik.
  final visited = <String>{hubId};
  final parent = <String, String?>{hubId: null};
  final tier = <String, int>{hubId: 0};
  final children = <String, List<String>>{hubId: []};
  final childOwners = <String, Map<String, String>>{hubId: {}};
  final unassigned = <String>[];

  final queue = <String>[hubId];
  var head = 0;
  while (head < queue.length) {
    final current = queue[head++];
    final peers =
        (adjacency[current] ?? const <String>{})
            .where((id) => !visited.contains(id))
            .toList()
          ..sort();
    final ownChildren = children[current]!;
    final ownOwners = childOwners[current]!;
    for (final child in peers) {
      if (ownChildren.length >= limit) break;
      visited.add(child);
      parent[child] = current;
      tier[child] = tier[current]! + 1;
      ownChildren.add(child);
      final via = current == hubId
          ? ownerOf[child]
          : coReported[current]?[child];
      if (via != null) ownOwners[child] = via;
      children[child] = [];
      childOwners[child] = {};
      queue.add(child);
    }
  }

  // Kandidat yang tak terjangkau: kapasitas fan-out habis sebelum sampai.
  final known = <String>{for (final ids in byPhone.values) ...ids}.toList()
    ..sort();
  for (final id in known) {
    if (!visited.contains(id)) unassigned.add(id);
  }

  // 4. Bentuk node.
  final nodes = <String, TopologyNode>{};
  for (final id in visited) {
    final kids = List<String>.unmodifiable(children[id] ?? const <String>[]);
    nodes[id] = TopologyNode(
      id: id,
      parentId: parent[id],
      childIds: kids,
      childOwners: Map<String, String>.unmodifiable(
        childOwners[id] ?? const <String, String>{},
      ),
      tier: tier[id]!,
      role: id == hubId
          ? RelayRole.hub
          : kids.isEmpty
          ? RelayRole.leaf
          : RelayRole.subRelay,
    );
  }

  return RelayTopology(
    hubId: hubId,
    fanOutMax: limit,
    nodes: Map<String, TopologyNode>.unmodifiable(nodes),
    unassigned: List<String>.unmodifiable(unassigned),
    ownerByNode: Map<String, String>.unmodifiable(ownerOf),
  );
}
