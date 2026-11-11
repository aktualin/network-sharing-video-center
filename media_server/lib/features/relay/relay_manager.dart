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
import '../webrtc/rtc_stats.dart';
import 'hub_election.dart';
import 'relay_fanout.dart';
import 'relay_identity.dart';
import 'relay_link_stats.dart';
import 'relay_topology.dart';
import 'topology_builder.dart';

/// Satu link keluar node → PC anak.
class _ChildLink {
  _ChildLink({
    required this.childId,
    required this.ownerDeviceId,
    required this.pc,
    required this.streamId,
  });

  /// `host:port` PC anak (identitas yang dipakai HP).
  final String childId;

  /// deviceId HP yang meneruskan sinyal ke anak ini — satu-satunya jalur
  /// pengiriman sinyal, karena PC tidak terhubung langsung ke PC lain.
  final String ownerDeviceId;

  final RTCPeerConnection pc;

  /// `streamId` yang dipakai di `relay_offer` / `relay_ice`.
  final String streamId;

  /// Sampel getStats sebelumnya — dipakai untuk hitung bitrate & loss.
  RtcSample? lastSample;

  bool closed = false;

  Future<void> close() async {
    if (closed) return;
    closed = true;
    try {
      await pc.close();
    } catch (_) {}
  }
}

/// Sisi **pengirim** relay: hub mem-fan-out stream HP ke anak langsung, dan
/// sub-relay meneruskan stream dari induk ke anak-anaknya.
///
/// Bukan pengganti `PeerManager` — node tetap boleh menampilkan stream yang
/// sama di stage-nya sendiri. Ini jalur tambahan (downstream).
///
/// Catatan penting: `addTrack` dari `MediaStream` hasil decode **tetap
/// melewati encoder** (lihat `docs/13-scale-100-design.md` §2.2). Yang
/// dihemat adalah encoder di HP, bukan di hub/sub-relay.
class RelayManager {
  RelayManager(this.ref) {
    _pump = RelayChunkPump(
      desiredProvider: _desiredChildIds,
      onChunk: _handleChunk,
    );
  }

  final Ref ref;
  final Map<String, _ChildLink> _links = {};

  /// Laporan tiap HP: `deviceId` → PC yang dijangkau HP itu (tanpa hub).
  ///
  /// Hub membangun tree dari laporan ini; HP adalah satu-satunya jalur sinyal
  /// sehingga edge antar-PC hanya sah bila satu HP melaporkan keduanya.
  final Map<String, List<String>> _reports = {};

  /// Signature laporan terakhir per HP (hindari rebuild saat isinya sama).
  final Map<String, String> _reportSignatures = {};

  /// Anak yang link-nya gagal; tidak dicoba lagi sampai topologi berubah
  /// (mencegah loop buat-gagal-buat).
  final Set<String> _failed = {};

  /// Pemompa fan-out chunked (lihat `relay_fanout.dart`).
  ///
  /// Anak dilayani per chunk supaya CPU/uplink hub naik bertahap dan SDP/ICE
  /// tidak menumpuk lewat satu HP. Pemompa yang dipakai di sini **juga**
  /// yang diuji unit (`relay_fanout_pacing_test.dart`).
  late final RelayChunkPump _pump;

  /// Tree lengkap — hanya diisi di hub.
  RelayTopology? _topology;

  /// Node hub ini di tree (hub).
  TopologyNode? _selfNode;

  /// Penugasan untuk PC ini bila bukan hub (sub-relay / leaf).
  TopologyNode? _assignment;

  MediaSource? _source;
  bool _attached = false;
  String? _selfId;

  /// Dipromosikan HP lewat `hub_failover` (runtime, config tidak berubah).
  bool _forcedHub = false;

  /// Kalah `TOPOLOGY_CONFLICT`: berhenti menjadi hub sampai toggle config
  /// diubah operator. Mencegah dua hub melayani tree yang sama.
  bool _suppressedHub = false;

  /// Nilai toggle config terakhir — untuk tahu kapan operator benar-benar
  /// mengubah peran (bukan sekadar menyimpan setting lain).
  bool? _lastConfigHub;

  /// Timer `hub_heartbeat` (Stage 4). Hanya hidup di hub.
  Timer? _heartbeatTimer;
  int _heartbeatSeq = 0;

  /// Timer pengumpul statistik edge relay (Stage 6 — observability).
  Timer? _statsTimer;

  /// Interval pembacaan getStats per link keluar.
  static const linkStatsInterval = Duration(seconds: 2);

  /// Dipanggil saat PC ini **menjadi** hub (config atau failover), supaya
  /// `RelayLeaf` menutup link masuk yang sudah tidak relevan.
  final List<void Function()> onBecameHub = [];

  /// Serialisasi `_syncLinks`: dua pemanggil bersamaan tidak boleh membuat
  /// dua link untuk anak yang sama.
  Future<void> _syncChain = Future<void>.value();

  /// Prefix `streamId` untuk link relay — dibedakan dari stream HP.
  static const streamIdPrefix = 'relay:';

  AppLogger get _log => ref.read(loggerProvider.notifier);
  SignalingHub get _hub => ref.read(signalingHubProvider);

  bool get isHub => !_suppressedHub && (isConfigHub || _forcedHub);

  /// Peran dari config (tanpa promosi runtime). UI membandingkan toggle
  /// dengan nilai ini, bukan [isHub], supaya hub hasil failover tidak
  /// dilaporkan sebagai "perlu Simpan".
  bool get isConfigHub => ref.read(configValueProvider).relayHubEnabled;

  /// Hub karena dipromosikan HP (`hub_failover`), bukan dari config.
  bool get isPromotedHub => _forcedHub && !_suppressedHub;

  /// Berhenti menjadi hub karena kalah konflik dengan hub lain.
  bool get isSuppressedHub => _suppressedHub;

  /// `host:port` backup yang diumumkan ke HP (Stage 4).
  String? get backupHubId => ref.read(configValueProvider).relayBackupHubId;

  /// Batas anak per node (dulu "maks PC leaf"; di Stage 3 jadi fan-out).
  int get maxLeaves => ref.read(configValueProvider).maxRelayLeaves;

  /// Kebijakan fan-out chunked (dari config server).
  RelayFanoutPolicy get fanoutPolicy {
    final cfg = ref.read(configValueProvider);
    return RelayFanoutPolicy(
      chunkSize: cfg.relayChunkSize,
      chunkInterval: Duration(milliseconds: cfg.relayChunkIntervalMs),
      childMaxBitrateKbps: cfg.relayChildBitrateKbps,
      childScaleDown: cfg.relayChildScaleDown,
    );
  }

  /// Cuplikan state fan-out (observability).
  RelayFanoutState get fanoutState {
    _pump.policy = fanoutPolicy;
    return _pump.fanout.state;
  }

  int get fanOutMax => maxLeaves;

  /// Tree lengkap (hub) — null di sub-relay/leaf.
  RelayTopology? get topology => _topology;

  /// Node PC ini di tree: hub menghitung sendiri, non-hub dari penugasan.
  TopologyNode? get selfNode => isHub ? _selfNode : _assignment;

  /// Anak langsung yang sedang dilayani.
  List<String> get childIds => selfNode?.childIds ?? const [];

  Map<String, String> get childOwners => selfNode?.childOwners ?? const {};

  int get linkCount => _links.length;

  /// Kandidat yang belum mendapat tempat di tree / link-nya gagal.
  List<String> get pendingCandidates {
    final tree = _topology;
    if (tree == null || !isHub) return const [];
    final pending = <String>{...tree.unassigned};
    for (final id in _failed) {
      if (tree.nodeOf(id) != null) pending.add(id);
    }
    return pending.toList()..sort();
  }

  /// True bila hub boleh menerima **satu** upload lalu menyebarkannya
  /// berantai (Stage 5).
  ///
  /// Syaratnya tree sudah dibentuk dan semua PC yang dilaporkan sudah punya
  /// tempat serta link yang berhasil. Kalau ada kandidat tertunda, HP harus
  /// tetap meng-upload ke semua PC (mesh) supaya tidak ada PC yang kehilangan
  /// berkas — nilai ini diumumkan lewat `topology_update.chainUpload`.
  bool get canChainUpload =>
      isHub && _topology != null && pendingCandidates.isEmpty;

  MediaSource? get source => _source;

  /// Daftarkan handler pesan. Aman dipanggil sebelum server listen; peran
  /// baru diumumkan lewat [start] setelah port benar-benar terikat.
  void attach() {
    if (_attached) return;
    _attached = true;
    _hub.registerHandler(MessageType.relayAnswer, _onAnswer);
    _hub.registerHandler(MessageType.relayIce, _onIce);
    _hub.registerHandler(MessageType.topologyUpdate, _onTopology);
    // Failover (Stage 4): HP mempromosikan backup lewat `hub_failover`, dan
    // memberi tahu hub yang kalah lewat `error{TOPOLOGY_CONFLICT}`.
    _hub.registerHandler(MessageType.hubFailover, _onHubFailover);
    _hub.registerHandler(MessageType.error, _onError);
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
    final message = await _roleMessage(RelayRole.hub);
    if (message != null) conn.send(message);
  }

  /// Dipanggil setelah server listen (port terikat diketahui).
  Future<void> start() async {
    attach();
    _selfId = null;
    _lastConfigHub = isConfigHub;
    // Server di-restart saat HP sudah share: jangan menunggu stream baru.
    _adoptLiveSource();
    if (isHub) {
      await _rebuildTopology();
      _startHeartbeat();
      _startLinkStats();
    } else {
      _stopHeartbeat();
      _stopLinkStats();
      await _broadcastRole(RelayRole.none);
    }
  }

  // -------------------------------------------------------------------------
  // Konfigurasi
  // -------------------------------------------------------------------------

  /// Dipanggil setelah config disimpan (toggle hub / slider fan-out).
  Future<void> onConfigChanged() async {
    attach();
    _selfId = null;
    _failed.clear();
    // Hanya perubahan toggle yang membatalkan status "kalah konflik" /
    // promosi runtime; menyimpan setting lain tidak boleh menghidupkan
    // kembali dua hub.
    final cfgHub = isConfigHub;
    if (_lastConfigHub != cfgHub) {
      _forcedHub = false;
      _suppressedHub = false;
    }
    _lastConfigHub = cfgHub;
    if (!isHub) {
      _stopHeartbeat();
      _stopLinkStats();
      await _closeAllLinks();
      _reports.clear();
      _reportSignatures.clear();
      _topology = null;
      _selfNode = null;
      _assignment = null;
      ref.read(relayTopologyProvider.notifier).clear();
      _log.info(LogSource.webrtc, 'peran hub dimatikan');
      await _broadcastRole(RelayRole.none);
      return;
    }
    _log.info(LogSource.webrtc, 'peran hub aktif (fan-out maks $maxLeaves)');
    // Daftar kandidat lama dibuang: HP akan melapor ulang setelah menerima
    // pengumuman hub, dan belajar peran baru tanpa menunggu restart.
    _reports.clear();
    _reportSignatures.clear();
    ref.read(relayTopologyProvider.notifier).clear();
    _assignment = null;
    // Toggle dinyalakan saat HP sudah share → langsung pakai sumber yang ada.
    _adoptLiveSource();
    await _rebuildTopology();
    _startHeartbeat();
    _startLinkStats();
  }

  // -------------------------------------------------------------------------
  // Failover hub (Stage 4)
  // -------------------------------------------------------------------------

  /// Mulai mengirim `hub_heartbeat` tiap 500 ms (hanya di hub).
  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _heartbeatSeq = 0;
    if (!isHub) return;
    _heartbeatTimer = Timer.periodic(
      kHubHeartbeatInterval,
      (_) => unawaited(_sendHeartbeat()),
    );
    _log.info(
      LogSource.webrtc,
      'heartbeat hub aktif tiap ${kHubHeartbeatInterval.inMilliseconds} ms',
    );
  }

  void _stopHeartbeat() {
    if (_heartbeatTimer == null) return;
    _heartbeatTimer!.cancel();
    _heartbeatTimer = null;
    _log.info(LogSource.webrtc, 'heartbeat hub berhenti');
  }

  Future<void> _sendHeartbeat() async {
    if (!isHub) {
      _stopHeartbeat();
      return;
    }
    final self = await _selfIdOrNull();
    if (self == null || self.isEmpty) return;
    _hub.broadcast(
      SignalMessage.hubHeartbeat(
        hubId: self,
        seq: ++_heartbeatSeq,
        loadPct: hubLoadPct(),
      ),
    );
  }

  /// Beban hub untuk `hub_heartbeat.loadPct`.
  ///
  /// Selalu 0 sampai ada pengukuran nyata (CPU/RAM) — election dinamis
  /// berbasis `loadPct` belum diimplementasikan (gap Stage 4). Angka palsu
  /// lebih berbahaya daripada 0 yang jujur.
  double hubLoadPct() => 0;

  /// Promote runtime: PC ini menjadi hub karena diminta HP lewat
  /// `hub_failover`. Tidak mengubah config — setelah restart ia kembali
  /// mengikuti config (`relayHubEnabled`).
  Future<void> promoteToHub({String? reason}) async {
    if (isHub) return;
    _forcedHub = true;
    _suppressedHub = false;
    _log.warn(
      LogSource.webrtc,
      'PC ini dipromosikan menjadi hub'
      '${reason == null ? '' : ' ($reason)'}',
    );
    _notifyBecameHub();
    _stopHeartbeat();
    await _closeAllLinks();
    _reports.clear();
    _reportSignatures.clear();
    _failed.clear();
    _topology = null;
    _selfNode = null;
    _assignment = null;
    // Sumber relay dari hub lama tidak bisa dipakai lagi setelah promosi;
    // stream HP akan datang lewat sesi media baru ke PC ini.
    _source = null;
    _selfId = null;
    ref.read(relayTopologyProvider.notifier).clear();
    _adoptLiveSource();
    await _rebuildTopology();
    _startHeartbeat();
    _startLinkStats();
  }

  /// Berhenti menjadi hub karena kalah konflik (`TOPOLOGY_CONFLICT`).
  ///
  /// Node tetap hidup sebagai leaf: penugasan dari hub pemenang akan datang
  /// lewat HP seperti node lain.
  Future<void> standDown({String? winnerHubId}) async {
    if (!isHub && _suppressedHub) return;
    _suppressedHub = true;
    _forcedHub = false;
    _stopHeartbeat();
    _stopLinkStats();
    await _closeAllLinks();
    _reports.clear();
    _reportSignatures.clear();
    _failed.clear();
    _topology = null;
    _selfNode = null;
    _assignment = null;
    ref.read(relayTopologyProvider.notifier).clear();
    _log.warn(
      LogSource.webrtc,
      'berhenti menjadi hub — hub lain menang '
      '(${winnerHubId ?? 'tanpa id'})',
    );
    await _broadcastRole(RelayRole.none);
  }

  Future<void> _onHubFailover(WsConnection conn, SignalMessage msg) async {
    final newHubId = msg.str('newHubId');
    if (newHubId == null || newHubId.isEmpty) return;
    // Sudah hub → tidak perlu dipromosikan (mungkin ini hub lama yang masih
    // hidup; konflik peran diselesaikan lewat TOPOLOGY_CONFLICT).
    if (isHub) return;
    final selfIds = await selfNodeIds(ref);
    if (!isSelfHubId(newHubId, selfIds)) return;
    _log.info(
      LogSource.webrtc,
      'hub_failover dari HP: diminta menjadi hub',
      deviceId: conn.deviceId,
    );
    await promoteToHub(reason: 'hub_failover dari HP');
  }

  Future<void> _onError(WsConnection conn, SignalMessage msg) async {
    if (ErrorCode.fromWire(msg.str('code')) != ErrorCode.topologyConflict) {
      return;
    }
    final winner = msg.str('winnerHubId');
    if (winner == null || winner.isEmpty) return;
    final selfIds = await selfNodeIds(ref);
    if (isSelfHubId(winner, selfIds)) {
      _log.info(
        LogSource.webrtc,
        'konflik topologi: PC ini pemenang ($winner)',
        deviceId: conn.deviceId,
      );
      return;
    }
    if (!isHub) return;
    _log.warn(
      LogSource.webrtc,
      'konflik topologi dilaporkan HP; pemenang $winner',
      deviceId: conn.deviceId,
    );
    await standDown(winnerHubId: winner);
  }

  void _notifyBecameHub() {
    for (final cb in onBecameHub.toList()) {
      try {
        cb();
      } catch (e, st) {
        _log.error(LogSource.webrtc, 'callback onBecameHub gagal: $e\n$st');
      }
    }
  }

  /// Ambil satu sumber live yang **sudah** ada sebagai sumber fan-out.
  ///
  /// Tanpa ini, menyalakan toggle hub saat HP sudah mengirim stream tidak
  /// melakukan apa pun sampai HP berhenti lalu mulai share lagi. Di sub-relay
  /// sumbernya adalah stream yang baru diterima dari induk.
  void _adoptLiveSource() {
    if (_source != null) return;
    if (!isHub && _assignment == null) return;
    MediaSource? best;
    for (final s in ref.read(liveSourcesProvider).values) {
      if (!s.hasVideo) continue;
      // Hub meneruskan stream HP; sub-relay/leaf meneruskan stream induk.
      final relayed = isRelayedSource(s);
      if (isHub == relayed) continue;
      if (best == null || s.sourceId.compareTo(best.sourceId) < 0) best = s;
    }
    if (best == null) return;
    _source = best;
    _log.info(
      LogSource.webrtc,
      'sumber relay diadopsi: ${best.sourceId} (${best.kind.name})',
    );
  }

  /// Sumber buatan `RelayLeaf` (`deviceId` sintetis `relay-...`).
  static bool isRelayedSource(MediaSource source) =>
      source.deviceId.startsWith('relay-');

  /// Bangun (ulang) tree dari laporan HP, lalu sebarkan penugasan.
  Future<void> _rebuildTopology() async {
    if (!isHub) return;
    final self = await _selfIdOrNull();
    if (self == null || self.isEmpty) {
      _log.warn(LogSource.webrtc, 'hub belum punya alamat — tree ditunda');
      return;
    }
    final tree = buildRelayTopology(
      hubId: self,
      reports: [
        for (final entry in _reports.entries)
          TopologyReport(phoneId: entry.key, pcIds: entry.value),
      ],
      fanOutMax: fanOutMax,
    );
    _topology = tree;
    _selfNode = tree.nodeOf(self);
    _log.info(LogSource.webrtc, 'tree relay: ${tree.summary}');
    await _syncLinks();
    await _broadcastRole(RelayRole.hub);
    await _sendAssignments(tree);
  }

  /// Kirim `topology_update` beralamat ke setiap node non-hub lewat HP yang
  /// melaporkannya. Node hanya perlu tahu induk, anak, dan HP penerus anak.
  Future<void> _sendAssignments(RelayTopology tree) async {
    for (final node in tree.ordered) {
      if (node.isHub) continue;
      final owner = tree.ownerByNode[node.id];
      if (owner == null) continue;
      final msg = SignalMessage.topologyUpdate(
        hubId: tree.hubId,
        role: node.role,
        parentId: node.parentId,
        childIds: node.childIds,
        tier: node.tier,
        fanOutMax: tree.fanOutMax,
        from: tree.hubId,
        to: node.id,
        childOwners: node.childOwners,
      );
      if (!_hub.send(owner, msg)) {
        _log.warn(
          LogSource.webrtc,
          'gagal mengirim penugasan ${node.role.wire} ke ${node.id} '
          'lewat $owner',
        );
      }
    }
  }

  // -------------------------------------------------------------------------
  // Sumber (dari PeerManager / RelayLeaf)
  // -------------------------------------------------------------------------

  /// Stream tersedia di node ini — jadikan sumber fan-out.
  ///
  /// Hub: satu sumber dari HP (Stage 2 tetap dipertahankan; sumber kedua
  /// diabaikan). Sub-relay: satu sumber dari induk, diteruskan ke anak.
  void onSourceAvailable(MediaSource source) {
    // Non-hub hanya meneruskan stream yang datang dari induknya (RelayLeaf).
    if (!isHub) return;
    _acceptSource(source);
  }

  /// Stream hasil relay dari induk (dipanggil `RelayLeaf`) — hanya di node
  /// non-hub. Sumber ini yang diteruskan ke anak pada sub-relay.
  void onRelaySourceAvailable(MediaSource source) {
    if (isHub) return;
    _acceptSource(source);
  }

  void _acceptSource(MediaSource source) {
    final current = _source;
    if (current != null && current.sourceId != source.sourceId) {
      _log.warn(
        LogSource.webrtc,
        'sumber relay kedua diabaikan (satu sumber per node): '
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
      // Track audio biasanya tiba sedikit setelah video. Tunggu sebentar
      // supaya link dibangun ulang **sekali** dengan track lengkap
      // (video + audio), bukan dua kali.
      _scheduleRebuild();
      return;
    }
    _source = source;
    _failed.clear();
    _log.info(
      LogSource.webrtc,
      'sumber relay tersedia: ${source.sourceId} (${source.kind.name})',
    );
    _scheduleRebuild();
  }

  /// Jeda pemantapan sumber sebelum link relay dibuat.
  static const sourceSettleDelay = Duration(milliseconds: 400);

  /// Timer pemantapan sumber.
  Timer? _settleTimer;

  /// Bangun ulang link relay setelah jeda pemantapan (dicoalesce).
  void _scheduleRebuild() {
    _settleTimer?.cancel();
    _settleTimer = Timer(sourceSettleDelay, () {
      unawaited(_rebuildLinks());
    });
  }

  /// Sumber hilang (HP berhenti share / induk putus).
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
  // Pesan dari HP
  // -------------------------------------------------------------------------

  /// `topology_update` dari HP bisa berarti dua hal:
  /// - `role: none` → laporan kandidat PC untuk hub;
  /// - `role: sub_relay/leaf` + `to` → penugasan tree untuk PC ini.
  Future<void> _onTopology(WsConnection conn, SignalMessage msg) async {
    final role = RelayRole.fromWire(msg.str('role'));

    if (role == RelayRole.none) {
      if (!isHub) return;
      final deviceId = conn.deviceId;
      if (deviceId == null) return;
      final raw = (msg.payload['childIds'] as List?)
          ?.whereType<String>()
          .toList();
      if (raw == null) return;

      final self = await _selfIdOrNull();
      final candidates = normalizeCandidates(raw, self: self);
      final signature = candidates.join(',');
      if (_reportSignatures[deviceId] == signature) return;
      _reportSignatures[deviceId] = signature;
      if (candidates.isEmpty) {
        _reports.remove(deviceId);
      } else {
        _reports[deviceId] = candidates;
      }
      // Daftar baru = izin mencoba lagi anak yang sebelumnya gagal.
      _failed.clear();
      _log.info(
        LogSource.webrtc,
        'laporan kandidat dari $deviceId: ${candidates.length} PC',
      );
      await _rebuildTopology();
      return;
    }

    // Hub tidak menerima penugasan (ia yang menghitung tree).
    if (isHub) return;
    if (role != RelayRole.subRelay && role != RelayRole.leaf) return;

    final to = msg.str('to');
    if (to == null || to.isEmpty) return;
    final selfIds = await selfNodeIds(ref);
    if (!selfIds.contains(to)) return;

    final node = topologyNodeFromMessage(msg);
    final hubId = msg.str('hubId');
    if (node == null || hubId == null) {
      _log.warn(
        LogSource.webrtc,
        'penugasan topologi tidak sah (to: $to) — dibuang',
      );
      return;
    }

    _assignment = node;
    _failed.clear();
    ref
        .read(relayTopologyProvider.notifier)
        .applyNode(hubId: hubId, node: node);
    // Sumber bisa datang sebelum penugasan (offer induk lebih dulu).
    _adoptLiveSource();
    await _syncLinks();
  }

  void _onDeviceDisconnected(String deviceId) {
    // HP penerus putus → link keluar yang lewat HP itu tidak bisa dilanjutkan.
    for (final link in _links.values.toList()) {
      if (link.ownerDeviceId != deviceId) continue;
      unawaited(_dropLink(link.childId, failed: false));
    }
    if (!isHub) return;
    if (!_reports.containsKey(deviceId) &&
        !_reportSignatures.containsKey(deviceId)) {
      return;
    }
    _reports.remove(deviceId);
    _reportSignatures.remove(deviceId);
    _failed.clear();
    unawaited(_rebuildTopology());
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
    final desired = childIds.toSet();

    for (final id in _links.keys.toList()) {
      final link = _links[id]!;
      // HP penerus bisa berganti saat topologi dibangun ulang: link lama
      // tidak bisa dipakai karena sinyal balasan datang lewat HP itu.
      if (desired.contains(id) && childOwners[id] == link.ownerDeviceId) {
        continue;
      }
      _links.remove(id);
      _pump.fanout.release(id);
      await link.close();
      _log.info(LogSource.webrtc, 'link relay ke $id ditutup');
    }

    final source = _source;
    if (source == null || desired.isEmpty) {
      _pump.stop();
      return;
    }
    _pump.policy = fanoutPolicy;
    // Pemompa mengambil satu chunk dan menjadwalkan chunk berikutnya
    // (jeda `chunkInterval`) bila antrean masih ada.
    await _pump.pump();
  }

  /// Daftar anak yang harus dilayani (dipakai pemompa tiap chunk).
  ///
  /// Anak yang link-nya sudah ada **tidak** diantrekan ulang; anak yang
  /// gagal sebelumnya juga tidak (lihat `_failed`).
  List<String> _desiredChildIds() {
    return [
      for (final id in childIds)
        if (!_links.containsKey(id) && !_failed.contains(id)) id,
    ];
  }

  /// Layani satu chunk anak (maks `chunkSize` PC per chunk).
  Future<void> _handleChunk(List<String> chunk) async {
    final source = _source;
    if (source == null) {
      for (final id in chunk) {
        _pump.fanout.release(id);
      }
      return;
    }
    final self = await _selfIdOrNull();
    for (final id in chunk) {
      // Topologi bisa berubah selagi chunk menunggu — pastikan anak ini
      // masih diminta sebagai anak relay.
      if (!childIds.contains(id)) {
        _pump.fanout.release(id);
        continue;
      }
      if (_links.containsKey(id)) {
        _pump.fanout.markAdmitted(id);
        continue;
      }
      final owner = childOwners[id];
      if (owner == null) {
        _log.warn(
          LogSource.webrtc,
          'anak $id tidak punya HP penerus — link dilewati',
        );
        _pump.fanout.markFailed(id);
        continue;
      }
      try {
        final link = await _createLink(id, owner, source, self);
        _links[id] = link;
        _pump.fanout.markAdmitted(id);
      } catch (e, st) {
        _failed.add(id);
        _pump.fanout.markFailed(id);
        _log.error(
          LogSource.webrtc,
          'gagal membuat link relay ke $id: $e\n$st',
        );
      }
    }
    _log.info(LogSource.webrtc, 'chunk fan-out: ${_pump.fanout.state}');
  }

  Future<_ChildLink> _createLink(
    String childId,
    String ownerDeviceId,
    MediaSource source,
    String? selfId,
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
          from: selfId,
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

    await _applyChildEncodingLimits(pc);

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
        from: selfId,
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

  Future<void> _dropLink(String childId, {bool failed = true}) async {
    final link = _links.remove(childId);
    if (failed) {
      _failed.add(childId);
      _pump.fanout.markFailed(childId);
    } else {
      // Bukan kegagalan: anak boleh dicoba lagi pada sinkronisasi berikutnya.
      _pump.fanout.release(childId);
    }
    if (link == null) return;
    await link.close();
    if (isHub) {
      await _broadcastRole(RelayRole.hub);
      // Sinkron ulang supaya anak yang link-nya putus diantrekan kembali
      // (dan chunk yang tersisa dilayani).
      unawaited(_syncLinks());
    }
  }

  /// Tutup semua link lalu buat ulang untuk sumber saat ini.
  Future<void> _rebuildLinks() async {
    _settleTimer?.cancel();
    _settleTimer = null;
    await _closeAllLinks();
    _pump.reset();
    await _syncLinks();
    if (isHub) await _broadcastRole(RelayRole.hub);
  }

  Future<void> _closeAllLinks() async {
    final links = _links.values.toList();
    _links.clear();
    _pump.reset();
    for (final link in links) {
      await link.close();
    }
  }

  /// Batasi kerja encoder tiap link anak (CPU + uplink hub).
  ///
  /// Tanpa batas ini, tiap anak me-*encode* ulang stream sumber dengan
  /// default libwebrtc — fan-out naik, CPU hub meledak. Batas bitrate +
  /// penurunan resolusi membuat biaya per anak terkendali.
  Future<void> _applyChildEncodingLimits(RTCPeerConnection pc) async {
    final policy = fanoutPolicy;
    final maxBitrate = policy.childMaxBitrateKbps > 0
        ? policy.childMaxBitrateKbps * 1000
        : null;
    final scale = policy.childScaleDown <= 0 ? 1.0 : policy.childScaleDown;
    if (maxBitrate == null && scale == 1.0) return;
    try {
      final senders = await pc.getSenders();
      for (final sender in senders) {
        final track = sender.track;
        if (track == null || track.kind != 'video') continue;
        final params = sender.parameters;
        final existing = params.encodings ?? const <RTCRtpEncoding>[];
        final encodings = existing.isEmpty
            ? <RTCRtpEncoding>[RTCRtpEncoding(active: true)]
            : existing
                  .map(
                    (e) => RTCRtpEncoding(
                      rid: e.rid,
                      active: e.active,
                      maxBitrate: maxBitrate ?? e.maxBitrate,
                      minBitrate: e.minBitrate,
                      maxFramerate: e.maxFramerate,
                      numTemporalLayers: e.numTemporalLayers,
                      scaleResolutionDownBy: scale,
                      ssrc: e.ssrc,
                      priority: e.priority,
                      networkPriority: e.networkPriority,
                    ),
                  )
                  .toList();
        params.encodings = encodings;
        params.transactionId = 'nsvc-${DateTime.now().microsecondsSinceEpoch}';
        params.degradationPreference =
            RTCDegradationPreference.MAINTAIN_RESOLUTION;
        await sender.setParameters(params);
      }
    } catch (e) {
      _log.warn(
        LogSource.webrtc,
        'gagal memasang batas encoder link relay: $e',
      );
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
  // Statistik edge (Stage 6 — observability)
  // -------------------------------------------------------------------------

  /// Mulai mengumpulkan statistik tiap link keluar.
  void _startLinkStats() {
    _statsTimer ??= Timer.periodic(
      linkStatsInterval,
      (_) => unawaited(_collectLinkStats()),
    );
  }

  void _stopLinkStats() {
    _statsTimer?.cancel();
    _statsTimer = null;
    // `closeAll` juga dipanggil dari `ref.onDispose`, saat Ref sudah tidak
    // boleh dipakai — lewati pembersihan provider dalam kasus itu.
    if (!ref.mounted) return;
    ref.read(relayLinkStatsProvider.notifier).replaceAll(const {});
  }

  Future<void> _collectLinkStats() async {
    if (!ref.mounted) return;
    final links = _links.values.toList();
    if (links.isEmpty) {
      ref.read(relayLinkStatsProvider.notifier).replaceAll(const {});
      return;
    }
    final stats = <String, RelayLinkStat>{};
    for (final link in links) {
      if (link.closed) continue;
      try {
        final reports = await link.pc.getStats();
        final entries = [
          for (final r in reports)
            StatsEntry(id: r.id, type: r.type, values: r.values),
        ];
        // Link keluar = pengirim → parse sebagai outbound.
        final sample = parseStats(entries, inbound: false);
        final delta = deltaBetween(link.lastSample, sample);
        link.lastSample = sample;
        stats[link.childId] = RelayLinkStat(
          childId: link.childId,
          bitrateKbps: delta.bitrateKbps ?? 0,
          lossPct: delta.lossPct ?? 0,
          rttMs: sample.rttMs,
          fps: sample.fps,
          sampledAt: DateTime.now(),
        );
      } catch (e) {
        _log.debug(
          LogSource.webrtc,
          'getStats link relay ke ${link.childId} gagal: $e',
        );
      }
    }
    ref.read(relayLinkStatsProvider.notifier).replaceAll(stats);
  }

  // -------------------------------------------------------------------------
  // Util
  // -------------------------------------------------------------------------

  /// Kirim pesan relay ke anak lewat HP penerusnya.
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
    final message = await _roleMessage(role);
    if (message != null) _hub.broadcast(message);
  }

  Future<SignalMessage?> _roleMessage(RelayRole role) async {
    final hubId = await _selfIdOrNull();
    if (hubId == null || hubId.isEmpty) return null;
    // Backup hanya diumumkan hub; leaf/sub-relay tidak punya tree untuk
    // diambil alih. `selfNodeIds` mencakup IP + hostname + `.local`, jadi
    // operator yang menulis alamat PC ini sendiri lewat nama host juga
    // tertolak.
    final backup = role == RelayRole.hub
        ? announcedBackupId(
            pinned: ref.read(configValueProvider).relayBackupHubId,
            selfIds: await selfNodeIds(ref),
          )
        : null;
    return SignalMessage.topologyUpdate(
      hubId: hubId,
      role: role,
      childIds: role == RelayRole.hub ? childIds : const [],
      tier: 0,
      fanOutMax: fanOutMax,
      backupId: backup,
      // Stage 5: hanya hub dengan tree lengkap yang boleh menerima satu
      // upload; selain itu HP kembali mengirim ke semua PC.
      chainUpload: role == RelayRole.hub ? canChainUpload : null,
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

  /// Kandidat dari laporan HP: buang alamat sendiri, dedupe, urutkan.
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
  ///
  /// Dipertahankan untuk kompatibilitas test Stage 2; tree Stage 3 memakai
  /// `buildRelayTopology` di `topology_builder.dart`.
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
    _stopHeartbeat();
    await _closeAllLinks();
    _reports.clear();
    _reportSignatures.clear();
    _failed.clear();
    _stopLinkStats();
    _source = null;
    _topology = null;
    _selfNode = null;
    _assignment = null;
    _forcedHub = false;
    _suppressedHub = false;
    _lastConfigHub = null;
  }
}

final relayManagerProvider = Provider<RelayManager>((ref) {
  final m = RelayManager(ref);
  ref.keepAlive();
  ref.onDispose(m.closeAll);
  return m;
});
