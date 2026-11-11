import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;

import '../../core/config/app_config.dart';
import '../../core/config/config_store.dart';
import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../content/content_registry.dart';
import '../stage/stage_sync.dart';
import '../webrtc/ice_filter.dart';
import '../webrtc/media_source.dart';
import '../webrtc/renderer_pool.dart';
import 'relay_identity.dart';
import 'relay_manager.dart';
import 'relay_topology.dart';

/// Satu link masuk hub → leaf.
class _InboundLink {
  _InboundLink({
    required this.hubId,
    required this.forwarderDeviceId,
    required this.streamId,
    required this.pc,
    required this.conn,
    required this.kind,
    required this.selfId,
  });

  /// `host:port` hub pengirim.
  final String hubId;

  /// deviceId HP yang meneruskan sinyal hub ke PC ini.
  final String forwarderDeviceId;

  final String streamId;
  final RTCPeerConnection pc;

  /// Koneksi WebSocket HP yang dipakai membalas sinyal. Bisa basi bila HP
  /// reconnect; link seperti itu akan gagal dan dibersihkan.
  final WsConnection conn;

  final StreamKind kind;

  /// `host:port` PC ini (field `from` saat menjawab).
  final String selfId;

  /// `sourceId` di [liveSourcesProvider] setelah track pertama masuk.
  String? sourceId;

  bool closed = false;

  Future<void> close() async {
    if (closed) return;
    closed = true;
    try {
      await pc.close();
    } catch (_) {}
  }
}

/// Sisi **penerima** relay: menerima satu stream dari induk di tree dan
/// menampilkannya seperti sumber lokal.
///
/// Leaf/sub-relay tidak pernah membuka koneksi ke induk sendiri — offer
/// selalu datang dari induk lewat `relay_offer`, diteruskan HP (PC tidak
/// punya kanal ke PC lain). Node menjawab dengan `relay_answer` + `from`/`to`
/// yang sama.
///
/// Sub-relay memakai stream yang sama sebagai sumber fan-out ke anaknya
/// (`RelayManager.onRelaySourceAvailable`). PC yang berperan hub tidak
/// menerima link masuk.
class RelayLeaf {
  RelayLeaf(this.ref);

  final Ref ref;
  final Map<String, _InboundLink> _links = {};

  /// Induk yang ditetapkan hub (null = belum ada penugasan).
  ///
  /// Dipakai memvalidasi `from` pada `relay_offer`: node hanya menerima
  /// stream dari induknya, bukan dari PC lain yang menyusup.
  String? _parentId;

  /// streamId yang sedang dinegosiasikan (cegah offer ganda).
  final Set<String> _negotiating = {};

  bool _attached = false;

  AppLogger get _log => ref.read(loggerProvider.notifier);
  SignalingHub get _hub => ref.read(signalingHubProvider);

  /// Leaf aktif bila PC ini **bukan** hub.
  ///
  /// Memakai `RelayManager.isHub`, bukan `config.relayHubEnabled`, supaya
  /// promosi runtime (`hub_failover`) dan penurunan karena konflik langsung
  /// berlaku tanpa restart.
  bool get isLeaf => !ref.read(relayManagerProvider).isHub;

  /// `host:port` hub yang sedang dilayani (untuk UI & test).
  List<String> get hubIds =>
      {for (final l in _links.values) l.hubId}.toList()..sort();

  int get linkCount => _links.length;

  /// Prefix `deviceId` sintetis untuk sumber relay.
  ///
  /// Dipakai bentuk `relay-<ip>_<port>` (bukan `relay:<ip>:<port>`) supaya
  /// `SourceId.deviceOf` tetap mengembalikan satu nilai utuh — semua kode
  /// stage memecah `sourceId` pada `:` pertama.
  static String deviceIdFor(String hubId) =>
      'relay-${hubId.replaceAll(':', '_')}';

  static String sourceIdFor(String hubId, String streamId) =>
      SourceId.live(deviceIdFor(hubId), streamId);

  void attach() {
    if (_attached) return;
    _attached = true;
    _hub.registerHandler(MessageType.relayOffer, _onOffer);
    _hub.registerHandler(MessageType.relayIce, _onIce);
    _hub.onDisconnected.add(_onDeviceDisconnected);
  }

  // -------------------------------------------------------------------------
  // Handler pesan
  // -------------------------------------------------------------------------

  Future<void> _onOffer(WsConnection conn, SignalMessage msg) async {
    if (!isLeaf) return;

    final deviceId = conn.deviceId;
    final streamId = msg.str('streamId');
    final sdp = msg.str('sdp');
    final parentId = msg.str('from');
    if (deviceId == null ||
        streamId == null ||
        sdp == null ||
        parentId == null) {
      _log.debug(
        LogSource.webrtc,
        'relay_offer tidak lengkap (from/streamId/sdp) — dibuang',
      );
      return;
    }

    // Penugasan tree (bila sudah diterima) menentukan induk yang sah.
    final expected = _parentId;
    if (expected != null && parentId != expected) {
      _log.warn(
        LogSource.webrtc,
        'relay_offer dari $parentId bukan induk $expected — dibuang',
      );
      return;
    }

    // `to` opsional: bila ada, harus menunjuk PC ini. HP bisa memakai IP
    // atau hostname mDNS, jadi cocokkan dengan semua identitas.
    final self = await selfNodeId(ref);
    final to = msg.str('to');
    if (to != null && to.isNotEmpty && !(await selfNodeIds(ref)).contains(to)) {
      _log.debug(
        LogSource.webrtc,
        'relay_offer untuk $to, bukan $self — dibuang',
      );
      return;
    }

    if (!_negotiating.add(streamId)) return;

    try {
      // Induk bisa mengulang offer untuk `streamId` yang sama setelah link
      // lama mati di sisinya (mis. restart link). Buang link lama dulu supaya
      // tidak ada dua PeerConnection untuk satu stream.
      final stale = _links.remove(streamId);
      if (stale != null) {
        _log.info(
          LogSource.webrtc,
          'relay_offer ulang untuk $streamId, link lama ditutup',
        );
        _removeSource(stale);
        await stale.close();
      }

      // Satu sumber per induk: link lama dari induk yang sama ditutup.
      for (final old in _links.values.toList()) {
        if (old.hubId != parentId || old.streamId == streamId) continue;
        _log.info(
          LogSource.webrtc,
          'stream relay baru dari $parentId, link lama ditutup',
        );
        await _closeLink(old.streamId);
      }

      final kind = StreamKind.fromWire(msg.str('kind')) ?? StreamKind.screen;
      final pc = await createPeerConnection(_buildRtcConfig());
      final link = _InboundLink(
        hubId: parentId,
        forwarderDeviceId: deviceId,
        streamId: streamId,
        pc: pc,
        conn: conn,
        kind: kind,
        selfId: self,
      );

      pc.onIceCandidate = (candidate) {
        if (link.closed) return;
        final mode = ref.read(configValueProvider).transportMode;
        if (!allowCandidate(candidate, mode)) return;
        final text = candidate.candidate;
        if (text == null) return;
        conn.send(
          SignalMessage.relayIce(
            streamId: streamId,
            candidate: text,
            sdpMid: candidate.sdpMid,
            sdpMLineIndex: candidate.sdpMLineIndex,
            from: self,
            to: parentId,
          ),
        );
      };

      pc.onTrack = (RTCTrackEvent event) {
        if (event.streams.isEmpty || link.closed) return;
        _addSource(link, event.streams.first);
      };

      pc.onConnectionState = (state) {
        _log.debug(LogSource.webrtc, 'link relay masuk dari $parentId: $state');
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
          unawaited(_closeLink(streamId));
        }
      };

      await pc.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
      final answer = await pc.createAnswer();
      await pc.setLocalDescription(answer);
      final text = answer.sdp;
      if (text == null) throw StateError('answer tanpa SDP');

      _links[streamId] = link;
      conn.send(
        SignalMessage.relayAnswer(
          streamId: streamId,
          sdp: text,
          from: self,
          to: parentId,
        ),
      );
      _log.info(
        LogSource.webrtc,
        'link relay masuk dari $parentId ($streamId)',
      );
    } catch (e, st) {
      _log.error(
        LogSource.webrtc,
        'gagal menerima relay_offer dari $parentId: $e\n$st',
      );
    } finally {
      _negotiating.remove(streamId);
    }
  }

  Future<void> _onIce(WsConnection conn, SignalMessage msg) async {
    if (!isLeaf) return;
    final streamId = msg.str('streamId');
    final candidate = msg.str('candidate');
    if (streamId == null || candidate == null) return;
    final link = _links[streamId];
    if (link == null) return;
    // Hanya HP penerus sinyal hub ini yang boleh menambah candidate.
    if (link.forwarderDeviceId != conn.deviceId) return;
    final mode = ref.read(configValueProvider).transportMode;
    if (!allowCandidateString(candidate, mode)) return;
    try {
      await link.pc.addCandidate(
        RTCIceCandidate(
          candidate,
          msg.str('sdpMid'),
          msg.integer('sdpMLineIndex'),
        ),
      );
    } catch (e) {
      _log.warn(LogSource.webrtc, 'gagal add candidate relay: $e');
    }
  }

  /// Terapkan penugasan tree dari hub.
  ///
  /// Link yang datang dari PC selain induk baru ditutup supaya sisa tree lama
  /// (PC yang dipindah/dihapus) tidak tampil dua kali.
  void onAssignment(RelayTopologyState next) {
    final parent = next.hasAssignment ? next.parentId : null;
    if (parent == _parentId) return;
    _parentId = parent;
    if (parent == null) return;
    for (final link in _links.values.toList()) {
      if (link.hubId == parent) continue;
      _log.info(
        LogSource.webrtc,
        'induk berubah ke $parent, link lama dari ${link.hubId} ditutup',
      );
      unawaited(_closeLink(link.streamId));
    }
  }

  // -------------------------------------------------------------------------
  // Sumber
  // -------------------------------------------------------------------------

  void _addSource(_InboundLink link, MediaStream stream) {
    // onTrack bisa dipanggil beberapa kali (video lalu audio). Snapshot
    // stream di-update setiap kali track baru datang, supaya track audio
    // ikut diteruskan ke anak-anak subtree ini.
    final sourceId = sourceIdFor(link.hubId, link.streamId);
    final isNew = link.sourceId == null;
    final source = MediaSource(
      sourceId: sourceId,
      deviceId: deviceIdFor(link.hubId),
      streamId: link.streamId,
      kind: link.kind,
      stream: stream,
    );
    link.sourceId = sourceId;
    ref.read(liveSourcesProvider.notifier).add(source);
    // Renderer diarahkan ke snapshot terbaru (bisa jadi tambahan audio).
    ref.read(rendererPoolProvider.notifier).rebindSource(sourceId, stream);
    ref
        .read(contentRegistryProvider.notifier)
        .addLive(
          sourceId: source.sourceId,
          type: contentTypeOf(source.kind),
          title: 'Relay ${link.hubId}',
          deviceId: source.deviceId,
          streamId: source.streamId,
        );
    _log.info(
      LogSource.webrtc,
      'stream relay masuk: ${source.sourceId} (${source.kind.name})'
      '${isNew ? '' : ' — track tambahan'}',
    );
    if (isNew) {
      ref.read(stageSyncProvider).onSourceAdded(source.sourceId);
    }
    // Sub-relay memakai stream ini sebagai sumber fan-out ke anaknya.
    ref.read(relayManagerProvider).onRelaySourceAvailable(source);
  }

  void _removeSource(_InboundLink link) {
    final sourceId = link.sourceId;
    if (sourceId == null) return;
    link.sourceId = null;
    ref.read(liveSourcesProvider.notifier).remove(sourceId);
    ref.read(contentRegistryProvider.notifier).remove(sourceId);
    ref.read(rendererPoolProvider.notifier).releaseSource(sourceId);
    ref.read(stageSyncProvider).onSourceLost(sourceId);
    ref.read(relayManagerProvider).onSourceLost(sourceId);
    _log.info(LogSource.webrtc, 'stream relay hilang: $sourceId');
  }

  Future<void> _closeLink(String streamId) async {
    final link = _links.remove(streamId);
    if (link == null) return;
    _removeSource(link);
    await link.close();
  }

  void _onDeviceDisconnected(String deviceId) {
    final owned = [
      for (final l in _links.values)
        if (l.forwarderDeviceId == deviceId) l.streamId,
    ];
    for (final streamId in owned) {
      // HP penerus sinyal putus: link tidak bisa dinegosiasi ulang.
      unawaited(_closeLink(streamId));
    }
  }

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

  /// Tutup semua link masuk (server berhenti / peran berubah jadi hub).
  Future<void> closeAll() async {
    for (final streamId in _links.keys.toList()) {
      await _closeLink(streamId);
    }
  }
}

final relayLeafProvider = Provider<RelayLeaf>((ref) {
  final leaf = RelayLeaf(ref);
  ref.keepAlive();
  ref.onDispose(leaf.closeAll);
  // Penugasan tree menentukan induk yang sah dan menutup link sisa tree lama.
  ref.listen<RelayTopologyState>(relayTopologyProvider, (_, next) {
    leaf.onAssignment(next);
  });
  // Berubah menjadi hub → link masuk tidak relevan lagi. Ini juga menangani
  // promosi runtime Stage 4 (`hub_failover`), yang tidak mengubah config.
  final manager = ref.read(relayManagerProvider);
  void onBecameHub() => unawaited(leaf.closeAll());
  manager.onBecameHub.add(onBecameHub);
  ref.onDispose(() => manager.onBecameHub.remove(onBecameHub));
  // Toggle config hub juga menutup link masuk (perilaku Stage 2–3).
  ref.listen<AppConfig>(configValueProvider, (prev, next) {
    if (prev?.relayHubEnabled == next.relayHubEnabled) return;
    if (next.relayHubEnabled) unawaited(leaf.closeAll());
  });
  return leaf;
});
