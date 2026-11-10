import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/signaling/connection_state.dart';

/// Container Riverpod minimal untuk test tanpa Flutter.
ProviderContainer _container() => ProviderContainer(
      overrides: [
        sessionStoreProvider
            .overrideWithValue(SessionStore(MemorySessionBackend())),
        deviceIdProvider.overrideWith((ref) async => 'test-device'),
      ],
    );

void main() {
  group('ConnectionManagerState', () {
    test('connectedCount menghitung koneksi bertipe connected', () {
      const state = ConnectionManagerState(
        connections: {
          'a:1': SignalingStatus(phase: ConnectionPhase.connected),
          'b:2': SignalingStatus(phase: ConnectionPhase.connecting),
          'c:3': SignalingStatus(phase: ConnectionPhase.connected),
        },
      );
      expect(state.connectedCount, 2);
      expect(state.hasConnected, true);
      expect(state.hasActive, true);
    });

    test('primary mengembalikan koneksi pertama atau null', () {
      const empty = ConnectionManagerState();
      expect(empty.primary, isNull);

      const withOne = ConnectionManagerState(
        connections: {'a:1': SignalingStatus(phase: ConnectionPhase.connected)},
      );
      expect(withOne.primary?.phase, ConnectionPhase.connected);
    });

    test('hasActive true jika ada reconnecting', () {
      const state = ConnectionManagerState(
        connections: {
          'a:1': SignalingStatus(phase: ConnectionPhase.reconnecting),
        },
      );
      expect(state.hasActive, true);
      expect(state.hasConnected, false);
    });

    test('copyWith mengganti field yang diberikan', () {
      const original = ConnectionManagerState(
        connections: {'a:1': SignalingStatus()},
      );
      final updated = original.copyWith(connections: {
        'b:2': SignalingStatus(phase: ConnectionPhase.connected),
      });
      expect(updated.connections.containsKey('b:2'), true);
      expect(updated.connections.containsKey('a:1'), false);
    });
  });

  group('ConnectionManager — operasi state', () {
    test('build() mengembalikan state kosong', () {
      final c = _container();
      addTearDown(c.dispose);

      final mgr = c.read(connectionManagerProvider);
      expect(mgr.connections, isEmpty);
      expect(mgr.configs, isEmpty);
      expect(mgr.hasConnected, false);
    });

    test('disconnectAll() mengosongkan state tanpa error', () async {
      final c = _container();
      addTearDown(c.dispose);

      // Tidak ada koneksi aktif, tapi disconnectAll tidak boleh crash.
      await c.read(connectionManagerProvider.notifier).disconnectAll();
      expect(c.read(connectionManagerProvider).connections, isEmpty);
    });

    test('broadcast tidak crash saat tidak ada koneksi', () {
      final c = _container();
      addTearDown(c.dispose);

      expect(
        () => c.read(connectionManagerProvider.notifier).broadcast(
              SignalMessage(
                type: MessageType.ping,
                payload: {},
              ),
            ),
        returnsNormally,
      );
    });

    test('sendTo mengembalikan false untuk serverId tidak dikenal', () {
      final c = _container();
      addTearDown(c.dispose);

      final sent = c.read(connectionManagerProvider.notifier).sendTo(
            'unknown:9999',
            SignalMessage(type: MessageType.ping, payload: {}),
          );
      expect(sent, false);
    });

    test('connection() mengembalikan null untuk serverId tidak dikenal', () {
      final c = _container();
      addTearDown(c.dispose);

      final conn =
          c.read(connectionManagerProvider.notifier).connection('no:1');
      expect(conn, isNull);
    });
  });
}
