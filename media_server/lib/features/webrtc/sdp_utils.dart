// File ini identik di media_server dan media_remote. Ubah keduanya bersamaan.

/// Sidik jari DTLS (`a=fingerprint:`) dari SDP; null kalau tidak ada.
///
/// Dipakai untuk membedakan ICE restart (PeerConnection yang sama di HP,
/// fingerprint sama) dari PeerConnection baru (fingerprint berbeda) yang
/// butuh PeerConnection baru juga di server.
String? sdpFingerprint(String sdp) {
  for (final raw in sdp.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('a=fingerprint:')) {
      return line.substring('a=fingerprint:'.length).trim().toLowerCase();
    }
  }
  return null;
}

/// `ice-ufrag` pertama di SDP; berubah saat ICE restart.
String? sdpIceUfrag(String sdp) {
  for (final raw in sdp.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('a=ice-ufrag:')) return line.substring('a=ice-ufrag:'.length).trim();
  }
  return null;
}
