import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;

import '../../core/protocol/protocol.dart';
import 'peer_session_manager.dart';

/// Status kiriman dari remote ke server — backward-compat alias ke
/// [PeerSessionManagerState].
class RtcSenderState {
  const RtcSenderState({
    this.active = false,
    this.kind,
    this.streamId,
    this.cameraFront = true,
    this.micEnabled = true,
    this.negotiating = false,
    this.error,
    this.transportLabel,
  });

  final bool active;
  final StreamKind? kind;
  final String? streamId;
  final bool cameraFront;
  final bool micEnabled;
  final bool negotiating;
  final String? error;

  /// Transport aktif dari getStats, mis. `UDP host` (bukan dari config).
  final String? transportLabel;

  bool get isCamera => kind == StreamKind.camera;
  bool get isMic => kind == StreamKind.mic;

  RtcSenderState copyWith({
    bool? active,
    StreamKind? kind,
    String? streamId,
    bool? cameraFront,
    bool? micEnabled,
    bool? negotiating,
    String? error,
    bool clearError = false,
    String? transportLabel,
  }) =>
      RtcSenderState(
        active: active ?? this.active,
        kind: kind ?? this.kind,
        streamId: streamId ?? this.streamId,
        cameraFront: cameraFront ?? this.cameraFront,
        micEnabled: micEnabled ?? this.micEnabled,
        negotiating: negotiating ?? this.negotiating,
        error: clearError ? null : (error ?? this.error),
        transportLabel: transportLabel ?? this.transportLabel,
      );

  /// Konversi dari [PeerSessionManagerState].
  static RtcSenderState fromManagerState(PeerSessionManagerState s) =>
      RtcSenderState(
        active: s.active,
        kind: s.kind,
        streamId: s.streamId,
        cameraFront: s.cameraFront,
        micEnabled: s.micEnabled,
        error: s.error,
        transportLabel: s.transportLabel,
      );
}

/// Pengirim WebRTC di remote — backward-compat wrapper di atas [PeerSessionManager].
///
/// UI lama yang memakai `rtcSenderProvider` tidak perlu diubah.
/// Kode baru sebaiknya memakai `peerSessionManagerProvider` langsung.
class RtcSender extends Notifier<RtcSenderState> {
  @override
  RtcSenderState build() {
    ref.keepAlive();
    // Pantau perubahan state PeerSessionManager dan sync ke sini.
    ref.listen<PeerSessionManagerState>(peerSessionManagerProvider, (_, next) {
      state = RtcSenderState.fromManagerState(next);
    });
    return const RtcSenderState();
  }

  PeerSessionManager get _mgr => ref.read(peerSessionManagerProvider.notifier);

  /// Stream lokal untuk preview di HP.
  MediaStream? get localStream => _mgr.localStream;

  Future<bool> startCamera({bool front = true, bool withMic = true}) =>
      _mgr.startCamera(front: front, withMic: withMic);

  Future<bool> startMic() => _mgr.startMic();

  Future<bool> startScreen({bool withMic = false}) =>
      _mgr.startScreen(withMic: withMic);

  Future<void> stop() => _mgr.stop();

  Future<bool> switchCamera() => _mgr.switchCamera();

  Future<void> setMicEnabled(bool enabled) => _mgr.setMicEnabled(enabled);
}

final rtcSenderProvider = NotifierProvider<RtcSender, RtcSenderState>(RtcSender.new);
