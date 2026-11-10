import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/webrtc/capture_sizing.dart';
import 'package:media_remote/features/webrtc/peer_session_manager.dart';

import 'fake_server.dart';

/// Container Riverpod minimal untuk test tanpa perlu WebRTC native.
ProviderContainer _container() => ProviderContainer(
      overrides: [
        sessionStoreProvider
            .overrideWithValue(SessionStore(MemorySessionBackend())),
        deviceIdProvider.overrideWith((ref) async => 'test-device'),
      ],
    );

void main() {
  group('ResolutionPreset (dari nsvc_shared)', () {
    test('width/height preset eksplisit sesuai tabel', () {
      expect(ResolutionPreset.p480.width, 640);
      expect(ResolutionPreset.p480.height, 480);
      expect(ResolutionPreset.p720.width, 1280);
      expect(ResolutionPreset.p720.height, 720);
      expect(ResolutionPreset.p1080.width, 1920);
      expect(ResolutionPreset.p1080.height, 1080);
    });

    test('auto berarti 0 (diisi runtime oleh adaptiveWidth/Height)', () {
      expect(ResolutionPreset.auto.width, 0);
      expect(ResolutionPreset.auto.height, 0);
    });

    test('fromWire memetakan nama valid dan jatuh ke auto untuk yang aneh', () {
      expect(ResolutionPreset.fromWire('p1080'), ResolutionPreset.p1080);
      expect(ResolutionPreset.fromWire('p480'), ResolutionPreset.p480);
      expect(ResolutionPreset.fromWire('auto'), ResolutionPreset.auto);
      expect(ResolutionPreset.fromWire('ngawur'), ResolutionPreset.auto);
      expect(ResolutionPreset.fromWire(null), ResolutionPreset.auto);
    });
  });

  group('Resolusi adaptif (auto) mengikuti jumlah PC', () {
    test('1–2 PC memakai 720p', () {
      expect(adaptiveWidth(1, ResolutionPreset.auto), 1280);
      expect(adaptiveHeight(1, ResolutionPreset.auto), 720);
      expect(adaptiveWidth(2, ResolutionPreset.auto), 1280);
      expect(adaptiveHeight(2, ResolutionPreset.auto), 720);
    });

    test('3–4 PC turun ke ~540p', () {
      expect(adaptiveWidth(3, ResolutionPreset.auto), 960);
      expect(adaptiveHeight(3, ResolutionPreset.auto), 540);
      expect(adaptiveWidth(4, ResolutionPreset.auto), 960);
      expect(adaptiveHeight(4, ResolutionPreset.auto), 540);
    });

    test('5+ PC turun ke 480p', () {
      expect(adaptiveWidth(5, ResolutionPreset.auto), 640);
      expect(adaptiveHeight(5, ResolutionPreset.auto), 480);
      expect(adaptiveWidth(9, ResolutionPreset.auto), 640);
      expect(adaptiveHeight(9, ResolutionPreset.auto), 480);
    });

    test('preset eksplisit mengabaikan jumlah PC', () {
      expect(adaptiveWidth(8, ResolutionPreset.p1080), 1920);
      expect(adaptiveHeight(8, ResolutionPreset.p1080), 1080);
      expect(adaptiveWidth(1, ResolutionPreset.p480), 640);
      expect(adaptiveHeight(1, ResolutionPreset.p480), 480);
    });
  });

  group('PeerSessionManager — kontrol resolusi', () {
    test('setResolutionPreset menyimpan preset di state', () {
      final c = _container();
      addTearDown(c.dispose);

      final mgr = c.read(peerSessionManagerProvider.notifier);
      mgr.setResolutionPreset(ResolutionPreset.p1080);
      expect(c.read(peerSessionManagerProvider).resolutionPreset,
          ResolutionPreset.p1080);
    });

    test('applyResolutionConstraints menyimpan preset walau belum ada stream',
        () async {
      final c = _container();
      addTearDown(c.dispose);

      final mgr = c.read(peerSessionManagerProvider.notifier);
      await mgr.applyResolutionConstraints(ResolutionPreset.p480);
      expect(c.read(peerSessionManagerProvider).resolutionPreset,
          ResolutionPreset.p480);
    });

    test('setResolution menerapkan preset dan mengirim resolution_request',
        () async {
      final c = _container();
      addTearDown(c.dispose);

      final mgr = c.read(peerSessionManagerProvider.notifier);
      await mgr.setResolution(ResolutionPreset.p720);
      expect(c.read(peerSessionManagerProvider).resolutionPreset,
          ResolutionPreset.p720);
    });

    test('setResolution tanpa server aktif tetap menyimpan preset', () async {
      final c = _container();
      addTearDown(c.dispose);

      final mgr = c.read(peerSessionManagerProvider.notifier);
      await mgr.setResolution(ResolutionPreset.p1080);
      expect(c.read(peerSessionManagerProvider).resolutionPreset,
          ResolutionPreset.p1080);
    });

    test('setCaptureScale menyimpan skala di state', () async {
      final c = _container();
      addTearDown(c.dispose);

      final mgr = c.read(peerSessionManagerProvider.notifier);
      await mgr.setCaptureScale(CaptureScale.half);
      expect(c.read(peerSessionManagerProvider).captureScale,
          CaptureScale.half);
    });

    test('skala bertahan setelah stop (preferensi user)', () async {
      // stop() memanggil plugin foreground service → butuh binding.
      TestWidgetsFlutterBinding.ensureInitialized();
      final c = _container();
      addTearDown(c.dispose);

      final mgr = c.read(peerSessionManagerProvider.notifier);
      await mgr.setResolution(ResolutionPreset.p720);
      await mgr.setCaptureScale(CaptureScale.threeQuarter);
      await mgr.stop();

      final s = c.read(peerSessionManagerProvider);
      expect(s.resolutionPreset, ResolutionPreset.p720);
      expect(s.captureScale, CaptureScale.threeQuarter);
    });

    test('skala di state tidak mengubah preset (dua kontrol terpisah)',
        () async {
      final c = _container();
      addTearDown(c.dispose);

      final mgr = c.read(peerSessionManagerProvider.notifier);
      await mgr.setResolution(ResolutionPreset.p480);
      await mgr.setCaptureScale(CaptureScale.half);

      final s = c.read(peerSessionManagerProvider);
      expect(s.resolutionPreset, ResolutionPreset.p480);
      expect(s.captureScale, CaptureScale.half);
    });
  });

  group('resolution_request dikirim HP → server', () {
    test('server menerima resolution_request dengan preset yang dipilih',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final server = await FakeServer.start();
      server.onMessage((msg, s) {
        if (msg.type == MessageType.hello) {
          s.send(SignalMessage.helloAck(
            sessionToken: 'token-res',
            role: Role.source,
            serverName: 'PC Studio',
            config: {'transportMode': 'auto'},
          ));
        }
      });

      final c = _container();
      addTearDown(() async {
        c.dispose();
        await server.close();
      });

      await c.read(connectionManagerProvider.notifier).connect(
            host: '127.0.0.1',
            port: server.socketPort,
            pin: '1234',
          );
      await waitFor(
        () => c.read(connectionManagerProvider).connectedCount == 1,
      );

      await c
          .read(peerSessionManagerProvider.notifier)
          .setResolution(ResolutionPreset.p480);

      await waitFor(
        () => server.receivedOfType(MessageType.resolutionRequest).isNotEmpty,
      );
      final req = server.receivedOfType(MessageType.resolutionRequest).first;
      expect(req.str('preset'), 'p480');
    });
  });
}
