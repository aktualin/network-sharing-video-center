import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../screen/screen_capture_service.dart';
import '../signaling/connection_state.dart';
import '../signaling/signaling_client.dart';
import 'ice_filter.dart';
import 'quality_applier.dart';
import 'reconnect_policy.dart';
import 'rtc_stats.dart';

/// Status kiriman dari remote ke server.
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
}

/// Pengirim WebRTC di remote: kamera + mikrofon (dan layar di Fase 5).
class RtcSender extends Notifier<RtcSenderState> {
  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  final Map<String, RTCRtpSender> _senders = {};
  String? _streamId;

  /// Kebijakan ICE restart / buat ulang PC (B10.4).
  final ReconnectPolicy _policy = ReconnectPolicy();
  Timer? _graceTimer;
  StreamKind? _kind;

  /// Kirim `stats` ke server tiap 2 s (docs/03, B10.2).
  Timer? _statsTimer;
  RtcSample? _lastSample;
  bool _statsBusy = false;

  @override
  RtcSenderState build() {
    ref.keepAlive();
    final client = ref.read(signalingClientProvider.notifier);
    client.on(MessageType.answer, _onAnswer);
    client.on(MessageType.ice, _onIce);
    client.on(MessageType.qualityRequest, _onQualityRequest);
    client.on(MessageType.configUpdate, _onConfigUpdate);
    // WebSocket tersambung lagi: server sudah membuang PC lama, jadi buat
    // PC baru dengan streamId yang sama supaya slot stage tetap (docs/06).
    ref.listen(signalingClientProvider.select((s) => s.phase), (prev, next) {
      if (prev != ConnectionPhase.connected &&
          next == ConnectionPhase.connected &&
          _localStream != null &&
          _streamId != null) {
        _log.info(LogSource.webrtc, 'signaling tersambung lagi, kirim ulang stream');
        unawaited(_recreatePeer());
      }
    });
    ref.onDispose(() {
      client.removeHandler(MessageType.configUpdate);
      client.removeHandler(MessageType.answer);
      client.removeHandler(MessageType.ice);
      client.removeHandler(MessageType.qualityRequest);
      _disposePeer();
    });
    return const RtcSenderState();
  }

  AppLogger get _log => ref.read(appLoggerProvider);
  SignalingClient get _client => ref.read(signalingClientProvider.notifier);

  /// Stream lokal untuk preview di HP.
  MediaStream? get localStream => _localStream;

  // -------------------------------------------------------------------------
  // Mulai / stop
  // -------------------------------------------------------------------------

  /// Mulai berbagi kamera (+ mikrofon opsional).
  Future<bool> startCamera({bool front = true, bool withMic = true}) async {
    final granted = await _requestPermissions(camera: true, mic: withMic);
    if (!granted) {
      state = state.copyWith(error: 'Izin kamera/mikrofon ditolak');
      return false;
    }

    final constraints = <String, dynamic>{
      'audio': withMic,
      'video': {
        'facingMode': front ? 'user' : 'environment',
        'width': {'ideal': 1280},
        'height': {'ideal': 720},
        'frameRate': {'ideal': 30},
      },
    };

    try {
      final stream = await Helper.openCamera(constraints);
      return await _startStream(
        stream,
        kind: StreamKind.camera,
        cameraFront: front,
        micEnabled: withMic,
      );
    } catch (e) {
      _log.error(LogSource.webrtc, 'gagal membuka kamera: $e');
      state = state.copyWith(error: 'Gagal membuka kamera: $e');
      return false;
    }
  }

  /// Mulai berbagi mikrofon saja.
  Future<bool> startMic() async {
    final granted = await _requestPermissions(camera: false, mic: true);
    if (!granted) {
      state = state.copyWith(error: 'Izin mikrofon ditolak');
      return false;
    }
    try {
      final stream = await Helper.openCamera({'audio': true, 'video': false});
      return await _startStream(stream, kind: StreamKind.mic, micEnabled: true);
    } catch (e) {
      _log.error(LogSource.webrtc, 'gagal membuka mikrofon: $e');
      state = state.copyWith(error: 'Gagal membuka mikrofon: $e');
      return false;
    }
  }

  /// Mulai berbagi layar (Android: foreground service dulu, lalu capture).
  Future<bool> startScreen({bool withMic = false}) async {
    // Bila mic ikut dibagikan, RECORD_AUDIO harus di-grant SEBELUM foreground
    // service bertipe microphone dimulai (Android 14+). Kalau izin ditolak,
    // lanjut berbagi layar tanpa mic daripada gagal/crash total.
    var useMic = withMic;
    if (useMic) {
      final granted = await _requestPermissions(camera: false, mic: true);
      if (!granted) {
        _log.warn(LogSource.screen, 'izin mic ditolak, berbagi layar tanpa audio');
        useMic = false;
      }
    }

    // Android 14+: foreground service mediaProjection wajib aktif lebih dulu.
    try {
      await const ScreenCaptureService().start(withMic: useMic);
    } on ScreenCaptureException catch (e) {
      _log.error(LogSource.screen, e.message);
      state = state.copyWith(error: e.message);
      return false;
    }

    try {
      final stream = await navigator.mediaDevices.getDisplayMedia({
        'audio': useMic,
        'video': {
          'width': {'ideal': 1280},
          'height': {'ideal': 720},
          'frameRate': {'ideal': 30},
        },
      });
      final ok = await _startStream(
        stream,
        kind: StreamKind.screen,
        micEnabled: useMic,
      );
      if (!ok) await const ScreenCaptureService().stop();
      return ok;
    } catch (e) {
      _log.error(LogSource.screen, 'gagal menangkap layar: $e');
      state = state.copyWith(error: 'Gagal menangkap layar: $e');
      await const ScreenCaptureService().stop();
      return false;
    }
  }

  Future<bool> _startStream(
    MediaStream stream, {
    required StreamKind kind,
    bool cameraFront = true,
    bool micEnabled = false,
  }) async {
    await _disposePeer();

    final streamId = const Uuid().v4();
    _streamId = streamId;
    _localStream = stream;
    _kind = kind;
    _policy.reset();

    state = state.copyWith(
      active: true,
      kind: kind,
      streamId: streamId,
      cameraFront: cameraFront,
      micEnabled: micEnabled,
      negotiating: true,
      clearError: true,
    );
    final ok = await _openPeer(streamId, stream, kind);
    if (ok) {
      _statsTimer?.cancel();
      _lastSample = null;
      _statsTimer = Timer.periodic(const Duration(seconds: 2), (_) => _sendStats());
    }
    return ok;
  }

  /// Buat PeerConnection untuk [streamId], umumkan `stream_started`, kirim offer.
  Future<bool> _openPeer(String streamId, MediaStream stream, StreamKind kind) async {
    final pc = await createPeerConnection(_buildRtcConfig());
    _pc = pc;
    _senders.clear();

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      final mode = ref.read(remoteConfigProvider).transportMode;
      if (!allowCandidateString(candidate.candidate ?? '', mode)) return;
      final text = candidate.candidate;
      if (text == null) return;
      _client.send(SignalMessage.ice(
        streamId: streamId,
        candidate: text,
        sdpMid: candidate.sdpMid,
        sdpMLineIndex: candidate.sdpMLineIndex,
      ));
    };

    pc.onIceConnectionState = (RTCIceConnectionState s) {
      if (_pc != pc) return;
      final status = _iceStatusOf(s);
      if (status == null) return;
      _log.debug(LogSource.webrtc, 'ICE ${status.name}');
      if (status == IceStatus.connected) {
        state = state.copyWith(clearError: true);
      }
      _handle(_policy.onIceStatus(status));
    };

    for (final track in stream.getTracks()) {
      final sender = await pc.addTrack(track, stream);
      _senders[track.kind ?? 'unknown'] = sender;
    }

    // Beri tahu server jenis stream sebelum offer.
    _client.send(SignalMessage.streamStarted(
      streamId: streamId,
      kind: kind,
      hasAudio: stream.getAudioTracks().isNotEmpty,
    ));
    return _sendOffer(pc, streamId, kind);
  }

  Future<bool> _sendOffer(
    RTCPeerConnection pc,
    String streamId,
    StreamKind kind, {
    bool iceRestart = false,
  }) async {
    try {
      final offer = await pc.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': kind != StreamKind.mic,
        if (iceRestart) 'iceRestart': true,
      });
      await pc.setLocalDescription(offer);
      final sdp = offer.sdp;
      if (sdp == null) {
        state = state.copyWith(error: 'Offer tanpa SDP');
        return false;
      }
      _client.send(SignalMessage.offer(streamId: streamId, sdp: sdp));
      state = state.copyWith(negotiating: true);
      _log.info(LogSource.webrtc,
          '${iceRestart ? 'offer ICE restart' : 'offer'} dikirim ($streamId, ${kind.name})');
      return true;
    } catch (e) {
      _log.warn(LogSource.webrtc, 'gagal membuat offer: $e');
      state = state.copyWith(error: 'Gagal membuat offer');
      return false;
    }
  }

  // -------------------------------------------------------------------------
  // Reconnect & ICE restart (B10.4)
  // -------------------------------------------------------------------------

  static IceStatus? _iceStatusOf(RTCIceConnectionState s) => switch (s) {
        RTCIceConnectionState.RTCIceConnectionStateChecking => IceStatus.checking,
        RTCIceConnectionState.RTCIceConnectionStateConnected ||
        RTCIceConnectionState.RTCIceConnectionStateCompleted =>
          IceStatus.connected,
        RTCIceConnectionState.RTCIceConnectionStateDisconnected => IceStatus.disconnected,
        RTCIceConnectionState.RTCIceConnectionStateFailed => IceStatus.failed,
        RTCIceConnectionState.RTCIceConnectionStateClosed => IceStatus.closed,
        _ => null,
      };

  void _handle(ReconnectAction action) {
    switch (action) {
      case ReconnectAction.none:
        return;
      case ReconnectAction.waitGrace:
        _graceTimer?.cancel();
        _graceTimer = Timer(_policy.disconnectGrace, () => _handle(_policy.onGraceElapsed()));
      case ReconnectAction.restartIce:
        unawaited(_restartIce());
      case ReconnectAction.recreatePeer:
        unawaited(_recreatePeer());
      case ReconnectAction.giveUp:
        _log.error(LogSource.webrtc, 'koneksi WebRTC gagal setelah beberapa percobaan');
        state = state.copyWith(
          error: 'Koneksi ke server gagal. Cek Wi-Fi (matikan data seluler) lalu coba bagikan lagi.',
        );
    }
  }

  Future<void> _restartIce() async {
    final pc = _pc;
    final streamId = _streamId;
    final kind = _kind;
    if (pc == null || streamId == null || kind == null) return;
    _log.info(LogSource.webrtc, 'ICE restart (percobaan ${_policy.iceRestarts})');
    await _sendOffer(pc, streamId, kind, iceRestart: true);
  }

  /// Tutup PC saja (track kamera/layar tetap jalan), lalu buat PC baru
  /// dengan streamId yang sama.
  Future<void> _recreatePeer() async {
    final stream = _localStream;
    final streamId = _streamId;
    final kind = _kind;
    if (stream == null || streamId == null || kind == null) return;
    _log.info(LogSource.webrtc, 'membuat ulang PeerConnection ($streamId)');
    await _closePeerOnly();
    _policy.onPeerRecreated();
    await _openPeer(streamId, stream, kind);
  }

  /// `config_update`: terapkan ICE server/mode baru lalu ICE restart.
  Future<void> _onConfigUpdate(SignalMessage msg) async {
    final pc = _pc;
    if (pc == null || msg.payload['iceRestart'] != true) return;
    try {
      await pc.setConfiguration(_buildRtcConfig());
      _handle(_policy.onConfigChanged());
    } catch (e) {
      // Sebagian platform tidak mendukung setConfiguration → PC baru.
      _log.warn(LogSource.webrtc, 'setConfiguration gagal ($e), PC dibuat ulang');
      await _recreatePeer();
    }
  }

  Future<void> _closePeerOnly() async {
    _graceTimer?.cancel();
    _graceTimer = null;
    final pc = _pc;
    _pc = null;
    _senders.clear();
    if (pc == null) return;
    try {
      await pc.close();
    } catch (e) {
      _log.debug(LogSource.webrtc, 'gagal menutup PC lama: $e');
    }
  }

  /// Terapkan `quality_request` server ke encoder video tanpa renegosiasi.
  Future<void> _onQualityRequest(SignalMessage msg) async {
    final target = QualityTarget.fromMessage(msg, kind: state.kind);
    if (target == null || target.streamId != _streamId) return;
    final sender = _senders['video'];
    if (sender == null) return;
    try {
      final params = sender.parameters;
      final encodings = params.encodings;
      if (encodings == null || encodings.isEmpty) return;
      for (final e in encodings) {
        e.maxBitrate = target.maxBitrateBps;
        e.maxFramerate = target.maxFramerate;
        e.scaleResolutionDownBy = target.scaleResolutionDownBy;
      }
      params.degradationPreference = state.kind == StreamKind.screen
          ? RTCDegradationPreference.MAINTAIN_RESOLUTION
          : RTCDegradationPreference.BALANCED;
      final ok = await sender.setParameters(params);
      _log.info(
        LogSource.webrtc,
        'kualitas ${target.profile.name}: ${target.maxBitrateBps ~/ 1000} kbps, '
        '${target.maxFramerate} fps${ok ? '' : ' (ditolak encoder)'}',
      );
    } catch (e) {
      _log.warn(LogSource.webrtc, 'gagal menerapkan quality_request: $e');
    }
  }

  Future<void> _sendStats() async {
    final pc = _pc;
    final streamId = _streamId;
    if (pc == null || streamId == null || _statsBusy) return;
    _statsBusy = true;
    try {
      final reports = await pc.getStats();
      final sample = parseStats(
        [for (final r in reports) StatsEntry(id: r.id, type: r.type, values: r.values)],
        inbound: false,
      );
      final payload = statsPayload(sample, _lastSample, streamId: streamId);
      _lastSample = sample;
      if (_pc != pc) return;
      _client.send(SignalMessage.stats(payload));
      state = state.copyWith(transportLabel: sample.label);
    } catch (e) {
      _log.debug(LogSource.webrtc, 'getStats gagal: $e');
    } finally {
      _statsBusy = false;
    }
  }

  /// Hentikan kirim & tutup PeerConnection.
  Future<void> stop() async {
    final streamId = _streamId;
    if (streamId != null) {
      _client.send(SignalMessage.streamStop(streamId: streamId));
    }
    await _disposePeer();
    if (state.kind == StreamKind.screen) {
      await const ScreenCaptureService().stop();
    }
    state = const RtcSenderState();
  }

  /// Ganti kamera depan ↔ belakang memakai `replaceTrack` (tanpa renegosiasi).
  Future<bool> switchCamera() async {
    final sender = _senders['video'];
    if (sender == null) return false;
    final nextFront = !state.cameraFront;
    try {
      final stream = await Helper.openCamera({
        'audio': false,
        'video': {
          'facingMode': nextFront ? 'user' : 'environment',
          'width': {'ideal': 1280},
          'height': {'ideal': 720},
        },
      });
      final newTrack = stream.getVideoTracks().first;
      await sender.replaceTrack(newTrack);
      // Track lama dilepas dari stream lokal.
      final old = _localStream?.getVideoTracks().firstOrNull;
      if (old != null) {
        _localStream?.removeTrack(old);
        await old.stop();
      }
      _localStream?.addTrack(newTrack);
      state = state.copyWith(cameraFront: nextFront);
      _log.info(LogSource.webrtc, 'kamera diganti ke ${nextFront ? 'depan' : 'belakang'}');
      return true;
    } catch (e) {
      _log.error(LogSource.webrtc, 'gagal ganti kamera: $e');
      state = state.copyWith(error: 'Gagal mengganti kamera: $e');
      return false;
    }
  }

  /// Aktifkan / nonaktifkan mikrofon.
  Future<void> setMicEnabled(bool enabled) async {
    final track = _localStream?.getAudioTracks().firstOrNull;
    if (track == null) return;
    track.enabled = enabled;
    state = state.copyWith(micEnabled: enabled);
  }

  // -------------------------------------------------------------------------
  // Sinyal masuk
  // -------------------------------------------------------------------------

  void _onAnswer(SignalMessage msg) {
    final pc = _pc;
    final sdp = msg.str('sdp');
    if (pc == null || sdp == null) return;
    pc.setRemoteDescription(RTCSessionDescription(sdp, 'answer')).then((_) {
      state = state.copyWith(negotiating: false);
    }).catchError((Object e) {
      _log.warn(LogSource.webrtc, 'gagal set answer: $e');
      state = state.copyWith(negotiating: false, error: 'Gagal menerapkan answer');
    });
  }

  void _onIce(SignalMessage msg) {
    final pc = _pc;
    final candidate = msg.str('candidate');
    if (pc == null || candidate == null) return;
    final mode = ref.read(remoteConfigProvider).transportMode;
    if (!allowCandidateString(candidate, mode)) return;
    pc.addCandidate(RTCIceCandidate(
      candidate,
      msg.str('sdpMid'),
      msg.integer('sdpMLineIndex'),
    )).catchError((Object e) {
      _log.warn(LogSource.webrtc, 'gagal add candidate: $e');
    });
  }

  // -------------------------------------------------------------------------
  // Helper
  // -------------------------------------------------------------------------

  Future<bool> _requestPermissions({required bool camera, required bool mic}) async {
    try {
      if (camera) {
        final p = await Permission.camera.request();
        if (!p.isGranted) return false;
      }
      if (mic) {
        final p = await Permission.microphone.request();
        if (!p.isGranted) return false;
      }
      return true;
    } catch (e) {
      _log.warn(LogSource.webrtc, 'gagal minta izin: $e');
      return false;
    }
  }

  Map<String, dynamic> _buildRtcConfig() {
    final cfg = ref.read(remoteConfigProvider);
    return {
      'iceServers': cfg.iceServers,
      'iceTransportPolicy':
          cfg.transportMode == TransportMode.relayOnly ? 'relay' : 'all',
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
    };
  }

  Future<void> _disposePeer() async {
    _statsTimer?.cancel();
    _statsTimer = null;
    _lastSample = null;
    _kind = null;
    _policy.reset();
    await _closePeerOnly();
    final stream = _localStream;
    _localStream = null;
    if (stream != null) {
      for (final track in stream.getTracks()) {
        try {
          await track.stop();
        } catch (_) {
          // ignore
        }
      }
    }
    _streamId = null;
  }
}

final rtcSenderProvider = NotifierProvider<RtcSender, RtcSenderState>(RtcSender.new);
