import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../signaling/server_connection.dart';
import 'capture_sizing.dart';
import 'ice_filter.dart';
import 'quality_applier.dart';
import 'reconnect_policy.dart';
import 'rtc_stats.dart';

/// Satu RTCPeerConnection untuk satu server.
///
/// Menggantikan bagian WebRTC dari `RtcSender` agar setiap server bisa
/// punya PC sendiri, sementara track tetap di-share.
class PeerSession {
  PeerSession({
    required this.serverId,
    required this.conn,
    required this._log,
    required this.transportMode,
    required this.iceServers,
    this.onTransportLabel,
  });

  final String serverId;
  final ServerConnection conn;
  final AppLogger _log;
  final TransportMode transportMode;
  final List<Json> iceServers;
  final void Function(String serverId, String? label)? onTransportLabel;

  RTCPeerConnection? _pc;
  final Map<String, RTCRtpSender> _senders = {};
  String? _streamId;
  StreamKind? _kind;

  final ReconnectPolicy _policy = ReconnectPolicy();
  Timer? _graceTimer;
  Timer? _statsTimer;
  RtcSample? _lastSample;
  bool _statsBusy = false;
  bool _disposed = false;

  /// Faktor downscale yang diminta server lewat `quality_request`.
  double _serverScaleDown = 1.0;

  /// Faktor downscale yang diminta user di HP (lewat setParameters).
  double _userScaleDown = 1.0;

  /// Tinggi capture lokal yang dikontrol HP (kamera). Null untuk layar —
  /// ukuran MediaProjection tidak diketahui remote dan tidak di-resize.
  int? _captureHeight;

  RTCPeerConnection? get pc => _pc;
  String? get streamId => _streamId;
  bool get isActive => _pc != null && _streamId != null;

  /// Mulai mengirim [stream] ke server ini.
  Future<bool> startStream(
    MediaStream stream, {
    required String streamId,
    required StreamKind kind,
  }) async {
    await closePeer();
    _streamId = streamId;
    _kind = kind;
    _policy.reset();
    final ok = await _openPeer(streamId, stream, kind);
    if (ok) {
      _statsTimer?.cancel();
      _lastSample = null;
      _statsTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _sendStats(),
      );
    }
    return ok;
  }

  Future<bool> _openPeer(
    String streamId,
    MediaStream stream,
    StreamKind kind,
  ) async {
    if (_disposed) return false;
    final pc = await createPeerConnection(_buildRtcConfig());
    _pc = pc;
    _senders.clear();

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      if (!allowCandidateString(candidate.candidate ?? '', transportMode)) {
        return;
      }
      final text = candidate.candidate;
      if (text == null) return;
      conn.send(
        SignalMessage.ice(
          streamId: streamId,
          candidate: text,
          sdpMid: candidate.sdpMid,
          sdpMLineIndex: candidate.sdpMLineIndex,
        ),
      );
    };

    pc.onIceConnectionState = (RTCIceConnectionState s) {
      if (_pc != pc) return;
      final status = _iceStatusOf(s);
      if (status == null) return;
      _log.debug(LogSource.webrtc, '[$serverId] ICE ${status.name}');
      _handle(_policy.onIceStatus(status));
    };

    for (final track in stream.getTracks()) {
      final sender = await pc.addTrack(track, stream);
      _senders[track.kind ?? 'unknown'] = sender;
    }

    conn.send(
      SignalMessage.streamStarted(
        streamId: streamId,
        kind: kind,
        hasAudio: stream.getAudioTracks().isNotEmpty,
      ),
    );
    // Skala pilihan user harus langsung berlaku di PC yang baru dibuat.
    if (_userScaleDown != 1.0) await applyUserScale(_userScaleDown);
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
        'offerToReceiveVideo': true,
        if (iceRestart) 'iceRestart': true,
      });
      await pc.setLocalDescription(offer);
      final sdp = offer.sdp;
      if (sdp == null) return false;
      conn.send(SignalMessage.offer(streamId: streamId, sdp: sdp));
      _log.info(
        LogSource.webrtc,
        '[$serverId] ${iceRestart ? 'offer ICE restart' : 'offer'} dikirim ($streamId)',
      );
      return true;
    } catch (e) {
      _log.warn(LogSource.webrtc, '[$serverId] gagal membuat offer: $e');
      return false;
    }
  }

  // -- Sinyal masuk ---------------------------------------------------------

  void onAnswer(SignalMessage msg) {
    final pc = _pc;
    final sdp = msg.str('sdp');
    if (pc == null || sdp == null) return;
    pc.setRemoteDescription(RTCSessionDescription(sdp, 'answer')).catchError((
      Object e,
    ) {
      _log.warn(LogSource.webrtc, '[$serverId] gagal set answer: $e');
    });
  }

  void onIce(SignalMessage msg) {
    final pc = _pc;
    final candidate = msg.str('candidate');
    if (pc == null || candidate == null) return;
    if (!allowCandidateString(candidate, transportMode)) return;
    pc
        .addCandidate(
          RTCIceCandidate(
            candidate,
            msg.str('sdpMid'),
            msg.integer('sdpMLineIndex'),
          ),
        )
        .catchError((Object e) {
          _log.warn(LogSource.webrtc, '[$serverId] gagal add candidate: $e');
        });
  }

  void onQualityRequest(SignalMessage msg) {
    final target = QualityTarget.fromMessage(msg, kind: _kind);
    if (target == null || target.streamId != _streamId) return;
    final sender = _senders['video'];
    if (sender == null) return;
    _serverScaleDown = target.scaleResolutionDownBy;
    try {
      final params = sender.parameters;
      final encodings = params.encodings;
      if (encodings == null || encodings.isEmpty) return;
      final effective = _effectiveScaleDown();
      for (final e in encodings) {
        e.maxBitrate = target.maxBitrateBps;
        e.maxFramerate = target.maxFramerate;
        e.scaleResolutionDownBy = effective;
      }
      params.degradationPreference = _kind == StreamKind.screen
          ? RTCDegradationPreference.MAINTAIN_RESOLUTION
          : RTCDegradationPreference.BALANCED;
      sender.setParameters(params);
    } catch (e) {
      _log.warn(
        LogSource.webrtc,
        '[$serverId] gagal menerapkan quality_request: $e',
      );
    }
  }

  /// Faktor downscale akhir: server dan user digabung, relatif terhadap
  /// capture lokal.
  double _effectiveScaleDown() {
    final server = serverScaleToCapture(
      serverScaleDown: _serverScaleDown,
      captureHeight: _captureHeight,
    );
    return effectiveScaleDown(
      serverScaleDown: server,
      userScaleDown: _userScaleDown,
    );
  }

  /// Catat tinggi capture lokal supaya `scaleDown` dari server bisa
  /// diterjemahkan relatif terhadap capture ini (bukan 1080p).
  void setCaptureHeight(int? height) {
    _captureHeight = height;
  }

  /// Terapkan faktor downscale pilihan user (skala/zoom) pada encoder.
  ///
  /// Diterapkan per PeerSession — satu PC satu encoder — sehingga pilihan user
  /// berlaku untuk **semua** PC tujuan, bukan cuma PC pertama.
  Future<void> applyUserScale(double scaleDown) async {
    _userScaleDown = scaleDown;
    final sender = _senders['video'];
    if (sender == null) return;
    try {
      final params = sender.parameters;
      final encodings = params.encodings;
      if (encodings == null || encodings.isEmpty) return;
      final effective = _effectiveScaleDown();
      for (final e in encodings) {
        e.scaleResolutionDownBy = effective;
      }
      await sender.setParameters(params);
    } catch (e) {
      _log.warn(
        LogSource.webrtc,
        '[$serverId] gagal menerapkan skala user: $e',
      );
    }
  }

  /// ICE restart / PC ulang setelah config_update dengan iceRestart.
  Future<void> onConfigChanged(MediaStream stream) async {
    final pc = _pc;
    if (pc == null) return;
    try {
      await pc.setConfiguration(_buildRtcConfig());
      _handle(_policy.onConfigChanged());
    } catch (e) {
      _log.warn(
        LogSource.webrtc,
        '[$serverId] setConfiguration gagal ($e), PC dibuat ulang',
      );
      await recreatePeer(stream);
    }
  }

  // -- Reconnect ------------------------------------------------------------

  static IceStatus? _iceStatusOf(RTCIceConnectionState s) => switch (s) {
    RTCIceConnectionState.RTCIceConnectionStateChecking => IceStatus.checking,
    RTCIceConnectionState.RTCIceConnectionStateConnected ||
    RTCIceConnectionState.RTCIceConnectionStateCompleted => IceStatus.connected,
    RTCIceConnectionState.RTCIceConnectionStateDisconnected =>
      IceStatus.disconnected,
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
        _graceTimer = Timer(
          _policy.disconnectGrace,
          () => _handle(_policy.onGraceElapsed()),
        );
      case ReconnectAction.restartIce:
        unawaited(_restartIce());
      case ReconnectAction.recreatePeer:
        // Caller harus menyediakan stream — dipanggil lewat PeerSessionManager.
        _log.info(
          LogSource.webrtc,
          '[$serverId] perlu PC baru (caller harus memicu)',
        );
      case ReconnectAction.giveUp:
        _log.error(
          LogSource.webrtc,
          '[$serverId] koneksi WebRTC gagal setelah beberapa percobaan',
        );
    }
  }

  Future<void> _restartIce() async {
    final pc = _pc;
    final streamId = _streamId;
    final kind = _kind;
    if (pc == null || streamId == null || kind == null) return;
    _log.info(
      LogSource.webrtc,
      '[$serverId] ICE restart (percobaan ${_policy.iceRestarts})',
    );
    await _sendOffer(pc, streamId, kind, iceRestart: true);
  }

  Future<void> recreatePeer(MediaStream stream) async {
    final streamId = _streamId;
    final kind = _kind;
    if (streamId == null || kind == null) return;
    _log.info(
      LogSource.webrtc,
      '[$serverId] membuat ulang PeerConnection ($streamId)',
    );
    await _closePcOnly();
    _policy.onPeerRecreated();
    await _openPeer(streamId, stream, kind);
  }

  // -- Stats ----------------------------------------------------------------

  Future<void> _sendStats() async {
    final pc = _pc;
    final streamId = _streamId;
    if (pc == null || streamId == null || _statsBusy) return;
    _statsBusy = true;
    try {
      final reports = await pc.getStats();
      final sample = parseStats([
        for (final r in reports)
          StatsEntry(id: r.id, type: r.type, values: r.values),
      ], inbound: false);
      final payload = statsPayload(sample, _lastSample, streamId: streamId);
      _lastSample = sample;
      if (_pc != pc) return;
      conn.send(SignalMessage.stats(payload));
      onTransportLabel?.call(serverId, sample.label);
    } catch (e) {
      _log.debug(LogSource.webrtc, '[$serverId] getStats gagal: $e');
    } finally {
      _statsBusy = false;
    }
  }

  // -- Cleanup --------------------------------------------------------------

  Future<void> stopStream() async {
    final streamId = _streamId;
    if (streamId != null) {
      conn.send(SignalMessage.streamStop(streamId: streamId));
    }
    await closePeer();
  }

  Future<void> closePeer() async {
    _statsTimer?.cancel();
    _statsTimer = null;
    _lastSample = null;
    _kind = null;
    _policy.reset();
    await _closePcOnly();
    _streamId = null;
  }

  Future<void> _closePcOnly() async {
    _graceTimer?.cancel();
    _graceTimer = null;
    final pc = _pc;
    _pc = null;
    _senders.clear();
    if (pc == null) return;
    try {
      await pc.close();
    } catch (e) {
      _log.debug(LogSource.webrtc, '[$serverId] gagal menutup PC: $e');
    }
  }

  Map<String, dynamic> _buildRtcConfig() => {
    'iceServers': iceServers,
    'iceTransportPolicy': transportMode == TransportMode.relayOnly
        ? 'relay'
        : 'all',
    'sdpSemantics': 'unified-plan',
    'bundlePolicy': 'max-bundle',
    'rtcpMuxPolicy': 'require',
  };

  Future<void> dispose() async {
    _disposed = true;
    await closePeer();
  }
}
