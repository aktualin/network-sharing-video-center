import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/webrtc/peer_session_manager.dart';
import 'package:media_remote/features/webrtc/rtc_sender.dart';

ProviderContainer _container() => ProviderContainer(
  overrides: [
    sessionStoreProvider.overrideWithValue(
      SessionStore(MemorySessionBackend()),
    ),
    deviceIdProvider.overrideWith((ref) async => 'test-device'),
  ],
);

void main() {
  // stop() memakai MethodChannel foreground service; binding harus siap.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PeerSessionManagerState', () {
    test('state awal tidak aktif dan tidak punya stream', () {
      const s = PeerSessionManagerState();
      expect(s.active, false);
      expect(s.kind, isNull);
      expect(s.streamId, isNull);
      expect(s.error, isNull);
      expect(s.transportLabels, isEmpty);
      expect(s.resolutionPreset, ResolutionPreset.auto);
    });

    test('isCamera mengikuti jenis stream', () {
      expect(
        const PeerSessionManagerState(kind: StreamKind.camera).isCamera,
        true,
      );
      expect(
        const PeerSessionManagerState(kind: StreamKind.screen).isCamera,
        false,
      );
    });

    test('copyWith mengganti field yang diberikan, sisanya dipertahankan', () {
      const original = PeerSessionManagerState(
        active: true,
        kind: StreamKind.camera,
        streamId: 's1',
        cameraFront: false,
        micEnabled: false,
        resolutionPreset: ResolutionPreset.p720,
      );
      final updated = original.copyWith(micEnabled: true);
      expect(updated.active, true);
      expect(updated.kind, StreamKind.camera);
      expect(updated.streamId, 's1');
      expect(updated.cameraFront, false);
      expect(updated.micEnabled, true);
      expect(updated.resolutionPreset, ResolutionPreset.p720);
    });

    test('copyWith clearError menghapus error', () {
      const original = PeerSessionManagerState(error: 'gagal');
      expect(original.copyWith(active: true).error, 'gagal');
      expect(original.copyWith(clearError: true).error, isNull);
    });

    test('transportLabel memakai label koneksi pertama', () {
      const s = PeerSessionManagerState(
        transportLabels: {'a:1': 'UDP host', 'b:2': 'TCP host'},
      );
      expect(s.transportLabel, 'UDP host');
      expect(const PeerSessionManagerState().transportLabel, isNull);
    });
  });

  group('PeerSessionManager', () {
    test('build() mengembalikan state kosong tanpa stream lokal', () {
      final c = _container();
      addTearDown(c.dispose);

      final state = c.read(peerSessionManagerProvider);
      expect(state.active, false);
      expect(state.transportLabels, isEmpty);
      expect(c.read(peerSessionManagerProvider.notifier).localStream, isNull);
    });

    test('setResolutionPreset tersimpan di state', () {
      final c = _container();
      addTearDown(c.dispose);

      c
          .read(peerSessionManagerProvider.notifier)
          .setResolutionPreset(ResolutionPreset.p1080);
      expect(
        c.read(peerSessionManagerProvider).resolutionPreset,
        ResolutionPreset.p1080,
      );
    });

    test('stop() mengembalikan state ke tidak aktif', () async {
      final c = _container();
      addTearDown(c.dispose);

      final mgr = c.read(peerSessionManagerProvider.notifier);
      await mgr.stop();
      final state = c.read(peerSessionManagerProvider);
      expect(state.active, false);
      expect(state.kind, isNull);
      expect(state.streamId, isNull);
    });

    test('stop() mempertahankan preset resolusi (preferensi user)', () async {
      final c = _container();
      addTearDown(c.dispose);

      final mgr = c.read(peerSessionManagerProvider.notifier);
      mgr.setResolutionPreset(ResolutionPreset.p480);
      await mgr.stop();
      expect(
        c.read(peerSessionManagerProvider).resolutionPreset,
        ResolutionPreset.p480,
      );
    });

    test(
      'setMicEnabled tanpa stream aktif tetap mencatat maksud user',
      () async {
        final c = _container();
        addTearDown(c.dispose);

        // Tanpa track aktif tidak boleh error, dan maksud user harus tersimpan
        // — dipakai sebagai default share berikutnya (startScreen/startCamera).
        await c.read(peerSessionManagerProvider.notifier).setMicEnabled(false);
        expect(c.read(peerSessionManagerProvider).micEnabled, false);

        await c.read(peerSessionManagerProvider.notifier).setMicEnabled(true);
        expect(c.read(peerSessionManagerProvider).micEnabled, true);
      },
    );

    test(
      'switchCamera tanpa stream kamera aktif mengembalikan false',
      () async {
        final c = _container();
        addTearDown(c.dispose);

        final ok = await c
            .read(peerSessionManagerProvider.notifier)
            .switchCamera();
        expect(ok, false);
      },
    );
  });

  group('RtcSenderState (wrapper backward-compat)', () {
    test('fromManagerState memetakan seluruh field', () {
      const manager = PeerSessionManagerState(
        active: true,
        kind: StreamKind.screen,
        streamId: 's9',
        cameraFront: false,
        micEnabled: false,
        error: 'gagal',
        transportLabels: {'a:1': 'UDP host'},
      );
      final sender = RtcSenderState.fromManagerState(manager);
      expect(sender.active, true);
      expect(sender.kind, StreamKind.screen);
      expect(sender.streamId, 's9');
      expect(sender.cameraFront, false);
      expect(sender.micEnabled, false);
      expect(sender.error, 'gagal');
      expect(sender.transportLabel, 'UDP host');
    });

    test('isCamera mengikuti jenis stream', () {
      expect(const RtcSenderState(kind: StreamKind.camera).isCamera, true);
      expect(const RtcSenderState(kind: StreamKind.screen).isCamera, false);
    });

    test('copyWith mempertahankan field lain', () {
      const original = RtcSenderState(
        active: true,
        kind: StreamKind.camera,
        streamId: 's1',
      );
      final updated = original.copyWith(negotiating: true);
      expect(updated.active, true);
      expect(updated.kind, StreamKind.camera);
      expect(updated.negotiating, true);
    });

    test('clearError menghapus error', () {
      const original = RtcSenderState(error: 'gagal');
      expect(original.copyWith(active: false).error, 'gagal');
      expect(original.copyWith(clearError: true).error, isNull);
    });
  });
}
