import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/relay/relay_topology.dart';
import 'package:media_server/features/relay/topology_builder.dart';

/// Validasi penugasan tree yang diterima PC non-hub dari hub (lewat HP).
void main() {
  const hubId = '10.0.0.1:45678';
  const selfId = '10.0.0.2:45678';
  const childId = '10.0.0.3:45678';
  const phone = 'phone-a';

  SignalMessage subRelay({
    String to = selfId,
    List<String> children = const [childId],
    Map<String, String> owners = const {childId: phone},
    int tier = 1,
  }) => SignalMessage.topologyUpdate(
    hubId: hubId,
    role: RelayRole.subRelay,
    parentId: hubId,
    childIds: children,
    tier: tier,
    fanOutMax: 20,
    from: hubId,
    to: to,
    childOwners: owners,
  );

  SignalMessage leaf({String to = selfId}) => SignalMessage.topologyUpdate(
    hubId: hubId,
    role: RelayRole.leaf,
    parentId: hubId,
    tier: 1,
    fanOutMax: 20,
    from: hubId,
    to: to,
  );

  group('topologyNodeFromMessage', () {
    test('sub-relay lengkap diterima', () {
      final node = topologyNodeFromMessage(subRelay());
      expect(node, isNotNull);
      expect(node!.id, selfId);
      expect(node.parentId, hubId);
      expect(node.role, RelayRole.subRelay);
      expect(node.tier, 1);
      expect(node.childIds, [childId]);
      expect(node.childOwners, {childId: phone});
    });

    test('leaf tanpa anak diterima', () {
      final node = topologyNodeFromMessage(leaf());
      expect(node, isNotNull);
      expect(node!.role, RelayRole.leaf);
      expect(node.childIds, isEmpty);
    });

    test('broadcast hub / laporan kandidat bukan penugasan', () {
      expect(
        topologyNodeFromMessage(
          SignalMessage.topologyUpdate(
            hubId: hubId,
            role: RelayRole.hub,
            childIds: const [selfId],
            tier: 0,
            fanOutMax: 20,
          ),
        ),
        isNull,
      );
      expect(
        topologyNodeFromMessage(
          SignalMessage.topologyUpdate(
            hubId: hubId,
            role: RelayRole.none,
            childIds: const [selfId],
            tier: 1,
            fanOutMax: 20,
          ),
        ),
        isNull,
      );
    });

    test('tanpa to ditolak', () {
      final msg = SignalMessage(
        type: MessageType.topologyUpdate,
        payload: {
          'hubId': hubId,
          'role': RelayRole.leaf.wire,
          'parentId': hubId,
          'childIds': <String>[],
          'tier': 1,
          'fanOutMax': 20,
        },
      );
      expect(topologyNodeFromMessage(msg), isNull);
    });

    test('tanpa parentId ditolak', () {
      final msg = SignalMessage(
        type: MessageType.topologyUpdate,
        payload: {
          'hubId': hubId,
          'role': RelayRole.leaf.wire,
          'childIds': <String>[],
          'tier': 1,
          'fanOutMax': 20,
          'to': selfId,
        },
      );
      expect(topologyNodeFromMessage(msg), isNull);
    });

    test('tier 0 ditolak (hanya hub yang tier 0)', () {
      expect(topologyNodeFromMessage(leaf()..payload['tier'] = 0), isNull);
    });

    test('anak melebihi fanOutMax ditolak', () {
      final msg = SignalMessage(
        type: MessageType.topologyUpdate,
        payload: {
          'hubId': hubId,
          'role': RelayRole.subRelay.wire,
          'parentId': hubId,
          'childIds': [childId],
          'tier': 1,
          'fanOutMax': 1,
          'to': selfId,
          'childOwners': {childId: phone},
        },
      );
      expect(topologyNodeFromMessage(msg), isNotNull);
      msg.payload['childIds'] = [childId, 'extra:1'];
      expect(topologyNodeFromMessage(msg), isNull);
    });

    test('sub-relay tanpa anak ditolak', () {
      expect(topologyNodeFromMessage(subRelay(children: const [])), isNull);
    });

    test('leaf dengan anak ditolak', () {
      final msg = SignalMessage(
        type: MessageType.topologyUpdate,
        payload: {
          'hubId': hubId,
          'role': RelayRole.leaf.wire,
          'parentId': hubId,
          'childIds': [childId],
          'tier': 1,
          'fanOutMax': 20,
          'to': selfId,
          'childOwners': {childId: phone},
        },
      );
      expect(topologyNodeFromMessage(msg), isNull);
    });

    test('anak tanpa HP penerus ditolak', () {
      expect(
        topologyNodeFromMessage(subRelay(owners: const {})),
        isNull,
        reason: 'tanpa childOwners, sub-relay tidak bisa mengirim sinyal',
      );
    });
  });

  group('RelayTopologyController', () {
    test('mulai kosong (mesh)', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final state = c.read(relayTopologyProvider);
      expect(state.hasAssignment, isFalse);
      expect(state.role, RelayRole.none);
      expect(state.childIds, isEmpty);
      expect(state.parentId, isNull);
    });

    test('applyNode menyimpan peran, induk, dan anak', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final node = topologyNodeFromMessage(subRelay())!;
      c
          .read(relayTopologyProvider.notifier)
          .applyNode(hubId: hubId, node: node);

      final state = c.read(relayTopologyProvider);
      expect(state.hasAssignment, isTrue);
      expect(state.hubId, hubId);
      expect(state.isSubRelay, isTrue);
      expect(state.parentId, hubId);
      expect(state.tier, 1);
      expect(state.childIds, [childId]);
      expect(state.childOwners, {childId: phone});
      expect(state.revision, 1);
    });

    test('penugasan identik tidak menaikkan revision', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final notifier = c.read(relayTopologyProvider.notifier);
      final node = topologyNodeFromMessage(subRelay())!;
      notifier.applyNode(hubId: hubId, node: node);
      notifier.applyNode(hubId: hubId, node: node);
      expect(c.read(relayTopologyProvider).revision, 1);
    });

    test('penugasan berubah menaikkan revision', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final notifier = c.read(relayTopologyProvider.notifier);
      notifier.applyNode(
        hubId: hubId,
        node: topologyNodeFromMessage(subRelay())!,
      );
      notifier.applyNode(hubId: hubId, node: topologyNodeFromMessage(leaf())!);
      final state = c.read(relayTopologyProvider);
      expect(state.revision, 2);
      expect(state.isLeaf, isTrue);
      expect(state.childIds, isEmpty);
    });

    test('clear mengembalikan ke mesh', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final notifier = c.read(relayTopologyProvider.notifier);
      notifier.applyNode(hubId: hubId, node: topologyNodeFromMessage(leaf())!);
      notifier.clear();
      expect(c.read(relayTopologyProvider).hasAssignment, isFalse);
      notifier.clear();
      expect(c.read(relayTopologyProvider).revision, 2);
    });

    test('applyMessage menolak pesan tidak sah', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final notifier = c.read(relayTopologyProvider.notifier);
      expect(
        notifier.applyMessage(
          SignalMessage.topologyUpdate(
            hubId: hubId,
            role: RelayRole.hub,
            childIds: const [childId],
            tier: 0,
            fanOutMax: 20,
          ),
        ),
        isFalse,
      );
      expect(c.read(relayTopologyProvider).hasAssignment, isFalse);
      expect(notifier.applyMessage(leaf()), isTrue);
      expect(c.read(relayTopologyProvider).parentId, hubId);
    });
  });

  test('TopologyNode membawa HP penerus per anak', () {
    const node = TopologyNode(
      id: selfId,
      parentId: hubId,
      childIds: [childId],
      childOwners: {childId: phone},
      tier: 1,
      role: RelayRole.subRelay,
    );
    expect(node.hasParent, isTrue);
    expect(node.isSubRelay, isTrue);
    expect(node.isLeaf, isFalse);
    expect(node.toString(), contains(selfId));
  });
}
