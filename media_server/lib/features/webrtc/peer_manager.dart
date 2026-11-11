import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;

import '../../core/config/config_store.dart';
import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../content/content_registry.dart';
import '../devices/connected_device.dart';
import '../devices/device_registry.dart';
import '../relay/relay_manager.dart';
import '../stage/stage_sync.dart';
import 'ice_filter.dart';
import 'media_source.dart';
import 'renderer_pool.dart';
import 'rtc_stats.dart';
import 'sdp_utils.dart';
import 'stream_kind_registry.dart';

/// Satu PeerConnection per perangkat.
class _PeerSession {
  _PeerSession(this.deviceId, this.pc);

  final String deviceId;
  final RTCPeerConnection pc;

  /// streamId → sumber live milik perangkat ini.
  final Map<String, MediaSource> sources = {};

  /// streamId yang sedang dinegosiasikan (dipakai saat onTrack).
  String? pendingStreamId;

  /// Serialisasi negosiasi: satu offer pada satu waktu per perangkat.
  Future<void> chain = Future<void>.value();

  /// Sampel getStats sebelumnya (untuk bitrate/loss delta).
  RtcSample? lastSample;

  /// Mencegah getStats tumpang tindih bila pemanggilan lambat.
  bool statsBusy = false;

  /// Fingerprint DTLS offer terakhir; berubah berarti HP membuat PC baru.
  String? remoteFingerprint;

  /// Penutupan tertunda setelah PC `failed` (menunggu ICE restart dari HP).
  Timer? failTimer;

  void close() {
    failTimer?.cancel();
    pc.close();
  }
}

/// Manager PeerConnection server: satu PC per perangkat, multi-HP sejak awal.
class PeerManager {
  PeerManager(this.ref);

  final Ref ref;
  final Map<String, _PeerSession> _sessions = {};

  /// Jenis stream per sumber, disimpan di level manager (bukan di dalam sesi)
  /// karena `stream_started` tiba SEBELUM offer membuat sesi. Tanpa ini jenis
  /// share layar hilang dan `onTrack` keliru menebak `camera`.
  final StreamKindRegistry _kinds = StreamKindRegistry();

  bool _attached = false;
  Timer? _statsTimer;

  /// Waktu tunggu ICE restart dari HP sebelum PC `failed` dibuang.
  static const failedGrace = Duration(seconds: 20);

  /// Interval pembacaan getStats (docs/06: tiap 2 s).
  static const statsInterval = Duration(seconds: 2);

  AppLogger get _log => ref.read(loggerProvider.notifier);
  SignalingHub get _hub => ref.read(signalingHubProvider);

  int get sessionCount => _sessions.length;

  /// Daftarkan handler pesan ke hub.
  void attach() {
    if (_attached) return;
    _attached = true;
    _hub.registerHandler(MessageType.offer, _onOffer);
    _hub.registerHandler(MessageType.answer, _onAnswer);
    _hub.registerHandler(MessageType.ice, _onIce);
    _hub.registerHandler(MessageType.streamStarted, _onStreamStarted);
    _hub.registerHandler(MessageType.streamStop, _onStreamStop);
    _hub.onDisconnected.add(_onDeviceDisconnected);
    _statsTimer ??= Timer.periodic(statsInterval, (_) => _collectStats());
  }

  // -------------------------------------------------------------------------
  // Statistik (B10.2)
  // -------------------------------------------------------------------------

  /// Baca getStats tiap PC: transport aktif dari candidate-pair terpilih,
  /// bitrate/fps/loss dari inbound-rtp. Hasil ke DeviceRegistry.
  Future<void> _collectStats() async {
    for (final session in _sessions.values.toList()) {
      if (session.statsBusy) continue;
      session.statsBusy = true;
      try {
        final reports = await session.pc.getStats();
        final entries = [
          for (final r in reports)
            StatsEntry(id: r.id, type: r.type, values: r.values),
        ];
        final sample = parseStats(entries, inbound: true);
        final payload = statsPayload(sample, session.lastSample);
        session.lastSample = sample;
        if (_sessions[session.deviceId] != session) continue;
        ref
            .read(deviceRegistryProvider.notifier)
            .onStats(session.deviceId, payload);
      } catch (e) {
        _log.debug(
          LogSource.webrtc,
          'getStats gagal: $e',
          deviceId: session.deviceId,
        );
      } finally {
        session.statsBusy = false;
      }
    }
  }

  // -------------------------------------------------------------------------
  // Sesi
  // -------------------------------------------------------------------------

  Future<_PeerSession> _ensureSession(String deviceId) async {
    final existing = _sessions[deviceId];
    if (existing != null) return existing;

    final pc = await createPeerConnection(_buildRtcConfig());
    final session = _PeerSession(deviceId, pc);
    _sessions[deviceId] = session;

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      final mode = ref.read(configValueProvider).transportMode;
      if (!allowCandidate(candidate, mode)) {
        _log.debug(
          LogSource.webrtc,
          'candidate difilter (${mode.wire})',
          deviceId: deviceId,
        );
        return;
      }
      final streamId =
          session.pendingStreamId ??
          (session.sources.isEmpty ? null : session.sources.keys.first);
      final text = candidate.candidate;
      if (text == null || streamId == null) return;
      _hub.send(
        deviceId,
        SignalMessage.ice(
          streamId: streamId,
          candidate: text,
          sdpMid: candidate.sdpMid,
          sdpMLineIndex: candidate.sdpMLineIndex,
        ),
      );
    };

    pc.onTrack = (RTCTrackEvent event) {
      if (event.streams.isEmpty) return;
      final stream = event.streams.first;
      final streamId =
          session.pendingStreamId ??
          (session.sources.keys.isEmpty
              ? 'default'
              : session.sources.keys.first);
      final kind = _kinds.kindOf(deviceId, streamId);
      final source = MediaSource(
        sourceId: '$deviceId:$streamId',
        deviceId: deviceId,
        streamId: streamId,
        kind: kind,
        stream: stream,
      );
      session.sources[streamId] = source;
      ref.read(liveSourcesProvider.notifier).add(source);
      // Track audio bisa tiba setelah video — arahkan renderer ke snapshot
      // terbaru supaya track audio ikut bisa diatur (volume/mute).
      ref
          .read(rendererPoolProvider.notifier)
          .rebindSource(source.sourceId, source.stream);
      // Track audio yang benar-benar tiba → tandai stream punya audio di
      // registry perangkat (bukti track mic masuk ke server, bukan sekadar
      // klaim HP lewat `stream_started`).
      if (event.track.kind == 'audio') {
        ref
            .read(deviceRegistryProvider.notifier)
            .setStreamHasAudio(deviceId, streamId, true);
        _log.info(
          LogSource.webrtc,
          'track audio masuk untuk $streamId',
          deviceId: deviceId,
        );
      }
      ref
          .read(contentRegistryProvider.notifier)
          .addLive(
            sourceId: source.sourceId,
            type: contentTypeOf(kind),
            title: deviceId,
            deviceId: deviceId,
            streamId: streamId,
          );
      _log.info(
        LogSource.webrtc,
        'stream masuk: ${source.sourceId} (${kind.name})',
        deviceId: deviceId,
      );
      ref.read(stageSyncProvider).onSourceAdded(source.sourceId);
      // Bila PC ini hub, stream yang sama di-fan-out ke PC lain.
      ref.read(relayManagerProvider).onSourceAvailable(source);
    };

    pc.onConnectionState = (RTCPeerConnectionState state) {
      _log.debug(LogSource.webrtc, 'koneksi PC $state', deviceId: deviceId);
      switch (state) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          session.failTimer?.cancel();
          session.failTimer = null;
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
          // HP akan mencoba ICE restart di PC yang sama (B10.4); PC server
          // dipertahankan agar DTLS tetap cocok. Bila tidak pulih, buang.
          session.failTimer ??= Timer(failedGrace, () {
            if (_sessions[deviceId] != session) return;
            _log.warn(
              LogSource.webrtc,
              'PC gagal dan tidak pulih dalam ${failedGrace.inSeconds} s, ditutup',
              deviceId: deviceId,
            );
            _cleanupDevice(deviceId);
          });
        case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          if (_sessions[deviceId] == session) _cleanupDevice(deviceId);
        default:
          break;
      }
    };

    _log.info(LogSource.webrtc, 'PeerConnection dibuat', deviceId: deviceId);
    return session;
  }

  /// Susunan RTCConfiguration dari config server (docs/07).
  Map<String, dynamic> _buildRtcConfig() {
    final cfg = ref.read(configValueProvider);
    return {
      'iceServers': cfg.iceServers.map((s) => s.toJson()).toList(),
      'iceTransportPolicy': cfg.transportMode == TransportMode.relayOnly
          ? 'relay'
          : 'all',
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
      'iceCandidatePoolSize': 2,
    };
  }

  // -------------------------------------------------------------------------
  // Handler pesan
  // -------------------------------------------------------------------------

  Future<void> _onOffer(WsConnection conn, SignalMessage msg) async {
    final deviceId = conn.deviceId!;
    final streamId = msg.str('streamId')!;
    final sdp = msg.str('sdp');
    if (sdp == null) {
      conn.send(
        SignalMessage.error(
          code: ErrorCode.badMessage,
          message: 'sdp kosong',
          replyTo: msg.id,
        ),
      );
      return;
    }

    try {
      // Batas jumlah stream dari config (Fase 5, B5.2). Offer ulang untuk
      // stream yang sudah ada (ICE restart / reconnect) tidak dihitung.
      final maxStreams = ref.read(configValueProvider).maxStreams;
      final live = ref.read(liveSourcesProvider);
      final known = live.containsKey(SourceId.live(deviceId, streamId));
      if (!known && live.length >= maxStreams) {
        conn.send(
          SignalMessage.error(
            code: ErrorCode.limitReached,
            message: 'server sudah penuh ($maxStreams stream)',
            replyTo: msg.id,
          ),
        );
        _log.warn(
          LogSource.webrtc,
          'offer ditolak: batas stream tercapai',
          deviceId: deviceId,
        );
        return;
      }

      // HP membuat PeerConnection baru (fingerprint DTLS beda) → PC server
      // lama tidak bisa dipakai lagi. Slot stage aman karena grace period.
      final fingerprint = sdpFingerprint(sdp);
      final existing = _sessions[deviceId];
      if (existing != null &&
          existing.remoteFingerprint != null &&
          fingerprint != null &&
          existing.remoteFingerprint != fingerprint) {
        _log.info(
          LogSource.webrtc,
          'PC baru dari HP, PC server dibuat ulang',
          deviceId: deviceId,
        );
        _cleanupDevice(deviceId);
      }

      final session = await _ensureSession(deviceId);
      session.remoteFingerprint = fingerprint ?? session.remoteFingerprint;
      // Serialisasi: negosiasi berikutnya menunggu yang ini selesai.
      session.chain = session.chain.then(
        (_) => _answer(session, conn, streamId, sdp),
      );
      await session.chain;
    } catch (e, st) {
      _log.error(
        LogSource.webrtc,
        'gagal menjawab offer: $e\n$st',
        deviceId: deviceId,
      );
      conn.send(
        SignalMessage.error(
          code: ErrorCode.internal,
          message: 'gagal membuat answer',
          replyTo: msg.id,
        ),
      );
    }
  }

  Future<void> _answer(
    _PeerSession session,
    WsConnection conn,
    String streamId,
    String sdp,
  ) async {
    final pc = session.pc;
    session.pendingStreamId = streamId;
    await pc.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);
    final text = answer.sdp;
    if (text == null) {
      _log.error(
        LogSource.webrtc,
        'answer tanpa SDP',
        deviceId: session.deviceId,
      );
      return;
    }
    conn.send(SignalMessage.answer(streamId: streamId, sdp: text));
    _log.info(
      LogSource.webrtc,
      'answer dikirim ($streamId)',
      deviceId: session.deviceId,
    );
  }

  Future<void> _onAnswer(WsConnection conn, SignalMessage msg) async {
    // Server adalah answerer; answer dari client berarti renegosiasi
    // yang dimulai client (mis. ganti track).
    final deviceId = conn.deviceId!;
    final session = _sessions[deviceId];
    final sdp = msg.str('sdp');
    if (session == null || sdp == null) return;
    try {
      await session.pc.setRemoteDescription(
        RTCSessionDescription(sdp, 'answer'),
      );
    } catch (e) {
      _log.warn(
        LogSource.webrtc,
        'gagal set remote answer: $e',
        deviceId: deviceId,
      );
    }
  }

  Future<void> _onIce(WsConnection conn, SignalMessage msg) async {
    final deviceId = conn.deviceId!;
    final session = _sessions[deviceId];
    if (session == null) return;
    final candidate = msg.str('candidate');
    if (candidate == null) return;

    final mode = ref.read(configValueProvider).transportMode;
    if (!allowCandidateString(candidate, mode)) {
      _log.debug(
        LogSource.webrtc,
        'candidate remote difilter (${mode.wire})',
        deviceId: deviceId,
      );
      return;
    }
    try {
      await session.pc.addCandidate(
        RTCIceCandidate(
          candidate,
          msg.str('sdpMid'),
          msg.integer('sdpMLineIndex'),
        ),
      );
    } catch (e) {
      _log.warn(
        LogSource.webrtc,
        'gagal add candidate: $e',
        deviceId: deviceId,
      );
    }
  }

  Future<void> _onStreamStarted(WsConnection conn, SignalMessage msg) async {
    final deviceId = conn.deviceId!;
    final streamId = msg.str('streamId');
    if (streamId == null) return;
    final kind = StreamKind.fromWire(msg.str('kind')) ?? StreamKind.camera;
    // Disimpan di level manager: `stream_started` biasanya tiba sebelum offer
    // yang membuat sesi, jadi jenis tidak boleh ikut hilang bersama sesi.
    _kinds.record(deviceId, streamId, kind);
    _reconcileKind(deviceId, streamId, kind);
    // Simpan metadata stream — termasuk apakah HP mengirim audio — supaya UI
    // perangkat bisa menampilkan status audio dan debugging bisa memastikan
    // track mic benar-benar dikirim HP.
    ref
        .read(deviceRegistryProvider.notifier)
        .addStream(
          deviceId,
          ActiveStream(
            streamId: streamId,
            kind: kind,
            width: msg.integer('width'),
            height: msg.integer('height'),
            fps: msg.integer('fps'),
            hasAudio: msg.boolean('hasAudio') ?? false,
          ),
        );
    _log.info(
      LogSource.webrtc,
      'stream dimulai: $streamId (${kind.name}, '
      'audio: ${msg.boolean('hasAudio') ?? false})',
      deviceId: deviceId,
    );
  }

  /// Susun ulang jenis sumber yang sudah terlanjur dibuat dengan tebakan
  /// default (terjadi bila `onTrack` mendahului `stream_started`).
  void _reconcileKind(String deviceId, String streamId, StreamKind kind) {
    final sourceId = '$deviceId:$streamId';
    final existing = ref.read(liveSourcesProvider)[sourceId];
    if (existing == null || existing.kind == kind) return;
    ref.read(liveSourcesProvider.notifier).updateKind(sourceId, kind);
    ref
        .read(contentRegistryProvider.notifier)
        .addLive(
          sourceId: sourceId,
          type: contentTypeOf(kind),
          title: existing.deviceId,
          deviceId: existing.deviceId,
          streamId: streamId,
        );
    _log.info(
      LogSource.webrtc,
      'jenis sumber diperbarui: $sourceId -> ${kind.name}',
      deviceId: deviceId,
    );
  }

  Future<void> _onStreamStop(WsConnection conn, SignalMessage msg) async {
    final deviceId = conn.deviceId!;
    final streamId = msg.str('streamId');
    if (streamId == null) return;
    final session = _sessions[deviceId];
    session?.sources.remove(streamId);
    _kinds.remove(deviceId, streamId);
    final sourceId = '$deviceId:$streamId';
    ref.read(liveSourcesProvider.notifier).remove(sourceId);
    ref.read(contentRegistryProvider.notifier).remove(sourceId);
    ref.read(deviceRegistryProvider.notifier).removeStream(deviceId, streamId);
    ref.read(stageSyncProvider).onSourceLost(sourceId);
    ref.read(relayManagerProvider).onSourceLost(sourceId);
    _log.info(
      LogSource.webrtc,
      'stream dihentikan: $streamId',
      deviceId: deviceId,
    );
  }

  void _onDeviceDisconnected(String deviceId) {
    _cleanupDevice(deviceId);
  }

  void _cleanupDevice(String deviceId) {
    _kinds.removeDevice(deviceId);
    final session = _sessions.remove(deviceId);
    if (session == null) return;
    try {
      session.close();
    } catch (e) {
      _log.warn(LogSource.webrtc, 'gagal menutup PC: $e', deviceId: deviceId);
    }
    final registry = ref.read(liveSourcesProvider.notifier);
    for (final s in session.sources.values) {
      registry.remove(s.sourceId);
      ref.read(contentRegistryProvider.notifier).remove(s.sourceId);
      ref.read(rendererPoolProvider.notifier).releaseSource(s.sourceId);
      ref.read(stageSyncProvider).onSourceLost(s.sourceId);
      ref.read(relayManagerProvider).onSourceLost(s.sourceId);
    }
    _log.info(LogSource.webrtc, 'PeerConnection ditutup', deviceId: deviceId);
  }

  /// Tutup semua sesi (saat server berhenti).
  Future<void> closeAll() async {
    _statsTimer?.cancel();
    _statsTimer = null;
    for (final id in _sessions.keys.toList()) {
      _cleanupDevice(id);
    }
  }
}

final peerManagerProvider = Provider<PeerManager>((ref) {
  final pm = PeerManager(ref);
  ref.keepAlive();
  ref.onDispose(pm.closeAll);
  return pm;
});
