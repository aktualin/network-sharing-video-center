/// Aturan failover hub v3 — dipakai **kedua** sisi (server & HP) supaya
/// keputusannya identik: kapan hub dianggap mati, siapa pemenang bila ada dua
/// hub, dan bagaimana `host:port` ditafsirkan.
///
/// Semua fungsi/kelas di file ini murni: tidak ada Timer, socket, atau I/O,
/// sehingga bisa diuji tanpa WebRTC maupun jaringan.
library;

/// Heartbeat hub dikirim tiap 500 ms (Stage 4).
const Duration kHubHeartbeatInterval = Duration(milliseconds: 500);

/// Batas toleransi: 3 heartbeat hilang = 1,5 s.
///
/// Angka ini yang membuat target failover < 3 s mungkin; sisa waktunya dipakai
/// negosiasi ulang sesi media ke hub pengganti.
const Duration kHubHeartbeatTimeout = Duration(milliseconds: 1500);

/// Jumlah heartbeat yang boleh hilang sebelum failover (dokumentasi).
const int kHubMissedHeartbeats = 3;

/// Interval watchdog di HP. Lebih kecil dari timeout supaya deteksi tidak
/// menunggu kelipatan heartbeat.
const Duration kHubWatchdogInterval = Duration(milliseconds: 200);

/// Nilai `hub_failover.graceDeadlineMs` yang dikirim HP.
///
/// 0 = hub lama langsung berhenti. Field tetap ada di protokol untuk
/// kompatibilitas; penerima saat ini belum memakainya (hub lama sudah mati
/// saat failover terjadi).
const int kHubFailoverGraceMs = 0;

/// `host:port` — bentuk identitas yang dipakai HP untuk menyebut PC.
///
/// IPv6 literal tidak didukung (proyek ini LAN IPv4/mDNS), sama seperti
/// `serverId` di seluruh kode.
class HubEndpoint {
  const HubEndpoint({required this.host, required this.port});

  final String host;
  final int port;

  String get id => '$host:$port';

  /// Parse `host:port`; null bila tidak valid.
  ///
  /// Menerima `.local` dan nama host apa pun (tanpa spasi/skema/path).
  static HubEndpoint? parse(String? raw) {
    if (raw == null) return null;
    final text = raw.trim();
    if (text.isEmpty) return null;
    final idx = text.lastIndexOf(':');
    if (idx <= 0 || idx == text.length - 1) return null;
    final host = text.substring(0, idx);
    final port = int.tryParse(text.substring(idx + 1));
    if (port == null || port < 1 || port > 65535) return null;
    if (host.contains(':') ||
        host.contains('/') ||
        host.contains(r'\') ||
        host.contains(' ')) {
      return null;
    }
    return HubEndpoint(host: host, port: port);
  }

  /// Bentuk normal untuk membandingkan alias: huruf kecil, `.local` dibuang.
  static String normalize(String raw) {
    var text = raw.trim().toLowerCase();
    final idx = text.lastIndexOf(':');
    final host = idx > 0 ? text.substring(0, idx) : text;
    final port = idx > 0 ? text.substring(idx + 1) : '';
    var bare = host;
    if (bare.endsWith('.local')) {
      bare = bare.substring(0, bare.length - '.local'.length);
    }
    return port.isEmpty ? bare : '$bare:$port';
  }

  @override
  String toString() => id;

  @override
  bool operator ==(Object other) =>
      other is HubEndpoint && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);
}

/// Pemenang bila dua PC sama-sama mengaku hub.
///
/// Aturannya **deterministik** dan tidak butuh konsensus: id terkecil
/// (perbandingan string, bukan angka) menang, sehingga semua HP yang melihat
/// pasangan hub yang sama mengambil keputusan yang sama. Hub yang kalah
/// menerima `error{code: TOPOLOGY_CONFLICT, winnerHubId}` dari HP lalu
/// berhenti menjadi hub.
String? resolveHubConflict(Iterable<String> hubIds) {
  final ids = hubIds.where((id) => id.isNotEmpty).toList()..sort();
  return ids.isEmpty ? null : ids.first;
}

/// Pemenang dan yang kalah dari dua hub yang sama-sama aktif.
///
/// HP memakai ini untuk memutuskan siapa yang tetap menjadi hub dan siapa yang
/// harus berhenti (`error{TOPOLOGY_CONFLICT}`). Null bila tidak ada id yang
/// bisa dipilih.
({String winner, String loser})? hubConflict({
  required String current,
  required String candidate,
}) {
  final winner = resolveHubConflict([current, candidate]);
  if (winner == null) return null;
  return (winner: winner, loser: winner == current ? candidate : current);
}

/// Monitor heartbeat hub — murni, waktu diinjeksi supaya bisa diuji.
///
/// HP memanggil [record] tiap `hub_heartbeat` dan [expired] dari watchdog.
/// Tanpa heartbeat sama sekali [expired] selalu false: hub versi lama (Stage
/// 3) tidak mengirim heartbeat dan tidak boleh dianggap mati hanya karena
/// diam.
class HubHeartbeatMonitor {
  HubHeartbeatMonitor({this.timeout = kHubHeartbeatTimeout});

  final Duration timeout;

  String? _hubId;
  int _seq = -1;
  DateTime? _lastSeen;

  /// Hub yang heartbeat-nya sedang dipantau.
  String? get hubId => _hubId;

  /// `seq` terakhir yang diterima (diagnostik/log).
  int get seq => _seq;

  /// Kapan heartbeat terakhir diterima; null = belum pernah.
  DateTime? get lastSeen => _lastSeen;

  /// Sudah ada heartbeat masuk untuk hub ini.
  bool get hasSignal => _lastSeen != null;

  /// Catat heartbeat. Mengembalikan false bila sampelnya tidak berubah.
  bool record({required String hubId, required int seq, required DateTime at}) {
    final changed = hubId != _hubId || seq != _seq || _lastSeen == null;
    _hubId = hubId;
    _seq = seq;
    _lastSeen = at;
    return changed;
  }

  /// Mulai memantau [hubId] dari nol (hub berganti).
  void start(String hubId) {
    _hubId = hubId;
    _seq = -1;
    _lastSeen = null;
  }

  /// Hub dianggap mati bila heartbeat terakhir lebih tua dari [timeout].
  bool expired(DateTime now) {
    final seen = _lastSeen;
    if (seen == null) return false;
    return !now.isBefore(seen.add(timeout));
  }

  void reset() {
    _hubId = null;
    _seq = -1;
    _lastSeen = null;
  }
}

/// Backup yang layak dipromosikan saat hub hilang.
///
/// Backup dipilih manual oleh operator (`relayBackupHubId`) lalu diumumkan hub
/// lewat `topology_update.backupId`. HP hanya boleh mempromosikan backup yang
/// benar-benar sedang terhubung ke HP itu — kalau tidak, lebih baik kembali
/// ke mesh daripada mengirim `hub_failover` ke alamat yang tak terjangkau.
String? failoverTarget({
  required String? backupId,
  required String? currentHubId,
  required Iterable<String> connected,
}) {
  if (backupId == null || backupId.isEmpty) return null;
  if (backupId == currentHubId) return null;
  if (!connected.contains(backupId)) return null;
  return backupId;
}
