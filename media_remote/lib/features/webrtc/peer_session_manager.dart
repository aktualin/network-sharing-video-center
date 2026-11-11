import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../screen/screen_capture_service.dart';
import '../settings/settings_model.dart';
import '../signaling/connection_manager.dart';
import '../signaling/connection_state.dart';
import '../signaling/server_connection.dart';
import '../signaling/signaling_client.dart';
import 'capture_sizing.dart';
import 'hub_selector.dart';
import 'mic_capture.dart';
import 'peer_session.dart';

export 'capture_sizing.dart' show adaptiveHeight, adaptiveWidth;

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
    this.captureScale = CaptureScale.full,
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

  /// Skala/zoom output yang diminta user (100% / 75% / 50%).
  final CaptureScale captureScale;

  bool get isCamera => kind == StreamKind.camera;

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
    CaptureScale? captureScale,
  }) => PeerSessionManagerState(
    active: active ?? this.active,
    kind: kind ?? this.kind,
    streamId: streamId ?? this.streamId,
    cameraFront: cameraFront ?? this.cameraFront,
    micEnabled: micEnabled ?? this.micEnabled,
    error: clearError ? null : (error ?? this.error),
    transportLabels: transportLabels ?? this.transportLabels,
    resolutionPreset: resolutionPreset ?? this.resolutionPreset,
    captureScale: captureScale ?? this.captureScale,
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

    // Hub dipilih/dimatikan → ubah set PC tujuan (mesh ⇄ 1 hub).
    ref.listen<HubSelection>(hubSelectorProvider, (prev, next) {
      if (prev?.hubServerId == next.hubServerId) return;
      _log.info(
        LogSource.webrtc,
        next.relayActive
            ? 'relay aktif lewat ${next.hubServerId}, hanya 1 sesi media'
            : 'relay nonaktif, kembali ke mesh',
      );
      if (_localStream == null) return;
      _reconcileSessions();
      _syncCaptureHeight();
      unawaited(_applyEncoderScale(_currentEncoderScale()));
    });

    ref.onDispose(() async {
      await _disposeAll();
    });

    return const PeerSessionManagerState();
  }

  AppLogger get _log => ref.read(appLoggerProvider);

  MediaStream? get localStream => _localStream;

  /// Jumlah target encode yang dipakai untuk menghitung ukuran capture.
  ///
  /// Saat relay aktif HP hanya menge-encode **satu** kali (ke hub), jadi
  /// resolusi adaptif tidak boleh ikut turun hanya karena banyak PC
  /// terhubung — lihat [effectiveEncodeTargets].
  int get _encodeTargets => effectiveEncodeTargets(
    relayActive: ref.read(hubSelectorProvider).relayActive,
    pcCount: ref.read(connectionManagerProvider).connectedCount,
  );

  // -------------------------------------------------------------------------
  // Mulai / stop
  // -------------------------------------------------------------------------

  /// Mulai share kamera.
  ///
  /// [withMic] default mengikuti pengaturan tersimpan ([RemoteSettings].
  /// `micEnabled` di [PeerSessionManagerState.micEnabled]) — tab Pengaturan
  /// adalah sumber kebenaran, bukan hardcode.
  Future<bool> startCamera({bool front = true, bool? withMic}) async {
    final useMic = withMic ?? state.micEnabled;
    final granted = await _requestPermissions(camera: true, mic: useMic);
    if (!granted) {
      state = state.copyWith(error: 'Izin kamera/mikrofon ditolak');
      return false;
    }

    // Foreground service dulu supaya kamera tetap aktif saat HP di background
    // (Android 14+ butuh tipe `camera`).
    await _startForegroundService(mode: MediaShareMode.camera, withMic: useMic);

    final preset = state.resolutionPreset;
    final count = _encodeTargets;
    final w = adaptiveWidth(count, preset);
    final h = adaptiveHeight(count, preset);

    final constraints = <String, dynamic>{
      'audio': useMic,
      'video': videoConstraints(
        width: w,
        height: h,
        facingMode: front ? 'user' : 'environment',
      ),
    };

    try {
      final stream = await Helper.openCamera(constraints);
      return await _startStream(
        stream,
        kind: StreamKind.camera,
        cameraFront: front,
        micEnabled: useMic,
      );
    } catch (e) {
      _log.error(LogSource.webrtc, 'gagal membuka kamera: $e');
      state = state.copyWith(error: 'Gagal membuka kamera: $e');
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

  /// Mulai share layar.
  ///
  /// [withMic] default mengikuti pengaturan tersimpan
  /// ([PeerSessionManagerState.micEnabled]) — tab Pengaturan mengatur apakah
  /// audio mikrofon ikut dipakai, bukan hardcode `false`.
  Future<bool> startScreen({bool? withMic}) async {
    var useMic = withMic ?? state.micEnabled;
    if (useMic) {
      final granted = await _requestPermissions(camera: false, mic: true);
      if (!granted) {
        _log.warn(
          LogSource.screen,
          'izin mic ditolak, berbagi layar tanpa audio',
        );
        useMic = false;
      }
    }

    try {
      await const MediaForegroundService().start(
        mode: MediaShareMode.screen,
        withMic: useMic,
      );
    } on ScreenCaptureException catch (e) {
      _log.error(LogSource.screen, e.message);
      state = state.copyWith(error: e.message);
      return false;
    }

    try {
      final preset = state.resolutionPreset;
      final count = _encodeTargets;
      final w = adaptiveWidth(count, preset);
      final h = adaptiveHeight(count, preset);

      final stream = await navigator.mediaDevices.getDisplayMedia({
        'audio': useMic,
        'video': videoConstraints(width: w, height: h),
      });
      // `getDisplayMedia` di Android **tidak pernah** mengembalikan track
      // audio (`GetUserMediaImpl.getDisplayMedia` selalu mengisi array
      // `audioTracks` kosong). Kalau user minta mikrofon, mikrofon harus
      // dicapture terpisah lalu digabung ke stream yang sama.
      final hasMic = await _ensureMicTrack(stream, wantMic: useMic);
      final ok = await _startStream(
        stream,
        kind: StreamKind.screen,
        micEnabled: hasMic,
      );
      if (!ok) await const MediaForegroundService().stop();
      return ok;
    } catch (e) {
      _log.error(LogSource.screen, 'gagal menangkap layar: $e');
      state = state.copyWith(error: 'Gagal menangkap layar: $e');
      await const MediaForegroundService().stop();
      return false;
    }
  }

  /// Pastikan stream punya track audio (mikrofon).
  ///
  /// `getDisplayMedia` di Android selalu mengembalikan stream **video-only**
  /// — flag `audio: true` diabaikan (`GetUserMediaImpl.getDisplayMedia`
  /// selalu mengisi array `audioTracks` kosong). Karena itu mikrofon harus
  /// dicapture terpisah lewat `getUserMedia` dan track-nya digabung ke
  /// stream yang sama, supaya ikut ter-encode dan terkirim ke server.
  ///
  /// Mengembalikan true bila stream akhirnya punya track audio.
  Future<bool> _ensureMicTrack(
    MediaStream stream, {
    required bool wantMic,
  }) async {
    final plan = planMicCapture(
      wantMic: wantMic,
      existingAudioTracks: stream.getAudioTracks().length,
    );
    switch (plan) {
      case MicCapturePlan.alreadyHasAudio:
        return true;
      case MicCapturePlan.skip:
        return false;
      case MicCapturePlan.captureAndAttach:
        break;
    }
    try {
      final mic = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': false,
      });
      final track = mic.getAudioTracks().firstOrNull;
      if (track == null) {
        _log.warn(LogSource.screen, 'microfon tidak menghasilkan track audio');
        return false;
      }
      await stream.addTrack(track);
      _log.info(LogSource.screen, 'track mikrofon digabung ke stream layar');
      return true;
    } catch (e) {
      _log.error(LogSource.screen, 'gagal menangkap mikrofon: $e');
      state = state.copyWith(error: 'Gagal menangkap mikrofon: $e');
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

    // Buka satu PeerSession per server tujuan. Saat relay aktif tujuannya
    // hanya hub — HP tetap 1 encoder, seberapa pun banyak PC terhubung.
    final targets = _targets();
    var anyOk = false;
    for (final conn in targets) {
      final ok = await _openSessionFor(conn, stream, streamId, kind);
      if (ok) anyOk = true;
    }

    return anyOk || targets.isEmpty;
  }

  /// Server yang harus dibuka sesi medianya sekarang.
  List<ServerConnection> _targets() {
    final mgr = ref.read(connectionManagerProvider.notifier);
    final connected = [
      for (final c in mgr.activeConnections)
        if (c.isConnected) c,
    ];
    final byId = {for (final c in connected) c.serverId: c};
    final ids = sessionTargets(
      connected: byId.keys,
      hubServerId: ref.read(hubSelectorProvider).hubServerId,
    );
    return [for (final id in ids) ?byId[id]];
  }

  Future<bool> _openSessionFor(
    ServerConnection conn,
    MediaStream stream,
    String streamId,
    StreamKind kind,
  ) async {
    // Jaga-jaga: saat relay aktif, hanya hub yang boleh punya sesi media.
    final hubId = ref.read(hubSelectorProvider).hubServerId;
    if (hubId != null && conn.serverId != hubId) {
      _log.debug(
        LogSource.webrtc,
        'relay aktif, lewati ${conn.serverId} (hub: $hubId)',
      );
      return false;
    }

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

    // Tinggi capture harus diketahui sebelum PC dibuat, supaya skala yang
    // langsung dipasang di encoder sudah benar.
    session.setCaptureHeight(_captureHeight);

    final ok = await session.startStream(
      stream,
      streamId: streamId,
      kind: kind,
    );
    // PC baru harus langsung memakai skala yang sama dengan PC lain.
    if (ok) await _applyEncoderScale(_currentEncoderScale());
    return ok;
  }

  /// Faktor downscale encoder yang berlaku untuk mode share sekarang.
  double _currentEncoderScale() {
    final kind = _kind;
    if (kind == null) return 1.0;
    return planCapture(
      kind: kind,
      preset: state.resolutionPreset,
      scale: state.captureScale,
      pcCount: _encodeTargets,
    ).encoderScaleDown;
  }

  /// Tinggi capture yang dikontrol HP (kamera saja).
  ///
  /// Dipakai untuk menerjemahkan `scaleDown` dari server — server menghitung
  /// relatif terhadap 1080p, sementara capture HP bisa sudah 480p.
  int? get _captureHeight {
    final kind = _kind;
    if (kind != StreamKind.camera) return null;
    final count = _encodeTargets;
    return adaptiveHeight(count, state.resolutionPreset);
  }

  /// Beri tahu semua sesi tentang tinggi capture saat ini.
  void _syncCaptureHeight() {
    final h = _captureHeight;
    for (final session in _sessions.values) {
      session.setCaptureHeight(h);
    }
  }

  Future<void> stop() async {
    await _disposeAll();
    // Selalu matikan foreground service, apa pun modenya (no-op bila tak aktif).
    await const MediaForegroundService().stop();
    // Pilihan resolusi adalah preferensi user — bertahan setelah stop.
    state = PeerSessionManagerState(
      resolutionPreset: state.resolutionPreset,
      captureScale: state.captureScale,
    );
  }

  Future<bool> switchCamera() async {
    final kind = _kind;
    final stream = _localStream;
    if (kind != StreamKind.camera || stream == null) return false;

    final nextFront = !state.cameraFront;
    try {
      final preset = state.resolutionPreset;
      final count = _encodeTargets;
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
      _log.info(
        LogSource.webrtc,
        'kamera diganti ke ${nextFront ? 'depan' : 'belakang'}',
      );
      return true;
    } catch (e) {
      _log.error(LogSource.webrtc, 'gagal ganti kamera: $e');
      state = state.copyWith(error: 'Gagal mengganti kamera: $e');
      return false;
    }
  }

  Future<void> setMicEnabled(bool enabled) async {
    // Selalu catat maksud user di state (dipakai share berikutnya), lalu
    // bila stream aktif, langsung terapkan ke track.
    state = state.copyWith(micEnabled: enabled);
    final track = _localStream?.getAudioTracks().firstOrNull;
    if (track == null) return;
    track.enabled = enabled;
  }

  void setResolutionPreset(ResolutionPreset preset) {
    state = state.copyWith(resolutionPreset: preset);
  }

  /// Terapkan seluruh pengaturan (dipakai saat aplikasi dibuka ulang).
  void applySettings(RemoteSettings settings) {
    state = state.copyWith(
      resolutionPreset: settings.resolutionPreset,
      captureScale: settings.captureScale,
      micEnabled: settings.micEnabled,
    );
  }

  /// Terapkan constraint resolusi ke video track yang sedang aktif.
  ///
  /// Preset selalu disimpan di state, walau belum ada stream aktif — supaya
  /// capture berikutnya langsung memakai resolusi yang dipilih.
  ///
  /// Catatan: `MediaStreamTrack.applyConstraints` di flutter_webrtc **tidak**
  /// mengubah ukuran frame (hanya `volume` yang diproses), jadi untuk
  /// kamera capture dibuka ulang pada ukuran baru, dan untuk layar
  /// perubahan diterapkan lewat encoder (`scaleResolutionDownBy`).
  Future<void> applyResolutionConstraints(ResolutionPreset preset) async {
    state = state.copyWith(resolutionPreset: preset);
    final kind = _kind;
    if (kind == null) return;
    final plan = planCapture(
      kind: kind,
      preset: preset,
      scale: state.captureScale,
      pcCount: _encodeTargets,
    );
    if (plan.reopenCapture) {
      await _reopenCamera(
        width: plan.captureWidth!,
        height: plan.captureHeight!,
      );
    }
    _syncCaptureHeight();
    await _applyEncoderScale(plan.encoderScaleDown);
    _log.info(
      LogSource.webrtc,
      'resolusi diubah → ${preset.name} (${plan.captureWidth ?? '-'}x${plan.captureHeight ?? '-'}), '
      'skala encoder ${plan.encoderScaleDown.toStringAsFixed(2)}',
    );
  }

  /// Ubah preset resolusi dari sisi user.
  ///
  /// Dua efek: (1) ukuran capture lokal benar-benar berubah — kamera dibuka
  /// ulang pada ukuran baru, layar diturunkan lewat encoder — supaya HP
  /// benar-benar mengirim pada resolusi itu, (2) `resolution_request`
  /// dikirim ke semua server (R→S) supaya server tidak mengalokasikan
  /// bitrate untuk resolusi yang tidak dikirim — misalnya HP 480p tidak
  /// perlu profil `high` 3.5 Mbps.
  Future<void> setResolution(ResolutionPreset preset) async {
    await applyResolutionConstraints(preset);
    ref
        .read(connectionManagerProvider.notifier)
        .broadcast(SignalMessage.resolutionRequest(preset: preset));
    _log.info(LogSource.webrtc, 'resolusi diminta ke server: ${preset.name}');
  }

  /// Ubah skala/zoom output dari sisi user (100% / 75% / 50%).
  ///
  /// Berlaku untuk semua mode share dan untuk **semua** PC tujuan: faktor
  /// `scaleResolutionDownBy` dipasang di encoder tiap PeerSession.
  Future<void> setCaptureScale(CaptureScale scale) async {
    state = state.copyWith(captureScale: scale);
    final kind = _kind;
    if (kind == null) return;
    final plan = planCapture(
      kind: kind,
      preset: state.resolutionPreset,
      scale: scale,
      pcCount: _encodeTargets,
    );
    await _applyEncoderScale(plan.encoderScaleDown);
    _log.info(
      LogSource.webrtc,
      'skala output diubah → ${scale.label} (encoder ${plan.encoderScaleDown.toStringAsFixed(2)})',
    );
  }

  /// Terapkan skala tanpa logika tambahan (dipakai saat memuat pengaturan).
  Future<void> applyCaptureScale(CaptureScale scale) async {
    await setCaptureScale(scale);
  }

  /// Pasang faktor downscale di encoder semua PeerSession (semua PC tujuan).
  Future<void> _applyEncoderScale(double scaleDown) async {
    for (final session in _sessions.values) {
      await session.applyUserScale(scaleDown);
    }
  }

  /// Buka ulang kamera pada ukuran baru dan ganti track di semua PC.
  ///
  /// Tidak ada renegosiasi: `replaceTrack` cukup, karena SDP tidak berubah
  /// (video track tetap satu, resolusinya hanya ikut capture).
  Future<void> _reopenCamera({required int width, required int height}) async {
    final stream = _localStream;
    if (stream == null) return;
    final front = state.cameraFront;
    try {
      final newStream = await Helper.openCamera({
        'audio': false,
        'video': videoConstraints(
          width: width,
          height: height,
          facingMode: front ? 'user' : 'environment',
        ),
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
      _log.info(LogSource.webrtc, 'kamera dibuka ulang pada ${width}x$height');
    } catch (e) {
      _log.error(LogSource.webrtc, 'gagal membuka ulang kamera: $e');
      state = state.copyWith(error: 'Gagal mengubah ukuran: $e');
    }
  }

  // -------------------------------------------------------------------------
  // Reaksi terhadap perubahan koneksi
  // -------------------------------------------------------------------------

  void _onConnectionsChanged(
    ConnectionManagerState? prev,
    ConnectionManagerState next,
  ) {
    // `next` tidak dipakai: target dihitung ulang dari state koneksi terkini
    // (`ConnectionManager`), jadi cukup tahu ada perubahan.
    _reconcileSessions(prev: prev);
  }

  /// Samakan set `PeerSession` dengan set PC tujuan saat ini.
  ///
  /// Dipanggil saat koneksi berubah **dan** saat hub dipilih/dimatikan,
  /// sehingga perpindahan mesh ⇄ relay tidak meninggalkan sesi menggantung.
  void _reconcileSessions({ConnectionManagerState? prev}) {
    final stream = _localStream;
    final streamId = _streamId;
    final kind = _kind;
    if (stream == null || streamId == null || kind == null) return;

    final targets = _targets();
    final targetIds = {for (final c in targets) c.serverId};

    // Sesi yang bukan target lagi (mis. setelah hub dipilih) ditutup.
    for (final serverId in _sessions.keys.toList()) {
      if (targetIds.contains(serverId)) continue;
      _log.info(
        LogSource.webrtc,
        'tutup sesi media ke $serverId (bukan target relay)',
      );
      _closeSession(serverId);
    }

    for (final conn in targets) {
      final existing = _sessions[conn.serverId];
      if (existing == null) {
        _log.info(LogSource.webrtc, 'buka sesi media ke ${conn.serverId}');
        unawaited(_openSessionFor(conn, stream, streamId, kind));
        continue;
      }
      // Koneksi dibuat ulang (objek baru) atau baru pulih dari putus →
      // PC lama tidak bisa dipakai lagi.
      final justReconnected =
          prev != null &&
          prev.connections[conn.serverId]?.phase != ConnectionPhase.connected;
      if (existing.conn != conn || justReconnected) {
        _log.info(
          LogSource.webrtc,
          'server ${conn.serverId} reconnect, buat ulang PC',
        );
        unawaited(existing.recreatePeer(stream));
      }
    }
  }

  void _closeSession(String serverId) {
    final session = _sessions.remove(serverId);
    if (session == null) return;
    final conn = ref
        .read(connectionManagerProvider.notifier)
        .connection(serverId);
    if (conn != null) {
      conn.removeHandler(MessageType.answer);
      conn.removeHandler(MessageType.ice);
      conn.removeHandler(MessageType.qualityRequest);
    }
    unawaited(session.dispose());
  }

  Future<void> _disposeAll() async {
    for (final entry in _sessions.entries) {
      final conn = ref
          .read(connectionManagerProvider.notifier)
          .connection(entry.key);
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

  Future<bool> _requestPermissions({
    required bool camera,
    required bool mic,
  }) async {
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
    NotifierProvider<PeerSessionManager, PeerSessionManagerState>(
      PeerSessionManager.new,
    );
