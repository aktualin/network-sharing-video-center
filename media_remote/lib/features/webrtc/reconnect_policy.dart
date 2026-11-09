/// Status ICE yang relevan untuk kebijakan reconnect (netral, tanpa plugin).
enum IceStatus { checking, connected, disconnected, failed, closed }

/// Tindakan yang harus dilakukan pengirim.
enum ReconnectAction {
  /// Tidak perlu apa-apa.
  none,

  /// Tunggu [ReconnectPolicy.disconnectGrace], lalu panggil [ReconnectPolicy.onGraceElapsed].
  waitGrace,

  /// `createOffer({iceRestart: true})` di PC yang sama.
  restartIce,

  /// Tutup PC, buat baru, kirim ulang `stream_started` + offer (streamId sama).
  recreatePeer,

  /// Sudah dicoba berkali-kali; tampilkan error ke pengguna.
  giveUp,
}

/// Kebijakan reconnect WebRTC di HP (docs/06: Reconnect & ICE Restart).
///
/// - `disconnected` → tunggu 3 s; masih belum `connected` → ICE restart.
/// - `failed` → ICE restart langsung.
/// - ICE restart maks 3× per putus; lewat itu → PC dibuat ulang.
/// - PC dibuat ulang maks 3×; lewat itu → menyerah.
class ReconnectPolicy {
  ReconnectPolicy({
    this.maxIceRestarts = 3,
    this.maxRecreates = 3,
    this.disconnectGrace = const Duration(seconds: 3),
  });

  final int maxIceRestarts;
  final int maxRecreates;
  final Duration disconnectGrace;

  int iceRestarts = 0;
  int recreates = 0;
  IceStatus _status = IceStatus.checking;
  bool _waiting = false;

  IceStatus get status => _status;

  ReconnectAction onIceStatus(IceStatus status) {
    _status = status;
    switch (status) {
      case IceStatus.connected:
        iceRestarts = 0;
        recreates = 0;
        _waiting = false;
        return ReconnectAction.none;
      case IceStatus.checking:
      case IceStatus.closed:
        return ReconnectAction.none;
      case IceStatus.disconnected:
        if (_waiting) return ReconnectAction.none;
        _waiting = true;
        return ReconnectAction.waitGrace;
      case IceStatus.failed:
        _waiting = false;
        return _escalate();
    }
  }

  /// Dipanggil setelah masa tunggu `disconnected` habis.
  ReconnectAction onGraceElapsed() {
    if (!_waiting) return ReconnectAction.none;
    _waiting = false;
    if (_status == IceStatus.connected) return ReconnectAction.none;
    return _escalate();
  }

  /// Server meminta ICE restart (`config_update.iceRestart`): tidak dihitung
  /// sebagai kegagalan.
  ReconnectAction onConfigChanged() => ReconnectAction.restartIce;

  /// PC baru sudah dibuat; hitungan ICE restart dimulai lagi.
  void onPeerRecreated() {
    iceRestarts = 0;
    _status = IceStatus.checking;
    _waiting = false;
  }

  void reset() {
    iceRestarts = 0;
    recreates = 0;
    _status = IceStatus.checking;
    _waiting = false;
  }

  ReconnectAction _escalate() {
    if (iceRestarts < maxIceRestarts) {
      iceRestarts++;
      return ReconnectAction.restartIce;
    }
    if (recreates < maxRecreates) {
      recreates++;
      return ReconnectAction.recreatePeer;
    }
    return ReconnectAction.giveUp;
  }
}
