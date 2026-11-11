import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/signaling/connection_state.dart';
import 'package:nsvc_shared/nsvc_shared.dart';

/// ConnectionManager palsu: mencatat target, tidak melakukan I/O.
class _FakeConnectionManager extends ConnectionManager {
  _FakeConnectionManager(this.phase);

  final ConnectionPhase phase;

  /// Target yang diminta `connectMany`.
  final List<List<ServerTarget>> batches = [];

  @override
  ConnectionManagerState build() {
    ref.keepAlive();
    return const ConnectionManagerState();
  }

  @override
  Future<ConnectionPhase> connectAndAwait({
    required String host,
    required int port,
    required String pin,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    return phase;
  }

  @override
  Future<BatchConnectResult> connectMany(
    List<ServerTarget> targets, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    batches.add(targets);
    final connected = <int>[];
    final failed = <int>[];
    for (var i = 0; i < targets.length; i++) {
      if (phase == ConnectionPhase.connected) {
        connected.add(i);
      } else {
        failed.add(i);
      }
    }
    return BatchConnectResult(targets, connected, failed);
  }
}

ProviderContainer _container(ConnectionManager mgr) => ProviderContainer(
  overrides: [
    sessionStoreProvider.overrideWithValue(
      SessionStore(MemorySessionBackend()),
    ),
    deviceIdProvider.overrideWith((ref) async => 'test-device'),
    connectionManagerProvider.overrideWith(() => mgr),
  ],
);

void main() {
  group('ServerTarget', () {
    test('serverId dibentuk dari host dan port', () {
      const t = ServerTarget(host: '10.0.0.5', port: 45678);
      expect(t.serverId, '10.0.0.5:45678');
    });

    test('dua target dengan host:port sama dianggap sama', () {
      const a = ServerTarget(host: '1.2.3.4', port: 1);
      const b = ServerTarget(host: '1.2.3.4', port: 1);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });
  });

  group('BatchConnectResult', () {
    test('allConnected hanya bila tidak ada yang gagal', () {
      const ok = BatchConnectResult([], [0, 1], []);
      expect(ok.allConnected, true);
      const bad = BatchConnectResult([], [0], [1]);
      expect(bad.allConnected, false);
    });
  });

  group('ConnectionManager.connectMany', () {
    test('target kosong → hasil kosong, tidak ada koneksi dicoba', () async {
      final mgr = _FakeConnectionManager(ConnectionPhase.connected);
      final c = _container(mgr);
      addTearDown(c.dispose);

      final result = await c
          .read(connectionManagerProvider.notifier)
          .connectMany(const []);
      expect(result.total, 0);
      expect(result.connected, isEmpty);
      expect(result.failed, isEmpty);
    });

    test('semua target diteruskan apa adanya (urutan & PIN)', () async {
      final mgr = _FakeConnectionManager(ConnectionPhase.connected);
      final c = _container(mgr);
      addTearDown(c.dispose);

      const targets = [
        ServerTarget(host: '10.0.0.1', port: 45678),
        ServerTarget(host: '10.0.0.2', port: 45678, pin: '1234'),
        ServerTarget(host: '10.0.0.3', port: 9999),
      ];
      final result = await c
          .read(connectionManagerProvider.notifier)
          .connectMany(targets);

      expect(result.total, 3);
      expect(result.connected.length, 3);
      expect(result.failed, isEmpty);
      expect(mgr.batches.single, targets);
      expect(mgr.batches.single[1].pin, '1234');
    });

    test('server yang menolak dilaporkan sebagai gagal', () async {
      final mgr = _FakeConnectionManager(ConnectionPhase.failed);
      final c = _container(mgr);
      addTearDown(c.dispose);

      final result = await c
          .read(connectionManagerProvider.notifier)
          .connectMany(const [
            ServerTarget(host: '10.0.0.1', port: 1),
            ServerTarget(host: '10.0.0.2', port: 2),
          ]);
      expect(result.connected, isEmpty);
      expect(result.failed.length, 2);
      expect(result.allConnected, false);
    });
  });

  group('ConnectionManagerState.lastBroadcast', () {
    test('default kosong dan bisa diganti via copyWith', () {
      const empty = ConnectionManagerState();
      expect(empty.lastBroadcast.targets, 0);

      final updated = empty.copyWith(
        lastBroadcast: const BroadcastReport(targets: 4, sent: 4),
      );
      expect(updated.lastBroadcast.targets, 4);
    });
  });
}
