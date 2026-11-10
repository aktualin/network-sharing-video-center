import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;
import 'package:uuid/uuid.dart';

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../signaling/connection_manager.dart';
import '../signaling/connection_state.dart';
import '../signaling/server_connection.dart';

/// Aktifkan loudspeaker HP. Aman dipanggil di platform tanpa speaker (desktop,
/// unit test) — error platform channel ditelan, bukan menggagalkan call.
void setSpeakerphoneSafe(bool on) {
  try {
    // Future-nya sengaja tidak di-await: error platform channel (desktop /
    // unit test) ditelan agar tidak menggagalkan alur talkback.
    Helper.setSpeakerphoneOn(on).catchError((Object _) {});
  } catch (_) {
    // Platform tidak mendukung (mis. desktop / test).
  }
}

/// State talkback untuk satu server.
class TalkbackState {
  const TalkbackState({
    this.active = false,
    this.muted = true,
    this.error,
  });

  final bool active;
  final bool muted;
  final String? error;

  TalkbackState copyWith({bool? active, bool? muted, String? error, bool clearError = false}) =>
      TalkbackState(
        active: active ?? this.active,
        muted: muted ?? this.muted,
        error: clearError ? null : (error ?? this.error),
      );
}

/// State gabungan semua talkback.
class TalkbackManagerState {
  const TalkbackManagerState({this.sessions = const {}});

  final Map<String, TalkbackState> sessions;

  bool get anyActive => sessions.values.any((s) => s.active);

  TalkbackManagerState copyWith({Map<String, TalkbackState>? sessions}) =>
      TalkbackManagerState(sessions: sessions ?? this.sessions);
}

/// Satu PeerConnection talkback dari satu server.
class _TalkbackSession {
  _TalkbackSession({required this.serverId, required this.conn});

  final String serverId;
  final ServerConnection conn;

  RTCPeerConnection? _pc;
  final String _streamId = const Uuid().v4();

  Future<RTCPeerConnection> _ensurePc(List<Map<String, dynamic>> iceServers) async {
    if (_pc != null) return _pc!;
    _pc = await createPeerConnection({'iceServers': iceServers});
    return _pc!;
  }

  Future<void> handleOffer(SignalMessage msg, List<Map<String, dynamic>> iceServers) async {
    final sdp = msg.str('sdp') ?? '';
    final streamId = msg.str('streamId') ?? _streamId;

    final pc = await _ensurePc(iceServers);

    pc.onIceCandidate = (candidate) {
      conn.send(SignalMessage.talkbackIce(
        streamId: streamId,
        candidate: candidate.candidate ?? '',
        sdpMid: candidate.sdpMid,
        sdpMLineIndex: candidate.sdpMLineIndex,
      ));
    };

    pc.onTrack = (_) {
      setSpeakerphoneSafe(true);
    };

    await pc.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);

    conn.send(SignalMessage.talkbackAnswer(streamId: streamId, sdp: answer.sdp ?? ''));
  }

  Future<void> handleIce(SignalMessage msg) async {
    final pc = _pc;
    if (pc == null) return;
    final candidate = msg.str('candidate') ?? '';
    if (candidate.isEmpty) return;
    await pc.addCandidate(RTCIceCandidate(
      candidate,
      msg.str('sdpMid'),
      msg.integer('sdpMLineIndex'),
    ));
  }

  Future<void> dispose() async {
    await _pc?.close();
    _pc = null;
  }
}

/// Mengelola talkback dari semua server yang terhubung.
class TalkbackReceiver extends Notifier<TalkbackManagerState> {
  final Map<String, _TalkbackSession> _sessions = {};

  @override
  TalkbackManagerState build() {
    ref.keepAlive();
    ref.listen<ConnectionManagerState>(connectionManagerProvider, (_, next) {
      _syncSessions(next);
    });
    ref.onDispose(_disposeAll);
    return const TalkbackManagerState();
  }

  AppLogger get _log => ref.read(appLoggerProvider);

  void _syncSessions(ConnectionManagerState mgr) {
    final activeIds = mgr.connections.entries
        .where((e) => e.value.phase == ConnectionPhase.connected)
        .map((e) => e.key)
        .toSet();

    // Hapus sesi yang sudah tidak terhubung.
    for (final id in _sessions.keys.toList()) {
      if (!activeIds.contains(id)) {
        _sessions.remove(id)?.dispose();
        _removeState(id);
      }
    }

    // Pasang handler untuk server baru.
    for (final id in activeIds) {
      if (!_sessions.containsKey(id)) {
        final conn = ref.read(connectionManagerProvider.notifier).connection(id);
        if (conn == null) continue;
        final session = _TalkbackSession(serverId: id, conn: conn);
        _sessions[id] = session;
        conn.on(MessageType.talkbackOffer, (msg) => _handleOffer(id, msg));
        conn.on(MessageType.talkbackIce, (msg) => _handleIce(id, msg));
      }
    }
  }

  Future<void> _handleOffer(String serverId, SignalMessage msg) async {
    final session = _sessions[serverId];
    if (session == null) return;

    final config = ref.read(connectionManagerProvider).configs[serverId];
    final iceServers = config?.iceServers.cast<Map<String, dynamic>>() ?? const [];

    try {
      await session.handleOffer(msg, iceServers);
      _setState(serverId, TalkbackState(active: true, muted: false));
      _log.info(LogSource.webrtc, '[$serverId] talkback offer diterima, audio aktif');
    } catch (e) {
      _log.error(LogSource.webrtc, '[$serverId] gagal handle talkback offer: $e');
      _setState(serverId, TalkbackState(error: 'Talkback gagal: $e'));
    }
  }

  Future<void> _handleIce(String serverId, SignalMessage msg) async {
    await _sessions[serverId]?.handleIce(msg);
  }

  /// Matikan / nyalakan audio talkback untuk satu server.
  void setMuted(String serverId, {required bool muted}) {
    final current = state.sessions[serverId];
    if (current == null) return;
    _setState(serverId, current.copyWith(muted: muted));
    if (muted) setSpeakerphoneSafe(false);
  }

  void _setState(String serverId, TalkbackState s) {
    state = state.copyWith(sessions: {...state.sessions, serverId: s});
  }

  void _removeState(String serverId) {
    final map = Map<String, TalkbackState>.from(state.sessions);
    map.remove(serverId);
    state = state.copyWith(sessions: map);
  }

  Future<void> _disposeAll() async {
    for (final s in _sessions.values) {
      await s.dispose();
    }
    _sessions.clear();
  }
}

final talkbackReceiverProvider = NotifierProvider<TalkbackReceiver, TalkbackManagerState>(
  TalkbackReceiver.new,
);
