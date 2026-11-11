import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;

import '../../core/config/config_store.dart';
import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../webrtc/ice_filter.dart';
import '../webrtc/media_source.dart';
import 'relay_identity.dart';

/// Satu link keluar hub → PC anak.
class _ChildLink {
  _ChildLink({
    required this.childId,
    required this.ownerDeviceId,
    required this.pc,
    required this.streamId,
  });

  /// `host:port` PC anak (identitas yang dipakai HP).
  final String childId;

  /// deviceId HP yang melaporkan alamat anak ini — satu-satunya jalur
  /// pengiriman sinyal, karena PC tidak terhubung langsung ke PC lain.
  final String ownerDeviceId;

  final RTCPeerConnection pc;

  /// `streamId` yang dipakai di `relay_offer` / `relay_ice`.
  final String streamId;

  bool closed = false;

  Future<void> close() async {
    if (closed) return;
    closed = true;
    try {
      await pc.close();
    } catch (_) {}
  }
}

/// Sisi **hub** dari relay: menerima 1 stream dari HP lalu mem-fan-out ke
/// PC anak lewat `relay_offer` / `relay_ice`.
///
/// Bukan pengganti `PeerManager` — hub tetap boleh menampilkan stream yang
/// sama di stage-nya sendiri. Ini jalur tambahan (downstream) yang belum ada
/// di v2.
///
/// Catatan penting: `addTrack` dari `MediaStream` hasil decode **tetap
/// melewati encoder** (lihat `docs/13-scale-100-design.md` §2.2). Yang
/// dihemat adalah encoder di HP, bukan di hub.
class RelayManager {
  RelayManager(this.ref);

  final Ref ref;
  final Map<String, _ChildLink> _links = {};
  final Map<String, String> _candidateOwner = {};

  /// Anak yang link-nya gagal; tidak dicoba lagi sampai HP melaporkan
  /// daftar kandidat baru (mencegah loop buat-gagal-buat).
  final Set<String> _failed = {};

  /// Kandidat anak terakhir yang dilaporkan HP, sudah dibatasi.
  List<String> _candidates = const [];

  MediaSource? _source;
  bool _attached = false;
  String? _selfId;

  /// Serialisasi `_syncLinks`: dua pemanggil bersamaan tidak boleh membuat
  /// dua link untuk anak yang sama.
  Future<void> _syncChain = Future<void>.value();

  /// Prefix `streamId` untuk link relay — dibedakan dari stream HP.
  static const streamIdPrefix = 'relay:';

  AppLogger get _log => ref.read(loggerProvider.notifier);
  SignalingHub get _hub => ref.read(signalingHubProvider);

  bool get isHub => ref.read(configValueProvider).relayHubEnabled;

  int get maxLeaves => ref.read(configValueProvider).maxRelayLeaves;

  /// `host:port` anak yang sedang dilayani (urut, untuk UI & test).
  List<String> get childIds => _links.keys.toList()..sort();

  int get linkCount => _links.length;

  /// Anak yang dilaporkan HP tapi belum dilayani (kena batas / belum ada
  /// sumber / gagal). Dipakai UI untuk menjelaskan daftar anak.
  List<String> get pendingCandidates =>
      _candidates.where((id) => !_links.containsKey(id)).toList();

  MediaSource? get source => _source;

  /// Daftarkan handler pesan. Aman dipanggil sebelum server listen; peran
  /// baru diumumkan lewat [start] setelah port benar-benar terikat.
  void attach() {
    if (_attached) return;
    _attached = true;
    _hub.registerHandler(MessageType.relayAnswer, _onAnswer);
    _hub.registerHandler(MessageType.relayIce, _onIce);
    _hub.registerHandler(MessageType.topologyUpdate, _onTopology);
    _hub.onDisconnected.add(_onDeviceDisconnected);
    _hub.onAuthenticated.add(_onAuthenticated);
  }

  /// Perangkat baru terhubung setelah hub aktif → langsung beri tahu peran
  /// hub. Tanpa ini HP yang datang belakangan tidak tahu harus mengirim ke
  /// siapa sampai ada broadcast berikutnya (bisa lama).
  void _onAuthenticated(WsConnection conn) {
    if (!isHub) return;
    unawaited(_sendRoleTo(conn));
  }

  Future<void> _sendRoleTo(WsConnection conn) async {
    conn.send(await _roleMessage(RelayRole.hub));
  }

  /// Dipanggil setelah server listen (port terikat diketahui).
  Future<void> start() async {
    attach();
    _selfId = null;
    // Server di-restart saat HP sudah share: jangan menunggu stream baru.
    _adoptLiveSource();
    await _announce();
  }

  // -------------------------------------------------------------------------
  // Konfigurasi
  // -------------------------------------------------------------------------

  /// Dipanggil setelah config disimpan (toggle hub / slider leaf).
  Future<void> onConfigChanged() async {
    attach();
    _selfId = null;
    _failed.clear();
    if (!isHub) {
      await _closeAllLinks();
      _log.info(LogSource.webrtc, 'peran hub dimatikan');
      await _announce();
      return;
    }
    _log.info(LogSource.webrtc, 'peran hub aktif (maks $maxLeaves leaf)');
    // Toggle dinyalakan saat HP sudah share → langsung pakai sumber yang ada.
    _adoptLiveSource();
    await _announce();
  }

  /// Ambil satu sumber live yang **sudah** ada sebagai sumber fan-out.
  ///
  /// Tanpa ini, menyalakan toggle hub saat HP sudah mengirim stream tidak
  /// melakukan apa pun sampai HP berhenti lalu mulai share lagi.
  void _adoptLiveSource() {
    if (_source != null || !isHub) return;
    MediaSource? best;
    for (final s in ref.read(liveSourcesProvider).values) {
      if (!s.hasVideo) continue;
      if (best == null || s.sourceId.compareTo(best.sourceId) < 0) best = s;
    }
    if (best == null) return;
    _source = best;
    _log.info(
      LogSource.webrtc,
      'sumber relay diadopsi: ${best.sourceId} (${best.kind.name})',
    );
  }

  Future<void> _announce() async {
    final role = isHub ? RelayRole.hub : RelayRole.none;
    if (isHub) await _syncLinks();
    await _broadcastRole(role);
  }

  // -------------------------------------------------------------------------
  // Sumber (dari PeerManager)
  // -------------------------------------------------------------------------

  /// Stream HP tersedia di server ini — jadikan sumber fan-out.
  ///
  /// Stage 2 hanya meneruskan **satu** sumber (sesuai target "1 HP → 8 PC").
  /// Sumber kedua diabaikan dengan peringatan; multi-sumber baru dibahas di
  /// Stage 3.
  void onSourceAvailable(MediaSource source) {
    if (!isHub) return;
    final current = _source;
    if (current != null && current.sourceId != source.sourceId) {
      _log.warn(
        LogSource.webrtc,
        'sumber relay kedua diabaikan (Stage 2: satu sumber): '
        '${source.sourceId}',
      );
      return;
    }
    if (current?.sourceId == source.sourceId) {
      // `onTrack` bisa datang lagi dengan objek stream yang sama; hanya
      // bangun ulang link bila stream-nya benar-benar berganti (kamera
      // di-restart memakai `streamId` yang sama).
      if (identical(current!.stream, source.stream)) return;
      _source = source;
      _failed.clear();
      _log.info(
        LogSource.webrtc,
        'stream sumber ${source.sourceId} diganti, link relay dibuat ulang',
      );
      unawaited(_rebuildLinks());
      return;
    }
    _source = source;
    _failed.clear();
    _log.info(
      LogSource.webrtc,
      'sumber relay tersedia: ${source.sourceId} (${source.kind.name})',
    );
    unawaited(_syncLinks().then((_) => _broadcastRole(RelayRole.hub)));
  }

  /// Sumber hilang (HP berhenti share / putus).
  void onSourceLost(String sourceId) {
    final current = _source;
    if (current == null || current.sourceId != sourceId) return;
    _source = null;
    _failed.clear();
    // HP lain mungkin masih live — jangan menunggu stream baru.
    _adoptLiveSource();
    // Link lama masih memegang track sumber yang hilang, jadi harus dibuang
    // dulu; bila ada sumber pengganti, link dibuat ulang.
    unawaited(_rebuildLinks());
  }

  // -------------------------------------------------------------------------
  // Kandidat anak (dari HP)
  // -------------------------------------------------------------------------

  /// HP melaporkan PC lain yang bisa dijangkau.
  ///
  /// `topology_update` dengan `role: none` dari HP berarti "daftar PC yang
  /// saya temui" — hub memakai `childIds` sebagai kandidat leaf. HP hanya
  /// mengirim ulang bila daftarnya berubah.
  Future<void> _onTopology(WsConnection conn, SignalMessage msg) async {
    if (!isHub) return;
    if (RelayRole.fromWire(msg.str('role')) != RelayRole.none) return;

    final deviceId = conn.deviceId;
    if (deviceId == null) return;
    final raw = (msg.payload['childIds'] as List?)
        ?.whereType<String>()
        .toList();
    if (raw == null) return;

    final self = await _selfIdOrNull();
    final candidates = normalizeCandidates(raw, self: self);

    // Daftar baru = izin mencoba lagi anak yang sebelumnya gagal.
    _failed.clear();
    for (final id in candidates) {
      _candidateOwner[id] = deviceId;
    }
    _candidates = candidates;
    _log.info(
      LogSource.webrtc,
      'kandidat leaf dari $deviceId: ${candidates.length} PC',
    );
    await _syncLinks();
    await _broadcastRole(RelayRole.hub);
  }

  void _onDeviceDisconnected(String deviceId) {
    final lost = [
      for (final e in _candidateOwner.entries)
        if (e.value == deviceId) e.key,
    ];
    if (lost.isEmpty) return;
    for (final id in lost) {
      _candidateOwner.remove(id);
      _failed.remove(id);
    }
    _candidates = _candidates.where((id) => !lost.contains(id)).toList();
    unawaited(_syncLinks().then((_) => _broadcastRole(RelayRole.hub)));
  }

  // -------------------------------------------------------------------------
  // Link
  // -------------------------------------------------------------------------

  Future<void> _syncLinks() {
    _syncChain = _syncChain.then((_) async {
      try {
        await _syncLinksNow();
      } catch (e, st) {
        _log.error(LogSource.webrtc, 'sync link relay gagal: $e\n$st');
      }
    });
    return _syncChain;
  }

  Future<void> _syncLinksNow() async {
    if (!isHub) return;
    final desired = plannedLinks(
      candidates: _candidates,
      failed: _failed,
      maxLeaves: maxLeaves,
    ).toSet();

    for (final id in _links.keys.toList()) {
      if (desired.contains(id)) continue;
      final link = _links.remove(id);
      if (link != null) await link.close();
      _log.info(LogSource.webrtc, 'link relay ke $id ditutup');
    }

    final source = _source;
    if (source == null) return;
    final self = await _selfIdOrNull();
    for (final id in desired) {
      if (_links.containsKey(id)) continue;
      final owner = _candidateOwner[id];
      if (owner == null) continue;
      try {
        final link = await _createLink(id, owner, source, self);
        _links[id] = link;
      } catch (e, st) {
        _failed.add(id);
        _log.error(
          LogSource.webrtc,
          'gagal membuat link relay ke $id: $e\n$st',
        );
      }
    }
  }

  Future<_ChildLink> _createLink(
    String childId,
    String ownerDeviceId,
    MediaSource source,
    String? hubId,
  ) async {
    final pc = await createPeerConnection(_buildRtcConfig());
    final streamId = '$streamIdPrefix${source.sourceId}';
    final link = _ChildLink(
      childId: childId,
      ownerDeviceId: ownerDeviceId,
      pc: pc,
      streamId: streamId,
    );

    pc.onIceCandidate = (candidate) {
      if (link.closed) return;
      final mode = ref.read(configValueProvider).transportMode;
      if (!allowCandidate(candidate, mode)) return;
      final text = candidate.candidate;
      if (text == null) return;
      _sendTo(
        link,
        SignalMessage.relayIce(
          streamId: streamId,
          candidate: text,
          sdpMid: candidate.sdpMid,
          sdpMLineIndex: candidate.sdpMLineIndex,
          from: hubId,
          to: childId,
        ),
      );
    };

    pc.onConnectionState = (state) {
      _log.debug(LogSource.webrtc, 'link relay $childId: $state');
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        unawaited(_dropLink(childId));
      }
    };

    for (final track in source.stream.getTracks()) {
      await pc.addTrack(track, source.stream);
    }

    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    final sdp = offer.sdp;
    if (sdp == null) {
      await link.close();
      throw StateError('offer tanpa SDP');
    }
    final sent = _sendTo(
      link,
      SignalMessage.relayOffer(
        streamId: streamId,
        sdp: sdp,
        from: hubId,
        to: childId,
        kind: source.kind.name,
      ),
    );
    if (!sent) {
      await link.close();
      throw StateError('relay_offer tidak terkirim ke $ownerDeviceId');
    }

    _log.info(
      LogSource.webrtc,
      'link relay dibuat: $childId ($streamId, '
      '${source.stream.getTracks().length} track)',
    );
    return link;
  }

  Future<void> _dropLink(String childId) async {
    final link = _links.remove(childId);
    _failed.add(childId);
    if (link == null) return;
    await link.close();
    await _broadcastRole(RelayRole.hub);
  }

  /// Tutup semua link lalu buat ulang untuk sumber saat ini.
  Future<void> _rebuildLinks() async {
    await _closeAllLinks();
    await _syncLinks();
    await _broadcastRole(RelayRole.hub);
  }

  Future<void> _closeAllLinks() async {
    final links = _links.values.toList();
    _links.clear();
    for (final link in links) {
      await link.close();
    }
  }

  Future<void> _onAnswer(WsConnection conn, SignalMessage msg) async {
    final link = _linkFor(msg.str('streamId'));
    final sdp = msg.str('sdp');
    if (link == null || sdp == null) return;
    if (link.ownerDeviceId != conn.deviceId) return;
    try {
      await link.pc.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
    } catch (e) {
      _log.warn(LogSource.webrtc, 'gagal set answer relay: $e');
    }
  }

  Future<void> _onIce(WsConnection conn, SignalMessage msg) async {
    final link = _linkFor(msg.str('streamId'));
    final candidate = msg.str('candidate');
    if (link == null || candidate == null) return;
    if (link.ownerDeviceId != conn.deviceId) return;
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

  _ChildLink? _linkFor(String? streamId) {
    if (streamId == null) return null;
    for (final link in _links.values) {
      if (link.streamId == streamId) return link;
    }
    return null;
  }

  // -------------------------------------------------------------------------
  // Util
  // -------------------------------------------------------------------------

  /// Kirim pesan relay ke anak lewat HP pemilik alamat itu.
  bool _sendTo(_ChildLink link, SignalMessage msg) {
    if (_hub.send(link.ownerDeviceId, msg)) return true;
    _log.warn(
      LogSource.webrtc,
      'tidak bisa mengirim ${msg.type.wire} ke ${link.ownerDeviceId} '
      '(anak ${link.childId})',
    );
    return false;
  }

  Future<void> _broadcastRole(RelayRole role) async {
    _hub.broadcast(await _roleMessage(role));
  }

  Future<SignalMessage> _roleMessage(RelayRole role) async {
    final hubId = await _selfIdOrNull();
    return SignalMessage.topologyUpdate(
      hubId: hubId ?? '',
      role: role,
      childIds: role == RelayRole.hub ? childIds : const [],
      tier: 0,
      fanOutMax: maxLeaves,
    );
  }

  /// `host:port` server ini sendiri (identitas yang dipakai HP).
  Future<String?> _selfIdOrNull() async {
    final cached = _selfId;
    if (cached != null) return cached;
    final id = await selfNodeId(ref);
    _selfId = id;
    return id;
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

  /// Kandidat leaf dari laporan HP: buang alamat sendiri, dedupe, urutkan.
  ///
  /// Fungsi murni supaya batas dan penyaringan bisa diuji tanpa WebRTC.
  static List<String> normalizeCandidates(
    Iterable<String> raw, {
    String? self,
  }) {
    final set = <String>{
      for (final id in raw)
        if (id.isNotEmpty && id != self) id,
    };
    return set.toList()..sort();
  }

  /// Anak yang harus punya link aktif: lewati yang gagal, batasi [maxLeaves].
  static List<String> plannedLinks({
    required List<String> candidates,
    required Set<String> failed,
    required int maxLeaves,
  }) => candidates
      .where((id) => !failed.contains(id))
      .take(maxLeaves < 0 ? 0 : maxLeaves)
      .toList();

  /// Tutup semua link (server berhenti).
  Future<void> closeAll() async {
    await _closeAllLinks();
    _candidates = const [];
    _candidateOwner.clear();
    _failed.clear();
    _source = null;
  }
}

final relayManagerProvider = Provider<RelayManager>((ref) {
  final m = RelayManager(ref);
  ref.keepAlive();
  ref.onDispose(m.closeAll);
  return m;
});
