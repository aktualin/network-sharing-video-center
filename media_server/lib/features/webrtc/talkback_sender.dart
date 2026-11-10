import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;
import 'package:uuid/uuid.dart';

import '../../core/config/config_store.dart';
import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../devices/device_registry.dart';

/// State talkback per perangkat.
class TalkbackSenderState {
  const TalkbackSenderState({
    this.active = false,
    this.deviceCount = 0,
    this.error,
  });

  final bool active;
  final int deviceCount;
  final String? error;
}

/// Satu sesi talkback ke satu perangkat HP.
class _TalkbackPeer {
  _TalkbackPeer({required this.deviceId, required this.streamId});

  final String deviceId;
  final String streamId;
  RTCPeerConnection? _pc;

  Future<void> init(
    WsConnection conn,
    MediaStream stream,
    List<Map<String, dynamic>> iceServers,
  ) async {
    _pc = await createPeerConnection({'iceServers': iceServers});

    _pc!.onIceCandidate = (c) {
      conn.send(SignalMessage.talkbackIce(
        streamId: streamId,
        candidate: c.candidate ?? '',
        sdpMid: c.sdpMid,
        sdpMLineIndex: c.sdpMLineIndex,
      ));
    };

    for (final t in stream.getAudioTracks()) {
      await _pc!.addTrack(t, stream);
    }

    final offer = await _pc!.createOffer({'offerToReceiveAudio': false});
    await _pc!.setLocalDescription(offer);

    conn.send(SignalMessage.talkbackOffer(streamId: streamId, sdp: offer.sdp ?? ''));
  }

  Future<void> handleAnswer(String sdp) async {
    await _pc?.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
  }

  Future<void> handleIce(SignalMessage msg) async {
    final c = msg.str('candidate') ?? '';
    if (c.isEmpty) return;
    await _pc?.addCandidate(
        RTCIceCandidate(c, msg.str('sdpMid'), msg.integer('sdpMLineIndex')));
  }

  Future<void> dispose() async {
    await _pc?.close();
    _pc = null;
  }
}

/// Mengelola talkback keluar ke HP yang terkoneksi.
///
/// Server capture mic-nya sendiri dan kirim ke semua HP yang sedang terhubung
/// ketika operator mengaktifkan talkback.
class TalkbackSender extends Notifier<TalkbackSenderState> {
  MediaStream? _micStream;
  final Map<String, _TalkbackPeer> _peers = {};

  @override
  TalkbackSenderState build() {
    ref.keepAlive();
    ref.onDispose(_stop);
    return const TalkbackSenderState();
  }

  AppLogger get _log => ref.read(loggerProvider.notifier);

  Future<void> start() async {
    if (state.active) return;

    // Server di macOS dev: hanya log, tidak akses mic asli.
    if (!Platform.isWindows) {
      _log.info(LogSource.webrtc, 'talkback: macOS dev — simulasi (mic tidak dibuka)');
      state = TalkbackSenderState(active: true, deviceCount: 0);
      return;
    }

    try {
      _micStream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': false,
      });
    } catch (e) {
      _log.error(LogSource.webrtc, 'gagal membuka mic server: $e');
      state = TalkbackSenderState(error: 'Gagal buka mic: $e');
      return;
    }

    state = const TalkbackSenderState(active: true, deviceCount: 0);
    _log.info(LogSource.webrtc, 'talkback dimulai');

    final hub = ref.read(signalingHubProvider);
    hub.registerHandler(MessageType.talkbackAnswer, _handleAnswer);
    hub.registerHandler(MessageType.talkbackIce, _handleIce);

    // Kirim ke semua HP yang sudah terhubung.
    await _pushToAllDevices();
  }

  Future<void> _pushToAllDevices() async {
    final devices = ref.read(deviceRegistryProvider);
    final hub = ref.read(signalingHubProvider);
    final cfg = ref.read(configValueProvider);
    final iceServers = cfg.iceServers.map((e) => e.toJson()).toList();
    final stream = _micStream;
    if (stream == null) return;

    for (final d in devices.values.where((d) => d.online)) {
      final conn = hub.connectionOf(d.deviceId);
      if (conn == null) continue;
      final streamId = const Uuid().v4();
      final peer = _TalkbackPeer(deviceId: d.deviceId, streamId: streamId);
      _peers[d.deviceId] = peer;
      await peer.init(conn, stream, iceServers);
    }

    state = TalkbackSenderState(active: true, deviceCount: _peers.length);
  }

  Future<void> _handleAnswer(WsConnection conn, SignalMessage msg) async {
    final id = conn.deviceId;
    if (id == null) return;
    final sdp = msg.str('sdp') ?? '';
    await _peers[id]?.handleAnswer(sdp);
    _log.debug(LogSource.webrtc, '[$id] talkback answer diterima');
  }

  Future<void> _handleIce(WsConnection conn, SignalMessage msg) async {
    final id = conn.deviceId;
    if (id == null) return;
    await _peers[id]?.handleIce(msg);
  }

  Future<void> stop() => _stop();

  Future<void> _stop() async {
    for (final p in _peers.values) {
      await p.dispose();
    }
    _peers.clear();
    _micStream?.getTracks().forEach((t) => t.stop());
    _micStream = null;
    state = const TalkbackSenderState();
    _log.info(LogSource.webrtc, 'talkback dihentikan');
  }
}

final talkbackSenderProvider = NotifierProvider<TalkbackSender, TalkbackSenderState>(
  TalkbackSender.new,
);
