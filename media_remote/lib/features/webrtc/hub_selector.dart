import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nsvc_shared/nsvc_shared.dart'
    show
        HubEndpoint,
        HubHeartbeatMonitor,
        failoverTarget,
        hubConflict,
        kHubFailoverGraceMs,
        kHubWatchdogInterval,
        resolveHubConflict;

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../signaling/connection_manager.dart';
import '../signaling/connection_state.dart';
import '../signaling/server_connection.dart';

/// Peran relay yang diketahui HP dari `topology_update` server.
class HubSelection {
  const HubSelection({
    this.hubServerId,
    this.childIds = const [],
    this.backupHubId,
    this.chainUpload = false,
  });

  /// `host:port` PC yang menyatakan dirinya hub (mis. `192.168.1.10:45678`).
  ///
  /// Null berarti relay tidak aktif — HP kembali mengirim ke semua PC (mesh).
  final String? hubServerId;

  /// Anak dari hub (dilaporkan hub lewat `topology_update.childIds`).
  ///
  /// Dipakai untuk panel topologi (Stage 6). HP **tidak** membuka sesi media
  /// ke anak-anak ini.
  final List<String> childIds;

  /// `host:port` backup hub seperti diumumkan hub (`topology_update.backupId`).
  ///
  /// Aliasnya bisa berbeda dari `serverId` yang dikenal HP; pencocokan
  /// dilakukan saat failover (`HubEndpoint.normalize`).
  final String? backupHubId;

  /// Hub menyatakan tree-nya lengkap sehingga satu upload dari HP bisa
  /// disebarkan berantai (`topology_update.chainUpload`, Stage 5).
  final bool chainUpload;

  bool get relayActive => hubServerId != null;

  /// Kembali ke mesh (relay dimatikan hub).
  static const inactive = HubSelection();

  @override
  String toString() =>
      'HubSelection(hub: $hubServerId, children: ${childIds.length}, '
      'backup: ${backupHubId ?? '-'}, chain: $chainUpload)';
}

/// Server yang harus dibuka sesi medianya.
///
/// Relay aktif → **tepat satu** (hub). Selain itu → semua yang terhubung.
/// Fungsi murni supaya bisa diuji tanpa WebRTC.
List<String> sessionTargets({
  required Iterable<String> connected,
  String? hubServerId,
}) {
  if (hubServerId != null) {
    // Hub bisa saja sudah putus; jangan kembalikan target yang tak terhubung.
    return connected.contains(hubServerId) ? [hubServerId] : const [];
  }
  return connected.toList();
}

/// Server tujuan penerusan satu pesan relay.
///
/// Pesan relay dikirim PC→PC, padahal PC tidak punya kanal ke PC lain. HP
/// yang punya koneksi ke semuanya, jadi ia meneruskan berdasarkan field `to`
/// (lihat `docs/03-protocol.md`, "Hub/Relay Topology").
///
/// Mengembalikan null bila pesan harus dibuang: tanpa `to`, `to` = pengirim
/// sendiri (echo), atau target tidak terhubung ke HP ini.
String? relayTarget({
  required String fromServerId,
  required String? to,
  required Iterable<String> connected,
}) {
  if (to == null || to.isEmpty) return null;
  if (to == fromServerId) return null;
  if (!connected.contains(to)) return null;
  return to;
}

/// Pemilih hub + penerus sinyal relay antar PC.
///
/// - Mencatat `topology_update` tiap server (`role == hub` → jadi hub).
/// - Memberi tahu `PeerSessionManager` server mana yang harus dibuka sesinya
///   ([HubSelection]).
/// - Mengirim daftar kandidat leaf ke hub (`topology_update` dengan
///   `role: none`, `childIds` = PC lain yang terhubung ke HP).
/// - Meneruskan `relay_offer` / `relay_answer` / `relay_ice` dari satu server
///   ke server lain sesuai field `to`.
class HubSelector extends Notifier<HubSelection> {
  /// Sumber kandidat leaf terakhir yang dikirim ke hub (hindari spam).
  String? _lastCandidates;

  /// Monitor heartbeat hub (Stage 4). Hanya menerima sinyal dari hub aktif;
  /// hub versi lama yang belum mengirim heartbeat tidak pernah dianggap mati
  /// karena diam.
  final HubHeartbeatMonitor _heartbeat = HubHeartbeatMonitor();

  /// Watchdog failover; dibuat saat heartbeat pertama diterima.
  Timer? _watchdog;

  /// Cegah failover ganda dari watchdog + perubahan koneksi bersamaan.
  bool _failingOver = false;

  /// Disimpan saat build supaya `onDispose` tidak memanggil `ref.read`
  /// (Riverpod melarangnya di dalam life-cycle).
  late ConnectionManager _mgr;
  late AppLogger _log;

  @override
  HubSelection build() {
    ref.keepAlive();
    _mgr = ref.read(connectionManagerProvider.notifier);
    _log = ref.read(appLoggerProvider);

    // Hub bisa sudah terhubung sebelum provider ini pertama dibaca.
    _attachToExisting();

    ref.listen<ConnectionManagerState>(connectionManagerProvider, (prev, next) {
      _onConnectionsChanged(prev, next);
    });

    ref.onDispose(_detachAll);
    return HubSelection.inactive;
  }

  ServerConnection? get hubConnection {
    final id = state.hubServerId;
    if (id == null) return null;
    return _mgr.connection(id);
  }

  bool get relayActive => state.relayActive;

  /// Sudah ada `hub_heartbeat` masuk untuk hub aktif (Stage 4).
  ///
  /// False berarti hub belum/tidak mengirim heartbeat (versi Stage 3) —
  /// watchdog tidak boleh menganggapnya mati.
  bool get hubHeartbeatSeen => _heartbeat.hasSignal;

  /// Waktu heartbeat hub terakhir (null bila belum pernah).
  DateTime? get lastHubHeartbeat => _heartbeat.lastSeen;

  /// PC lain yang terhubung ke HP (kandidat leaf untuk hub).
  List<String> get peerIds {
    final ids = [
      for (final c in _mgr.activeConnections)
        if (c.isConnected) c.serverId,
    ]..sort();
    return ids;
  }

  // -------------------------------------------------------------------------
  // Koneksi
  // -------------------------------------------------------------------------

  void _attach(ServerConnection conn) {
    final id = conn.serverId;
    conn.on(MessageType.topologyUpdate, (m) => onTopology(id, m));
    conn.on(MessageType.relayOffer, (m) => forwardRelay(id, m));
    conn.on(MessageType.relayAnswer, (m) => forwardRelay(id, m));
    conn.on(MessageType.relayIce, (m) => forwardRelay(id, m));
    conn.on(MessageType.hubHeartbeat, (m) => onHubHeartbeat(id, m));
    // Stage 5: hub menitipkan perintah tarik berantai lewat HP ini.
    conn.on(MessageType.fileUploaded, (m) => forwardFileUpload(id, m));
  }

  void _attachToExisting() {
    for (final conn in _mgr.activeConnections) {
      _attach(conn);
    }
  }

  void _onConnectionsChanged(
    ConnectionManagerState? prev,
    ConnectionManagerState next,
  ) {
    final prevIds = prev?.connections.keys.toSet() ?? <String>{};
    final nextIds = next.connections.keys.toSet();

    for (final id in nextIds.difference(prevIds)) {
      final conn = _mgr.connection(id);
      if (conn != null) _attach(conn);
    }

    // Hub putus (entri koneksi tetap ada, hanya phase-nya berubah).
    //
    // Stage 4: bila hub sudah pernah mengirim heartbeat dan backup sudah
    // diumumkan, tunggu watchdog heartbeat — socket bisa putus sesaat tanpa
    // hub benar-benar mati, dan promosi backup memutus semua sesi media.
    // Hub versi Stage 3 (tanpa heartbeat) langsung kembali ke mesh seperti
    // sebelumnya.
    final hubId = state.hubServerId;
    if (hubId != null &&
        next.connections[hubId]?.phase != ConnectionPhase.connected) {
      final canFailover =
          _heartbeat.hasSignal && _resolveServerId(state.backupHubId) != null;
      if (canFailover) {
        _log.warn(
          LogSource.webrtc,
          'hub $hubId terputus — menunggu batas heartbeat sebelum failover',
        );
        checkHeartbeatTimeout();
      } else {
        _log.warn(LogSource.webrtc, 'hub $hubId terputus, kembali ke mesh');
        _setInactive();
      }
    }

    // Set PC berubah → beri tahu hub kandidat leaf yang baru.
    if (state.relayActive) _publishLeafCandidates();
  }

  void _detachAll() {
    _stopWatchdog();
    _heartbeat.reset();
    for (final conn in _mgr.activeConnections) {
      conn.removeHandler(MessageType.topologyUpdate);
      conn.removeHandler(MessageType.relayOffer);
      conn.removeHandler(MessageType.relayAnswer);
      conn.removeHandler(MessageType.relayIce);
      conn.removeHandler(MessageType.hubHeartbeat);
      conn.removeHandler(MessageType.fileUploaded);
    }
  }

  // -------------------------------------------------------------------------
  // Topologi
  // -------------------------------------------------------------------------

  /// Terapkan `topology_update` dari [serverId].
  ///
  /// Pesan **beralamat** (`to` terisi) adalah penugasan tree untuk satu PC
  /// lain: teruskan, jangan ubah pilihan hub HP ini. Pesan tanpa `to` dengan
  /// `role: hub` berarti server itu hub (hub tier-0); `role` lain dari hub
  /// yang sama berarti relay dimatikan.
  void onTopology(String serverId, SignalMessage msg) {
    final to = msg.str('to');
    if (to != null && to.isNotEmpty) {
      forwardRelay(serverId, msg);
      return;
    }

    final role = RelayRole.fromWire(msg.str('role'));
    final childIds = (msg.payload['childIds'] as List?)
        ?.whereType<String>()
        .toList();

    if (role == RelayRole.hub) {
      final current = state.hubServerId;
      if (current != null && current != serverId) {
        // Dua PC mengaku hub pada saat yang sama. Bila hub lama masih
        // terhubung, pilih deterministik (id terkecil) dan beri tahu yang
        // kalah lewat `error{TOPOLOGY_CONFLICT}` supaya ia berhenti menjadi
        // hub. Hub lama yang sudah putus tidak dianggap saingan: promosi
        // backup memang menghasilkan hub baru.
        final alive = _mgr.connection(current)?.isConnected ?? false;
        if (alive) {
          _resolveConflict(current: current, candidate: serverId);
          if (resolveHubConflict([current, serverId]) != serverId) return;
        }
      }

      final backup = msg.str('backupId');
      final children = childIds ?? const <String>[];
      final chain = msg.payload['chainUpload'] == true;
      final changed = current != serverId;
      if (!changed &&
          backup == state.backupHubId &&
          chain == state.chainUpload &&
          _sameIds(children, state.childIds)) {
        return;
      }
      if (changed) {
        _heartbeat.start(serverId);
        _stopWatchdog();
      }
      state = HubSelection(
        hubServerId: serverId,
        childIds: children,
        backupHubId: backup,
        chainUpload: chain,
      );
      if (changed) {
        _log.info(LogSource.webrtc, 'hub terdeteksi: $serverId');
      }
      _publishLeafCandidates();
      return;
    }

    if (state.hubServerId == serverId) {
      _log.info(
        LogSource.webrtc,
        'relay dimatikan oleh $serverId, kembali ke mesh',
      );
      _setInactive();
    }
  }

  /// Id terkecil menang; yang kalah diminta berhenti menjadi hub.
  void _resolveConflict({required String current, required String candidate}) {
    final pair = hubConflict(current: current, candidate: candidate);
    if (pair == null) return;
    final winner = pair.winner;
    final loser = pair.loser;
    _log.warn(
      LogSource.webrtc,
      'dua hub aktif ($current vs $candidate) — $winner menang',
    );
    final sent = _mgr.sendTo(
      loser,
      SignalMessage.error(
        code: ErrorCode.topologyConflict,
        message: 'dua hub aktif; $winner menang',
        extra: {'winnerHubId': winner, 'loserHubId': loser},
      ),
    );
    if (!sent) {
      _log.warn(
        LogSource.webrtc,
        'tidak bisa mengirim TOPOLOGY_CONFLICT ke $loser',
      );
    }
  }

  static bool _sameIds(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Kirim daftar PC lain ke hub supaya hub tahu siapa yang bisa di-fan-out.
  ///
  /// Tanpa ini hub tidak punya alamat PC lain: PC tidak saling terhubung,
  /// hanya HP yang memegang semua alamat.
  void _publishLeafCandidates() {
    final hubId = state.hubServerId;
    if (hubId == null) return;
    final hub = _mgr.connection(hubId);
    if (hub == null || !hub.isConnected) return;

    final peers = peerIds.where((id) => id != hubId).toList();
    final signature = '$hubId|${peers.join(',')}';
    if (signature == _lastCandidates) return;
    _lastCandidates = signature;

    hub.send(
      SignalMessage.topologyUpdate(
        hubId: hubId,
        role: RelayRole.none,
        childIds: peers,
        tier: 1,
        // Protokol menolak 0; laporan tanpa peer tetap harus terkirim.
        fanOutMax: peers.isEmpty ? 1 : peers.length,
      ),
    );
    _log.info(
      LogSource.webrtc,
      'kandidat leaf dikirim ke hub $hubId: ${peers.length} PC',
    );
  }

  // -------------------------------------------------------------------------
  // Failover hub (Stage 4)
  // -------------------------------------------------------------------------

  /// Catat `hub_heartbeat` dari hub yang sedang dipakai HP.
  ///
  /// Heartbeat dari PC lain (mis. backup yang belum dipromosikan) diabaikan:
  /// hanya hub aktif yang boleh menentukan hidup/matinya relay.
  void onHubHeartbeat(String serverId, SignalMessage msg) {
    final hubId = state.hubServerId;
    if (hubId == null || hubId != serverId) return;
    _heartbeat.record(
      hubId: msg.str('hubId') ?? serverId,
      seq: msg.integer('seq') ?? 0,
      at: DateTime.now(),
    );
    _watchdog ??= Timer.periodic(kHubWatchdogInterval, (_) {
      checkHeartbeatTimeout();
    });
  }

  /// Failover bila heartbeat hub sudah kedaluwarsa.
  ///
  /// Tidak melakukan apa pun sebelum heartbeat pertama masuk: hub versi
  /// Stage 3 tidak mengirim `hub_heartbeat`, dan diam bukan bukti mati.
  void checkHeartbeatTimeout({DateTime? now}) {
    if (state.hubServerId == null || _failingOver) return;
    if (!_heartbeat.hasSignal) return;
    if (!_heartbeat.expired(now ?? DateTime.now())) return;
    _failover();
  }

  /// Promosikan backup yang di-pin operator, atau kembali ke mesh.
  ///
  /// Backup hanya dipromosikan bila PC itu benar-benar terhubung ke HP ini —
  /// `hub_failover` yang dikirim ke alamat tak terjangkau hanya akan membuat
  /// HP menunggu hub yang tidak pernah hidup.
  void _failover() {
    _failingOver = true;
    try {
      final oldHub = state.hubServerId;
      final backupRaw = state.backupHubId;
      final connected = [
        for (final c in _mgr.activeConnections)
          if (c.isConnected) c.serverId,
      ];
      final backup = _resolveServerId(backupRaw);
      final target = failoverTarget(
        backupId: backup,
        currentHubId: oldHub,
        connected: connected,
      );
      _stopWatchdog();
      _heartbeat.reset();

      if (target == null) {
        _log.warn(
          LogSource.webrtc,
          'hub $oldHub berhenti mengirim heartbeat — '
          '${backupRaw == null ? 'tanpa backup' : 'backup $backupRaw tidak terhubung'}'
          ', kembali ke mesh',
        );
        _setInactive();
        return;
      }

      final conn = _mgr.connection(target);
      if (conn == null) {
        _setInactive();
        return;
      }
      final sent = _mgr.sendTo(
        target,
        SignalMessage.hubFailover(
          newHubId: target,
          newHubHost: conn.host,
          newHubPort: conn.port,
          graceDeadlineMs: kHubFailoverGraceMs,
        ),
      );
      if (!sent) {
        _log.warn(
          LogSource.webrtc,
          'gagal meminta $target menjadi hub, kembali ke mesh',
        );
        _setInactive();
        return;
      }

      _log.warn(
        LogSource.webrtc,
        'hub $oldHub mati — backup $target dipromosikan',
      );
      // Backup tetap dipertahankan sampai hub baru mengumumkan miliknya
      // sendiri lewat `topology_update.backupId`.
      state = HubSelection(hubServerId: target, backupHubId: backupRaw);
      _lastCandidates = null;
      _publishLeafCandidates();
    } finally {
      _failingOver = false;
    }
  }

  /// Kembali ke mesh: semua PC yang terhubung jadi target sesi media.
  void _setInactive() {
    _stopWatchdog();
    _heartbeat.reset();
    _lastCandidates = null;
    if (state.hubServerId == null) return;
    state = HubSelection.inactive;
  }

  void _stopWatchdog() {
    _watchdog?.cancel();
    _watchdog = null;
  }

  /// Petakan alias `host:port` (dari config hub / `topology_update.backupId`)
  /// ke `serverId` yang dikenal HP.
  ///
  /// Server bisa menyebut dirinya lewat IP sedangkan HP menghubunginya lewat
  /// hostname mDNS (atau sebaliknya), jadi pencocokan memakai
  /// [HubEndpoint.normalize] dan hostname yang dilaporkan di `server_info`
  /// (bukan nama alias, yang bisa diganti user kapan saja).
  String? _resolveServerId(String? raw) {
    if (raw == null) return null;
    final text = raw.trim();
    if (text.isEmpty) return null;
    final ids = [for (final c in _mgr.activeConnections) c.serverId];
    if (ids.contains(text)) return text;
    final needle = HubEndpoint.normalize(text);
    for (final id in ids) {
      if (HubEndpoint.normalize(id) == needle) return id;
    }
    final parsed = HubEndpoint.parse(text);
    if (parsed != null) {
      final host = HubEndpoint.normalize(parsed.host);
      for (final conn in _mgr.activeConnections) {
        final name = conn.hostName ?? conn.serverName;
        if (name == null || name.isEmpty) continue;
        if (conn.port != parsed.port) continue;
        if (HubEndpoint.normalize(name) == host) return conn.serverId;
      }
    }
    return null;
  }

  // -------------------------------------------------------------------------
  // Penerusan sinyal relay
  // -------------------------------------------------------------------------

  /// Teruskan pesan relay dari [fromServerId] ke server tujuan (`to`).
  void forwardRelay(String fromServerId, SignalMessage msg) {
    _forward(fromServerId, msg, preserveFrom: false);
  }

  /// Teruskan `file_uploaded` beralamat ke PC tujuan (Stage 5).
  ///
  /// Berbeda dari sinyal relay, field `from` **tidak** ditulis ulang: PC
  /// tujuan mencocokkannya dengan `parentId` yang dihitung hub sendiri. Bila
  /// HP menulis ulang `from` dengan `serverId` versinya (bisa hostname mDNS
  /// sedangkan hub memakai IP), pencocokan gagal dan berkas tidak pernah
  /// ditarik.
  ///
  /// Pengumuman biasa (tanpa `to`) diabaikan — bukan perintah tarik.
  void forwardFileUpload(String fromServerId, SignalMessage msg) {
    final to = msg.str('to');
    if (to == null || to.isEmpty) return;
    _forward(fromServerId, msg, preserveFrom: true);
  }

  void _forward(
    String fromServerId,
    SignalMessage msg, {
    required bool preserveFrom,
  }) {
    final target = relayTarget(
      fromServerId: fromServerId,
      to: msg.str('to'),
      connected: [
        for (final c in _mgr.activeConnections)
          if (c.isConnected) c.serverId,
      ],
    );
    if (target == null) {
      _log.debug(
        LogSource.signaling,
        'pesan relay ${msg.type.wire} dari $fromServerId dibuang '
        '(to: ${msg.str('to') ?? '-'})',
      );
      return;
    }
    // Tulis ulang `from`/`to` memakai identitas yang dipakai HP
    // (`serverId`), bukan identitas yang dihitung PC sendiri: hub bisa
    // menghitung IP sedangkan HP mengenalnya sebagai hostname mDNS. Tanpa
    // ini balasan leaf tidak akan cocok dengan daftar koneksi HP.
    // Untuk `file_uploaded`, `from` sengaja dibiarkan apa adanya.
    final forwarded = SignalMessage(
      type: msg.type,
      payload: {
        ...msg.payload,
        if (!preserveFrom) 'from': fromServerId,
        'to': target,
      },
    );
    if (!_mgr.sendTo(target, forwarded)) {
      _log.warn(
        LogSource.signaling,
        'gagal meneruskan ${msg.type.wire} ke $target',
      );
    }
  }
}

final hubSelectorProvider = NotifierProvider<HubSelector, HubSelection>(
  HubSelector.new,
);

/// `ServerConnection` hub saat ini (null bila relay tidak aktif).
final hubConnectionProvider = Provider<ServerConnection?>((ref) {
  final id = ref.watch(hubSelectorProvider).hubServerId;
  if (id == null) return null;
  return ref.read(connectionManagerProvider.notifier).connection(id);
});

/// True bila HP sedang mengirim lewat hub (1 encoder).
final relayActiveProvider = Provider<bool>(
  (ref) => ref.watch(hubSelectorProvider).relayActive,
);
