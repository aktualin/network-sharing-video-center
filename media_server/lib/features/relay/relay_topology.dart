import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import 'topology_builder.dart';

/// Penugasan tree relay untuk **PC ini** (dikirim hub lewat HP).
class RelayTopologyState {
  const RelayTopologyState({this.hubId, this.self, this.revision = 0});

  /// Hub yang memberi penugasan.
  final String? hubId;

  /// Node PC ini di tree; null berarti belum ada penugasan (mesh / leaf
  /// pasif yang belum menerima `topology_update` beralamat).
  final TopologyNode? self;

  /// Naik setiap penugasan berubah — dipakai test & UI untuk membedakan
  /// penugasan yang sama yang dikirim ulang.
  final int revision;

  bool get hasAssignment => self != null;

  RelayRole get role => self?.role ?? RelayRole.none;

  bool get isSubRelay => role == RelayRole.subRelay;

  bool get isLeaf => role == RelayRole.leaf;

  String? get parentId => self?.parentId;

  int get tier => self?.tier ?? 0;

  List<String> get childIds => self?.childIds ?? const [];

  Map<String, String> get childOwners => self?.childOwners ?? const {};

  static const empty = RelayTopologyState();

  @override
  String toString() => hasAssignment
      ? 'RelayTopologyState(hub: $hubId, ${self!}, rev: $revision)'
      : 'RelayTopologyState(rev: $revision)';
}

/// Baca penugasan dari `topology_update` beralamat (hub → satu node).
///
/// Mengembalikan null bila pesan bukan penugasan yang lengkap/konsisten:
/// - `role` harus `sub_relay` atau `leaf`,
/// - `to`, `hubId`, `parentId`, dan `tier > 0` wajib ada,
/// - anak harus ≤ `fanOutMax`,
/// - `sub_relay` wajib punya anak dan `leaf` tidak boleh punya anak,
/// - setiap anak wajib punya HP penerus di `childOwners`.
///
/// Fungsi murni supaya validasi bisa diuji tanpa Riverpod.
TopologyNode? topologyNodeFromMessage(SignalMessage msg) {
  final role = RelayRole.fromWire(msg.str('role'));
  if (role != RelayRole.subRelay && role != RelayRole.leaf) return null;

  final id = msg.str('to');
  final hubId = msg.str('hubId');
  final parentId = msg.str('parentId');
  final tier = msg.integer('tier');
  final fanOutMax = msg.integer('fanOutMax');
  if (id == null || id.isEmpty) return null;
  if (hubId == null || hubId.isEmpty) return null;
  if (parentId == null || parentId.isEmpty) return null;
  if (tier == null || tier < 1) return null;
  if (fanOutMax == null || fanOutMax < 1) return null;

  final childIds = (msg.payload['childIds'] as List?)
      ?.whereType<String>()
      .where((e) => e.isNotEmpty)
      .toList();
  if (childIds == null) return null;
  if (childIds.length > fanOutMax) return null;
  if (role == RelayRole.subRelay && childIds.isEmpty) return null;
  if (role == RelayRole.leaf && childIds.isNotEmpty) return null;

  final childOwners = <String, String>{};
  final rawOwners = msg.payload['childOwners'];
  if (rawOwners is Map) {
    for (final entry in rawOwners.entries) {
      if (entry.key is String && entry.value is String) {
        childOwners[entry.key as String] = entry.value as String;
      }
    }
  }
  if (childIds.any((child) => !childOwners.containsKey(child))) return null;

  return TopologyNode(
    id: id,
    parentId: parentId,
    childIds: List<String>.unmodifiable(childIds),
    childOwners: Map<String, String>.unmodifiable(childOwners),
    tier: tier,
    role: role,
  );
}

/// Menyimpan penugasan tree untuk PC ini.
///
/// Hub **tidak** memakai ini untuk dirinya sendiri: hub menghitung tree
/// lengkap di `RelayManager`. Provider ini dipakai sub-relay/leaf dan UI.
class RelayTopologyController extends Notifier<RelayTopologyState> {
  @override
  RelayTopologyState build() => RelayTopologyState.empty;

  AppLogger get _log => ref.read(loggerProvider.notifier);

  /// Terapkan hasil [topologyNodeFromMessage]. Mengembalikan false bila
  /// pesan bukan penugasan yang sah untuk PC ini.
  bool applyMessage(SignalMessage msg) {
    final hubId = msg.str('hubId');
    final node = topologyNodeFromMessage(msg);
    if (node == null || hubId == null) {
      _log.warn(
        LogSource.webrtc,
        'topology_update beralamat tidak sah — dibuang '
        '(to: ${msg.str('to') ?? '-'}, role: ${msg.str('role') ?? '-'})',
      );
      return false;
    }
    applyNode(hubId: hubId, node: node);
    return true;
  }

  /// Simpan penugasan [node] dari [hubId].
  void applyNode({required String hubId, required TopologyNode node}) {
    final current = state.self;
    if (current != null &&
        _sameAssignment(current, node) &&
        state.hubId == hubId) {
      return;
    }
    state = RelayTopologyState(
      hubId: hubId,
      self: node,
      revision: state.revision + 1,
    );
    _log.info(
      LogSource.webrtc,
      'topologi diterapkan dari $hubId: ${node.role.wire} tier ${node.tier}, '
      'induk ${node.parentId}, ${node.childIds.length} anak',
    );
  }

  /// Hapus penugasan (hub dimatikan / kembali ke mesh).
  void clear() {
    if (!state.hasAssignment) return;
    state = RelayTopologyState(revision: state.revision + 1);
    _log.info(LogSource.webrtc, 'penugasan topologi dihapus');
  }

  static bool _sameAssignment(TopologyNode a, TopologyNode b) {
    if (a.parentId != b.parentId ||
        a.role != b.role ||
        a.tier != b.tier ||
        a.childIds.length != b.childIds.length) {
      return false;
    }
    for (var i = 0; i < a.childIds.length; i++) {
      if (a.childIds[i] != b.childIds[i]) return false;
    }
    for (final entry in a.childOwners.entries) {
      if (b.childOwners[entry.key] != entry.value) return false;
    }
    return true;
  }
}

final relayTopologyProvider =
    NotifierProvider<RelayTopologyController, RelayTopologyState>(
      RelayTopologyController.new,
    );
