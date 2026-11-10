import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../screen/screen_capture_service.dart';
import '../signaling/connection_manager.dart';
import '../signaling/connection_state.dart';
import '../signaling/server_connection.dart';
import '../signaling/signaling_client.dart';
import 'peer_session.dart';

/// Resolusi adaptif berdasarkan jumlah koneksi aktif.
///
/// `auto` turun resolusi seiring bertambahnya jumlah PC yang menerima stream
/// supaya total bitrate tetap wajar di jaringan lokal.
int adaptiveWidth(int pcCount, ResolutionPreset preset) {
  if (preset != ResolutionPreset.auto) return preset.width;
  if (pcCount <= 2) return 1280; // 720p
  if (pcCount <= 4) return 960; // ~540p
  return 640; // 480p (5+ PC)
}

int adaptiveHeight(int pcCount, ResolutionPreset preset) {
  if (preset != ResolutionPreset.auto) return preset.height;
  if (pcCount <= 2) return 720;
  if (pcCount <= 4) return 540;
  return 480;
}

/// State gabungan semua PeerSession.
class PeerSessionManagerState {
  const PeerSessionManagerState({
    this.active = false,
    this.kind,
    this.streamId,
    this.cameraFront = true,
    this.micEnabled = true,
    this.error,
    this.transportLabels = const {},
    this.resolutionPreset = ResolutionPreset.auto,
  });

  final bool active;
  final StreamKind? kind;
  final String? streamId;
  final bool cameraFront;
  final bool micEnabled;
  final String? error;

  /// Transport aktif per server (`serverId` → label).
  final Map<String, String?> transportLabels;

  final ResolutionPreset resolutionPreset;

  bool get isCamera => kind == StreamKind.camera;
  bool get isMic => kind == StreamKind.mic;

  /// Label transport dari koneksi primary (backward compat).
  String? get transportLabel =>
      transportLabels.isNotEmpty ? transportLabels.values.first : null;

  PeerSessionManagerState copyWith({
    bool? active,
    StreamKind? kind,
    String? streamId,
    bool? cameraFront,
    bool? micEnabled,
    String? error,
    bool clearError = false,
    Map<String, String?>? transportLabels,
    ResolutionPreset? resolutionPreset,
  }) =>
      PeerSessionManagerState(
        active: active ?? this.active,
        kind: kind ?? this.kind,
        streamId: streamId ?? this.streamId,
        cameraFront: cameraFront ?? this.cameraFront,
        micEnabled: micEnabled ?? this.micEnabled,
        error: clearError ? null : (error ?? this.error),
        transportLabels: transportLabels ?? this.transportLabels,
        resolutionPreset: resolutionPreset ?? this.resolutionPreset,
      );
}

/// Mengelola satu [PeerSession] per server yang terhubung.
///
/// Satu [MediaStream] dibagikan ke semua PC — libwebrtc yang menangani
/// encode per-PC di native layer.
class PeerSessionManager extends Notifier<PeerSessionManagerState> {
  final Map<String, PeerSession> _sessions = {};
  MediaStream? _localStream;
  String? _streamId;
  StreamKind? _kind;

  @override
  PeerSessionManagerState build() {
    ref.keepAlive();

    // Saat ada server baru terhubung, kirim stream yang sedang aktif.
    ref.listen<ConnectionManagerState>(connectionManagerProvider, (prev, next) {
      _onConnectionsChanged(prev, next);
    });

    ref.onDispose(() async {
      await _disposeAll();
    });

    return const PeerSessionManagerState();
  }

  AppLogger get _log => ref.read(appLoggerProvider);

  MediaStream? get localStream => _localStream;

  // -------------------------------------------------------------------------
  // Mulai / stop
  // -------------------------------------------------------------------------

  Future<bool> startCamera({bool front = true, bool withMic = true}) async {
    final granted = await _requestPermissions(camera: true, mic: withMic);
    if (!granted) {
      state = state.copyWith(error: 'Izin kamera/mikrofon ditolak');
      return false;
    }

    // Foreground service dulu supaya kamera tetap aktif saat HP di background
    // (Android 14+ butuh tipe `camera`).
    await _startForegroundService(mode: MediaShareMode.camera, withMic: withMic);

    final preset = state.resolutionPreset;
    final count = ref.read(connectionManagerProvider).connectedCount;
    final w = adaptiveWidth(count, preset);
    final h = adaptiveHeight(count, preset);

    final constraints = <String, dynamic>{
      'audio': withMic,
      'video': {
        'facingMode': front ? 'user' : 'environment',
        'width': {'ideal': w},
        'height': {'ideal': h},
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
      await const MediaForegroundService().stop();
      return false;
    }
  }

  Future<bool> startMic() async {
    final granted = await _requestPermissions(camera: false, mic: true);
    if (!granted) {
      state = state.copyWith(error: 'Izin mikrofon ditolak');
      return false;
    }
    // Foreground service dulu supaya audio tetap terkirim saat HP di background.
    await _startForegroundService(mode: MediaShareMode.mic, withMic: true);
    try {
      final stream = await Helper.openCamera({'audio': true, 'video': false});
      return await _startStream(stream, kind: StreamKind.mic, micEnabled: true);
    } catch (e) {
      _log.error(LogSource.webrtc, 'gagal membuka mikrofon: $e');
      state = state.copyWith(error: 'Gagal membuka mikrofon: $e');
      await const MediaForegroundService().stop();
      return false;
    }
  }

  /// Mulai foreground service; kegagalan tidak fatal (share tetap jalan di
  /// foreground, hanya tidak bertahan saat background).
  Future<void> _startForegroundService({
    required MediaShareMode mode,
    required bool withMic,
  }) async {
    try {
      await const MediaForegroundService().start(mode: mode, withMic: withMic);
    } on ScreenCaptureException catch (e) {
      _log.warn(LogSource.screen, 'foreground service gagal: ${e.message}');
    }
  }

  Future<bool> startScreen({bool withMic = false}) async {
    var useMic = withMic;
    if (useMic) {
      final granted = await _requestPermissions(camera: false, mic: true);
      if (!granted) {
        _log.warn(LogSource.screen, 'izin mic ditolak, berbagi layar tanpa audio');
        useMic = false;
      }
    }

    try {
      await const MediaForegroundService()
          .start(mode: MediaShareMode.screen, withMic: useMic);
    } on ScreenCaptureException catch (e) {
      _log.error(LogSource.screen, e.message);
      state = state.copyWith(error: e.message);
      return false;
    }

    try {
      final preset = state.resolutionPreset;
      final count = ref.read(connectionManagerProvider).connectedCount;
      final w = adaptiveWidth(count, preset);
      final h = adaptiveHeight(count, preset);

      final stream = await navigator.mediaDevices.getDisplayMedia({
        'audio': useMic,
        'video': {
          'width': {'ideal': w},
          'height': {'ideal': h},
          'frameRate': {'ideal': 30},
        },
      });
      final ok = await _startStream(stream, kind: StreamKind.screen, micEnabled: useMic);
      if (!ok) await const MediaForegroundService().stop();
      return ok;
    } catch (e) {
      _log.error(LogSource.screen, 'gagal menangkap layar: $e');
      state = state.copyWith(error: 'Gagal menangkap layar: $e');
      await const MediaForegroundService().stop();
      return false;
    }
  }

  Future<bool> _startStream(
    MediaStream stream, {
    required StreamKind kind,
    bool cameraFront = true,
    bool micEnabled = false,
  }) async {
    await _disposeAll();

    final streamId = const Uuid().v4();
    _streamId = streamId;
    _localStream = stream;
    _kind = kind;

    state = state.copyWith(
      active: true,
      kind: kind,
      streamId: streamId,
      cameraFront: cameraFront,
      micEnabled: micEnabled,
      transportLabels: const {},
      clearError: true,
    );

    // Buka satu PeerSession per server yang terhubung.
    final mgr = ref.read(connectionManagerProvider.notifier);
    var anyOk = false;
    for (final conn in mgr.activeConnections) {
      if (!conn.isConnected) continue;
      final ok = await _openSessionFor(conn, stream, streamId, kind);
      if (ok) anyOk = true;
    }

    return anyOk || mgr.activeConnections.isEmpty;
  }

  Future<bool> _openSessionFor(
    ServerConnection conn,
    MediaStream stream,
    String streamId,
    StreamKind kind,
  ) async {
    final cfg = ref.read(remoteConfigProvider);
    final session = PeerSession(
      serverId: conn.serverId,
      conn: conn,
      log: _log,
      transportMode: cfg.transportMode,
      iceServers: cfg.iceServers,
      onTransportLabel: (serverId, label) {
        final labels = Map<String, String?>.from(state.transportLabels);
        labels[serverId] = label;
        state = state.copyWith(transportLabels: labels);
      },
    );

    _sessions[conn.serverId] = session;

    // Pasang handler pesan ke koneksi ini.
    conn.on(MessageType.answer, session.onAnswer);
    conn.on(MessageType.ice, session.onIce);
    conn.on(MessageType.qualityRequest, session.onQualityRequest);

    return session.startStream(stream, streamId: streamId, kind: kind);
  }

  Future<void> stop() async {
    await _disposeAll();
    // Selalu matikan foreground service, apa pun modenya (no-op bila tak aktif).
    await const MediaForegroundService().stop();
    // Pilihan resolusi adalah preferensi user — bertahan setelah stop.
    state = PeerSessionManagerState(resolutionPreset: state.resolutionPreset);
  }

  Future<bool> switchCamera() async {
    final kind = _kind;
    final stream = _localStream;
    if (kind != StreamKind.camera || stream == null) return false;

    final nextFront = !state.cameraFront;
    try {
      final preset = state.resolutionPreset;
      final count = ref.read(connectionManagerProvider).connectedCount;
      final sw = adaptiveWidth(count, preset);
      final sh = adaptiveHeight(count, preset);
      final newStream = await Helper.openCamera({
        'audio': false,
        'video': {
          'facingMode': nextFront ? 'user' : 'environment',
          'width': {'ideal': sw},
          'height': {'ideal': sh},
        },
      });
      final newTrack = newStream.getVideoTracks().first;

      // Ganti track di semua PeerSession tanpa renegosiasi.
      for (final session in _sessions.values) {
        final pc = session.pc;
        if (pc == null) continue;
        final senders = await pc.getSenders();
        for (final s in senders) {
          if (s.track?.kind == 'video') {
            await s.replaceTrack(newTrack);
          }
        }
      }

      final old = stream.getVideoTracks().firstOrNull;
      if (old != null) {
        stream.removeTrack(old);
        await old.stop();
      }
      stream.addTrack(newTrack);
      state = state.copyWith(cameraFront: nextFront);
      _log.info(LogSource.webrtc, 'kamera diganti ke ${nextFront ? 'depan' : 'belakang'}');
      return true;
    } catch (e) {
      _log.error(LogSource.webrtc, 'gagal ganti kamera: $e');
      state = state.copyWith(error: 'Gagal mengganti kamera: $e');
      return false;
    }
  }

  Future<void> setMicEnabled(bool enabled) async {
    final track = _localStream?.getAudioTracks().firstOrNull;
    if (track == null) return;
    track.enabled = enabled;
    state = state.copyWith(micEnabled: enabled);
  }

  void setResolutionPreset(ResolutionPreset preset) {
    state = state.copyWith(resolutionPreset: preset);
  }

  /// Terapkan constraint resolusi ke video track yang sedang aktif.
  ///
  /// Preset selalu disimpan di state, walau belum ada stream aktif — supaya
  /// capture berikutnya langsung memakai resolusi yang dipilih.
  Future<void> applyResolutionConstraints(ResolutionPreset preset) async {
    state = state.copyWith(resolutionPreset: preset);
    final stream = _localStream;
    if (stream == null) return;
    final count = ref.read(connectionManagerProvider).connectedCount;
    final w = adaptiveWidth(count, preset);
    final h = adaptiveHeight(count, preset);
    final tracks = stream.getVideoTracks();
    for (final t in tracks) {
      try {
        await t.applyConstraints({
          'width': {'ideal': w},
          'height': {'ideal': h},
        });
      } catch (e) {
        _log.warn(LogSource.webrtc, 'applyConstraints gagal: $e');
      }
    }
    _log.info(LogSource.webrtc, 'resolusi diubah → ${preset.name} (${w}x$h)');
  }

  /// Ubah preset resolusi dari sisi user.
  ///
  /// Dua efek: (1) constraint lokal berubah supaya HP benar-benar menangkap
  /// pada resolusi itu, (2) `resolution_request` dikirim ke semua server
  /// (R→S) supaya server tidak mengalokasikan bitrate untuk resolusi yang
  /// tidak dikirim — misalnya HP 480p tidak perlu profil `high` 3.5 Mbps.
  Future<void> setResolution(ResolutionPreset preset) async {
    await applyResolutionConstraints(preset);
    ref.read(connectionManagerProvider.notifier).broadcast(
          SignalMessage.resolutionRequest(preset: preset),
        );
    _log.info(LogSource.webrtc, 'resolusi diminta ke server: ${preset.name}');
  }

  // -------------------------------------------------------------------------
  // Reaksi terhadap perubahan koneksi
  // -------------------------------------------------------------------------

  void _onConnectionsChanged(
    ConnectionManagerState? prev,
    ConnectionManagerState next,
  ) {
    final stream = _localStream;
    final streamId = _streamId;
    final kind = _kind;
    if (stream == null || streamId == null || kind == null) return;

    final prevIds = prev?.connections.keys.toSet() ?? {};
    final nextIds = next.connections.keys.toSet();

    // Server baru yang belum punya sesi → buka sesi.
    for (final serverId in nextIds.difference(prevIds)) {
      final status = next.connections[serverId];
      if (status?.phase == ConnectionPhase.connected) {
        final conn =
            ref.read(connectionManagerProvider.notifier).connection(serverId);
        if (conn != null && !_sessions.containsKey(serverId)) {
          _log.info(LogSource.webrtc, 'server baru terhubung, kirim stream ke $serverId');
          unawaited(_openSessionFor(conn, stream, streamId, kind));
        }
      }
    }

    // Server yang reconnect — PC dibuat ulang jika sudah ada di sessions.
    for (final serverId in nextIds.intersection(prevIds)) {
      final prevStatus = prev?.connections[serverId];
      final nextStatus = next.connections[serverId];
      if (prevStatus?.phase != ConnectionPhase.connected &&
          nextStatus?.phase == ConnectionPhase.connected) {
        final conn =
            ref.read(connectionManagerProvider.notifier).connection(serverId);
        if (conn != null) {
          final existing = _sessions[serverId];
          if (existing != null) {
            _log.info(
                LogSource.webrtc, 'server $serverId reconnect, buat ulang PC');
            unawaited(existing.recreatePeer(stream));
          } else {
            unawaited(_openSessionFor(conn, stream, streamId, kind));
          }
        }
      }
    }

    // Server yang hilang → tutup sesi.
    for (final serverId in prevIds.difference(nextIds)) {
      _closeSession(serverId);
    }
  }

  void _closeSession(String serverId) {
    final session = _sessions.remove(serverId);
    if (session == null) return;
    final conn = ref.read(connectionManagerProvider.notifier).connection(serverId);
    if (conn != null) {
      conn.removeHandler(MessageType.answer);
      conn.removeHandler(MessageType.ice);
      conn.removeHandler(MessageType.qualityRequest);
    }
    unawaited(session.dispose());
  }
  Future<void> _disposeAll() async {
    for (final entry in _sessions.entries) {
      final conn =
          ref.read(connectionManagerProvider.notifier).connection(entry.key);
      if (conn != null) {
        conn.removeHandler(MessageType.answer);
        conn.removeHandler(MessageType.ice);
        conn.removeHandler(MessageType.qualityRequest);
      }
      await entry.value.dispose();
    }
    _sessions.clear();
    final stream = _localStream;
    _localStream = null;
    _streamId = null;
    _kind = null;
    if (stream != null) {
      for (final track in stream.getTracks()) {
        try {
          await track.stop();
        } catch (_) {}
      }
    }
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
}

final peerSessionManagerProvider =
    NotifierProvider<PeerSessionManager, PeerSessionManagerState>(PeerSessionManager.new);
