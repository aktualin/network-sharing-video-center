# 07 — Mode Transport TCP/UDP

Empat mode, dipilih di halaman Jaringan dan disebarkan lewat `config_update`.

| Mode | `iceTransportPolicy` | Filter candidate | ICE server | Kapan |
|---|---|---|---|---|
| `auto` | `all` | tidak ada | STUN (+TURN opsional) | default; UDP dipilih ICE karena prioritas lebih tinggi, TCP/relay fallback |
| `udp_only` | `all` | buang `protocol == "tcp"` lokal & remote | STUN | LAN bersih, latensi terendah |
| `tcp_only` | `all` | buang `protocol == "udp"` lokal & remote | TURN `?transport=tcp` **wajib** untuk andal | firewall memblokir UDP |
| `relay_only` | `relay` | tidak perlu (ICE hanya menghasilkan relay) | TURN wajib | uji TURN / NAT ketat |

## Implementasi di `flutter_webrtc`

### RTCConfiguration
```dart
Map<String, dynamic> buildRtcConfig(NetworkConfig c) => {
  'iceServers': c.iceServers.map((s) => {
    'urls': s.urls, if (s.username != null) 'username': s.username,
    if (s.credential != null) 'credential': s.credential,
  }).toList(),
  'iceTransportPolicy': c.mode == TransportMode.relayOnly ? 'relay' : 'all',
  'sdpSemantics': 'unified-plan',
  'bundlePolicy': 'max-bundle',
  'rtcpMuxPolicy': 'require',
  'iceCandidatePoolSize': 2,
};
```

### Filter candidate (`ice_filter.dart`, identik di kedua app)
```dart
bool allowCandidate(RTCIceCandidate c, TransportMode mode) {
  final proto = _protocolOf(c.candidate); // parse token ke-3: "udp" | "tcp"
  switch (mode) {
    case TransportMode.udpOnly: return proto == 'udp';
    case TransportMode.tcpOnly: return proto == 'tcp';
    default: return true;
  }
}
```
Dipakai di dua titik: (1) `pc.onIceCandidate` sebelum mengirim `ice`; (2) saat menerima `ice` sebelum `pc.addCandidate`. Catatan: dalam `tcp_only`, ICE-TCP host candidate hanya dihasilkan jika `RTCPeerConnection` dibuat dengan `tcpCandidatePolicy` enabled (default di libwebrtc) dan TURN-TCP disediakan; tanpa TURN, koneksi TCP langsung antar host sering gagal (passive/active mismatch) → UI menampilkan peringatan.

### Relay only
`iceTransportPolicy: 'relay'` cukup; semua candidate host/srflx dibuang oleh libwebrtc.

## Membaca Transport Aktif

```dart
Future<TransportInfo?> readTransport(RTCPeerConnection pc) async {
  final reports = await pc.getStats();
  final pairs = reports.where((r) => r.type == 'candidate-pair' &&
      (r.values['selected'] == true || r.values['nominated'] == true) &&
      r.values['state'] == 'succeeded');
  if (pairs.isEmpty) return null;
  final pair = pairs.first;
  final local = reports.firstWhere((r) => r.id == pair.values['localCandidateId']);
  final remote = reports.firstWhere((r) => r.id == pair.values['remoteCandidateId']);
  return TransportInfo(
    protocol: local.values['protocol'],            // udp | tcp
    localType: local.values['candidateType'],      // host | srflx | prflx | relay
    remoteType: remote.values['candidateType'],
    rttMs: ((pair.values['currentRoundTripTime'] ?? 0) * 1000).round(),
  );
}
```
Label `TransportChip`: `relay` jika salah satu tipe `relay`; selain itu `UDP`/`TCP` dari `protocol`.

Catatan: di beberapa versi, `selected` tidak ada; pakai `nominated` + `state == succeeded`; jika beberapa, pilih yang `bytesReceived` terbesar.

## Distribusi ke HP

1. Operator ubah mode/ICE → `ConfigStore.save`.
2. "Terapkan ke perangkat aktif" → `config_update {transportMode, iceServers, iceRestart: true}` ke semua device.
3. Remote: simpan config, rebuild `RTCConfiguration` → `pc.setConfiguration(newConfig)` (jika didukung) lalu `createOffer({iceRestart: true})` per stream; jika `setConfiguration` tidak tersedia, tutup PC dan buat ulang (stream akan terputus ~1–2 s).
4. Server menerima offer baru pada PC yang sama (sudah dengan config baru karena server juga rebuild config sebelum broadcast), menjawab, dan kolom Transport diperbarui dalam ≤ 4 s.

## Plus–Minus

| Mode | + | − |
|---|---|---|
| auto | tanpa konfigurasi; fallback otomatis | transport bisa berubah tanpa disadari |
| udp_only | latensi/jitter terendah; tidak ada HOL blocking | gagal total jika UDP diblokir |
| tcp_only | lolos firewall ketat | latensi lebih tinggi; HOL blocking; butuh TURN-TCP |
| relay_only | jalur pasti, mudah di-debug | semua traffic lewat TURN (CPU/bandwidth server TURN); latensi +1 hop |

## Uji

- Lihat kolom Transport di Perangkat: `UDP host` (LAN langsung), `TCP relay` (TURN TCP), dsb.
- Mode `udp_only` + blokir UDP di router → harus gagal dengan `iceConnectionState failed` dan UI menampilkan "Koneksi gagal: UDP diblokir?".
- Mode `tcp_only` tanpa TURN → peringatan oranye di halaman Jaringan sebelum simpan.
