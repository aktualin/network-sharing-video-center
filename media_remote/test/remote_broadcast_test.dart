import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/signaling/remote_broadcast.dart';
import 'package:nsvc_shared/nsvc_shared.dart';

/// Manager palsu tanpa koneksi aktif.
class _FakeManager extends ConnectionManager {
  @override
  ConnectionManagerState build() {
    ref.keepAlive();
    return const ConnectionManagerState();
  }
}

/// Uji antrean broadcast di sisi HP (Stage 6).
void main() {
  test('tanpa koneksi aktif → laporan kosong', () async {
    final mgr = _FakeManager();
    final d = RemoteBroadcastDispatcher(mgr);
    final report = await d.broadcast(SignalMessage.stageCommand(command: 'x'));
    expect(report.targets, 0);
    expect(report.sent, 0);
    expect(report.allOk, true);
  });

  test('limiter HP memakai laju yang diminta (tanpa error)', () {
    final d = RemoteBroadcastDispatcher(_FakeManager(), maxPerSecond: 10);
    expect(d.pendingCount, 0);
    expect(d.maxPerSecond, 10);
  });

  group('ConnectionManager.broadcast', () {
    test('menyimpan laporan broadcast terakhir di state', () async {
      final container = ProviderContainer(
        overrides: [
          sessionStoreProvider.overrideWithValue(
            SessionStore(MemorySessionBackend()),
          ),
          deviceIdProvider.overrideWith((ref) async => 'hp-uji'),
          connectionManagerProvider.overrideWith(() => _FakeManager()),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(connectionManagerProvider.notifier)
          .broadcastAndReport(SignalMessage.stageCommand(command: 'x'));

      final state = container.read(connectionManagerProvider);
      expect(state.lastBroadcast.targets, 0);
    });
  });
}
