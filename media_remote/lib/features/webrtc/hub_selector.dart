import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../signaling/connection_manager.dart';
import '../signaling/connection_state.dart';
import '../signaling/server_connection.dart';

/// Peran relay yang diketahui HP dari `topology_update` server.
class HubSelection {
  const HubSelection({this.hubServerId, this.childIds = const []});

  /// `host:port` PC yang menyatakan dirinya hub (mis. `192.168.1.10:45678`).
  ///
  /// Null berarti relay tidak aktif — HP kembali mengirim ke semua PC (mesh).
  final String? hubServerId;

  /// Anak dari hub (dilaporkan hub lewat `topology_update.childIds`).
  ///
  /// Dipakai untuk panel topologi (Stage 6). HP **tidak** membuka sesi media
  /// ke anak-anak ini.
  final List<String> childIds;

  bool get relayActive => hubServerId != null;

  /// Kembali ke mesh (relay dimatikan hub).
  static const inactive = HubSelection();

  @override
  String toString() =>
      'HubSelection(hub: $hubServerId, children: ${childIds.length})';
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

    // Hub putus (entri koneksi tetap ada, hanya phase-nya berubah) → kembali
    // ke mesh supaya stream tetap sampai ke PC lain yang masih terhubung.
    final hubId = state.hubServerId;
    if (hubId != null &&
        next.connections[hubId]?.phase != ConnectionPhase.connected) {
      _log.warn(LogSource.webrtc, 'hub $hubId terputus, kembali ke mesh');
      state = HubSelection.inactive;
      _lastCandidates = null;
    }

    // Set PC berubah → beri tahu hub kandidat leaf yang baru.
    if (state.relayActive) _publishLeafCandidates();
  }

  void _detachAll() {
    for (final conn in _mgr.activeConnections) {
      conn.removeHandler(MessageType.topologyUpdate);
      conn.removeHandler(MessageType.relayOffer);
      conn.removeHandler(MessageType.relayAnswer);
      conn.removeHandler(MessageType.relayIce);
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
      final changed = state.hubServerId != serverId;
      state = HubSelection(
        hubServerId: serverId,
        childIds: childIds ?? const [],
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
      state = HubSelection.inactive;
      _lastCandidates = null;
    }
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
  // Penerusan sinyal relay
  // -------------------------------------------------------------------------

  /// Teruskan pesan relay dari [fromServerId] ke server tujuan (`to`).
  void forwardRelay(String fromServerId, SignalMessage msg) {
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
    final forwarded = SignalMessage(
      type: msg.type,
      payload: {...msg.payload, 'from': fromServerId, 'to': target},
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
