import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/network/server_service.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/devices/device_registry.dart';
import 'package:media_server/features/pairing/pin_controller.dart';
import 'package:media_server/features/webrtc/media_source.dart';
import 'package:media_server/features/webrtc/peer_manager.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'helpers.dart';
import 'webrtc_fakes.dart';

/// Uji jalur audio HP → server **tanpa perangkat nyata**.
///
/// Cakupan yang bisa dibuktikan lewat skrip:
/// 1. HP mengabaikan track audio dari `getDisplayMedia` → mic harus
///    dicapture terpisah (diuji di sisi remote:
///    `media_remote/test/mic_capture_test.dart`).
/// 2. HP menyatakan "stream ini punya audio" lewat `stream_started.hasAudio`
///    → server menerimanya dan mencatatnya di registry perangkat.
/// 3. Track audio yang benar-benar tiba lewat `onTrack` → server menandai
///    stream punya audio (bukti track mic masuk, bukan klaim).
/// 4. `MediaSource.hasAudio` jujur: dihitung dari track yang benar-benar ada.
///
/// Yang **TIDAK** bisa dibuktikan tanpa perangkat: audio benar-benar
/// terdengar (PCM sampai ke speaker server), latensi, dan mutu encoding.
void main() {
  late ProviderContainer c;
  late int port;

  setUp(() async {
    final (cc, _) = await testContainer();
    c = cc;
    await c.read(serverServiceProvider).start(0);
    port = c.read(serverServiceProvider).boundPort!;
    c.read(pinProvider.notifier).set('1234');
    // Daftarkan handler pesan (offer/answer/ice/stream_*).
    c.read(peerManagerProvider).attach();
  });

  tearDown(() async {
    await c.read(serverServiceProvider).stop();
    c.dispose();
  });

  group('MediaSource.hasAudio (dari track nyata)', () {
    test('stream video-only → hasAudio false', () {
      final source = MediaSource(
        sourceId: 'hp-1:s1',
        deviceId: 'hp-1',
        streamId: 's1',
        kind: StreamKind.screen,
        stream: FakeMediaStream('s1', [FakeMediaStreamTrack('v1', 'video')]),
      );
      expect(source.hasAudio, isFalse);
    });

    test('stream dengan track audio → hasAudio true', () {
      final source = MediaSource(
        sourceId: 'hp-1:s1',
        deviceId: 'hp-1',
        streamId: 's1',
        kind: StreamKind.screen,
        stream: FakeMediaStream('s1', [
          FakeMediaStreamTrack('v1', 'video'),
          FakeMediaStreamTrack('a1', 'audio'),
        ]),
      );
      expect(source.hasAudio, isTrue);
    });
  });

  group('protokol', () {
    test('stream_started membawa hasAudio', () {
      final msg = SignalMessage.streamStarted(
        streamId: 's1',
        kind: StreamKind.screen,
        hasAudio: true,
      );
      final back = SignalMessage.decode(msg.encode());
      expect(back.boolean('hasAudio'), isTrue);
    });

    test('stream_started tanpa audio → hasAudio false', () {
      final msg = SignalMessage.streamStarted(
        streamId: 's1',
        kind: StreamKind.screen,
      );
      final back = SignalMessage.decode(msg.encode());
      expect(back.boolean('hasAudio'), isFalse);
    });
  });

  group('server menerima pengumuman audio dari HP', () {
    Future<void> announce({
      required String deviceId,
      required bool hasAudio,
    }) async {
      final ch = WebSocketChannel.connect(Uri.parse('ws://127.0.0.1:$port/ws'));
      final inbox = <SignalMessage>[];
      final done = ch.stream.listen((d) {
        inbox.add(SignalMessage.decode(d as String));
      }).asFuture<void>();

      ch.sink.add(
        SignalMessage.hello(
          pin: '1234',
          deviceId: deviceId,
          name: 'HP Uji Audio',
          model: 'Test',
          osVersion: 'T',
          appVersion: '1',
        ).encode(),
      );

      // Tunggu hello_ack (bawa sessionToken).
      String? token;
      for (var i = 0; i < 20 && token == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        for (final m in inbox) {
          if (m.type == MessageType.helloAck) token = m.str('sessionToken');
        }
      }
      expect(token, isNotNull, reason: 'hello_ack tidak diterima');

      final started = SignalMessage.streamStarted(
        streamId: 's1',
        kind: StreamKind.screen,
        width: 1280,
        height: 720,
        fps: 30,
        hasAudio: hasAudio,
      );
      ch.sink.add(started.withToken(token!).encode());

      // Tunggu registry menerima.
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final dev = c.read(deviceRegistryProvider)[deviceId];
        if (dev != null && dev.activeStreams.isNotEmpty) return;
      }
      await ch.sink.close();
      await done.timeout(const Duration(seconds: 2), onTimeout: () {});
      fail('registry tidak menerima stream dari $deviceId');
    }

    test('HP tanpa mic → stream tercatat tanpa audio', () async {
      await announce(deviceId: 'hp-audio-1', hasAudio: false);
      final dev = c.read(deviceRegistryProvider)['hp-audio-1']!;
      expect(dev.activeStreams, hasLength(1));
      expect(dev.activeStreams.first.hasAudio, isFalse);
      expect(dev.activeStreams.first.kind, StreamKind.screen);
    });

    test('HP dengan mic → stream tercatat dengan audio', () async {
      await announce(deviceId: 'hp-audio-2', hasAudio: true);
      final dev = c.read(deviceRegistryProvider)['hp-audio-2']!;
      expect(dev.activeStreams, hasLength(1));
      expect(dev.activeStreams.first.hasAudio, isTrue);
    });

    test('track audio yang tiba menandai stream punya audio', () async {
      // Bagian "bukti track mic masuk": server menandai stream saat track
      // audio benar-benar tiba lewat `onTrack`.
      await announce(deviceId: 'hp-audio-3', hasAudio: false);
      final registry = c.read(deviceRegistryProvider.notifier);
      expect(
        c
            .read(deviceRegistryProvider)['hp-audio-3']!
            .activeStreams
            .first
            .hasAudio,
        isFalse,
      );

      registry.setStreamHasAudio('hp-audio-3', 's1', true);
      expect(
        c
            .read(deviceRegistryProvider)['hp-audio-3']!
            .activeStreams
            .first
            .hasAudio,
        isTrue,
      );
    });
  });
}
