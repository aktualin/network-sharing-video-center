import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/webrtc/talkback_receiver.dart';

ProviderContainer _container({TalkbackManagerState? initial}) =>
    ProviderContainer(
      overrides: [
        sessionStoreProvider
            .overrideWithValue(SessionStore(MemorySessionBackend())),
        deviceIdProvider.overrideWith((ref) async => 'test-device'),
        if (initial != null)
          talkbackReceiverProvider.overrideWith(
            () => _FakeTalkbackReceiver(initial),
          ),
      ],
    );

/// Receiver palsu dengan state awal yang ditentukan, supaya state talkback
/// bisa diuji tanpa WebRTC native.
class _FakeTalkbackReceiver extends TalkbackReceiver {
  _FakeTalkbackReceiver(this._initial);
  final TalkbackManagerState _initial;

  @override
  TalkbackManagerState build() => _initial;
}

void main() {
  // Plugin flutter_webrtc menyentuh platform channel saat talkback dinonaktifkan;
  // binding harus sudah ada supaya error-nya berupa MissingPluginException
  // (ditelan helper) dan bukan "Binding has not yet been initialized".
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TalkbackState', () {
    test('copyWith mengganti field yang diberikan', () {
      const original = TalkbackState();
      final updated = original.copyWith(active: true, muted: false);
      expect(updated.active, true);
      expect(updated.muted, false);
      expect(updated.error, isNull);
    });

    test('copyWith clearError menghapus error', () {
      const original = TalkbackState(error: 'gagal');
      expect(original.copyWith(active: true).error, 'gagal');
      expect(original.copyWith(clearError: true).error, isNull);
    });
  });

  group('TalkbackManagerState', () {
    test('anyActive true bila ada sesi aktif', () {
      const state = TalkbackManagerState(
        sessions: {
          'a:1': TalkbackState(active: true),
          'b:2': TalkbackState(active: false),
        },
      );
      expect(state.anyActive, true);
    });

    test('anyActive false tanpa sesi aktif', () {
      const state = TalkbackManagerState(
        sessions: {'a:1': TalkbackState(active: false)},
      );
      expect(state.anyActive, false);
      expect(const TalkbackManagerState().anyActive, false);
    });

    test('copyWith mengganti peta sesi', () {
      const original = TalkbackManagerState(sessions: {'a:1': TalkbackState()});
      final updated =
          original.copyWith(sessions: {'b:2': TalkbackState(active: true)});
      expect(updated.sessions.containsKey('b:2'), true);
      expect(updated.sessions.containsKey('a:1'), false);
    });
  });

  group('TalkbackReceiver', () {
    test('build() mengembalikan state kosong', () {
      final c = _container();
      addTearDown(c.dispose);
      expect(c.read(talkbackReceiverProvider).sessions, isEmpty);
      expect(c.read(talkbackReceiverProvider).anyActive, false);
    });

    test('setMuted menandai sesi sebagai mute dan tidak error', () {
      final c = _container(
        initial: const TalkbackManagerState(
          sessions: {'a:1': TalkbackState(active: true, muted: false)},
        ),
      );
      addTearDown(c.dispose);

      c.read(talkbackReceiverProvider.notifier).setMuted('a:1', muted: true);
      expect(c.read(talkbackReceiverProvider).sessions['a:1']!.muted, true);
      expect(c.read(talkbackReceiverProvider).sessions['a:1']!.active, true);
    });

    test('setMuted untuk server yang tidak dikenal diabaikan', () {
      final c = _container(
        initial: const TalkbackManagerState(
          sessions: {'a:1': TalkbackState(active: true)},
        ),
      );
      addTearDown(c.dispose);

      c.read(talkbackReceiverProvider.notifier).setMuted('tidak-ada', muted: true);
      expect(c.read(talkbackReceiverProvider).sessions.containsKey('tidak-ada'),
          false);
    });
  });

  group('Pesan talkback di protokol', () {
    test('talkbackOffer membawa streamId dan sdp', () {
      final m = SignalMessage.talkbackOffer(streamId: 'tb-1', sdp: 'v=0');
      expect(m.type, MessageType.talkbackOffer);
      expect(m.str('streamId'), 'tb-1');
      expect(m.str('sdp'), 'v=0');
    });

    test('talkbackAnswer membawa streamId dan sdp', () {
      final m = SignalMessage.talkbackAnswer(streamId: 'tb-1', sdp: 'v=0');
      expect(m.type, MessageType.talkbackAnswer);
      expect(m.str('streamId'), 'tb-1');
      expect(m.str('sdp'), 'v=0');
    });

    test('talkbackIce membawa kandidat ICE', () {
      final m = SignalMessage.talkbackIce(
        streamId: 'tb-1',
        candidate: 'candidate:1 1 udp',
        sdpMid: '0',
        sdpMLineIndex: 0,
      );
      expect(m.type, MessageType.talkbackIce);
      expect(m.str('candidate'), 'candidate:1 1 udp');
      expect(m.str('sdpMid'), '0');
      expect(m.integer('sdpMLineIndex'), 0);
    });

    test('talkbackOffer bolak-balik lewat encode/decode', () {
      final m = SignalMessage.talkbackOffer(streamId: 'tb-9', sdp: 'v=0\r\n');
      final back = SignalMessage.decode(m.encode());
      expect(back.type, MessageType.talkbackOffer);
      expect(back.str('streamId'), 'tb-9');
      expect(back.str('sdp'), 'v=0\r\n');
    });
  });
}
