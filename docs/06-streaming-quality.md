# 06 — Strategi Kualitas Streaming Multi-Source

Konteks: hingga 9 HP mengirim ke satu PC. Bottleneck utama adalah **decode di PC** dan **total bitrate Wi-Fi**, bukan encode di HP.

## Codec

- Utamakan **H.264** (hardware encoder di hampir semua Android, hardware decoder di PC). Fallback VP8.
- Remote: setelah `addTrack`, panggil `transceiver.setCodecPreferences` dengan H.264 di depan jika tersedia (`RTCRtpSender.getCapabilities('video')`). Jika API tidak tersedia di versi `flutter_webrtc`, manipulasi SDP: pindahkan payload type H.264 ke depan `m=video`.
- Profil H.264 `42e01f` (constrained baseline) paling luas didukung.
- Server mengumumkan `capabilities.h264` dari `hello`; jika HP tidak mendukung, biarkan VP8 dan turunkan profil satu tingkat.

## degradationPreference

| Kind | Preferensi | Alasan |
|---|---|---|
| `screen` | `maintain-resolution` | teks harus terbaca; fps boleh turun |
| `camera` | `balanced` | gerak & detail seimbang |

Diset via `sender.parameters.degradationPreference` lalu `setParameters`.

## Profil

| Profil | Resolusi | FPS | Bitrate target | `scaleResolutionDownBy` (dari 1080p) |
|---|---|---|---|---|
| `low` | 854×480 | 20 | 600 kbps | 2.25 |
| `medium` | 1280×720 | 30 | 1500 kbps | 1.5 |
| `high` | 1920×1080 | 30 | 3500 kbps | 1.0 |

Capture awal di remote mengikuti preset resolusi yang dipilih user (bawaan
`auto`): `auto` → 720p untuk ≤2 PC tujuan, ~540p untuk 3–4 PC, 480p untuk 5+
PC. Layar mengikuti resolusi layar (MediaProjection tidak bisa di-resize),
kamera dibuka ulang pada ukuran preset. Penyesuaian selanjutnya hanya lewat
`setParameters` (`scaleResolutionDownBy`) — tanpa renegosiasi.

### Skala output dari HP

User di HP bisa memilih skala 100% / 75% / 50%. Ini diterapkan lewat
`scaleResolutionDownBy` di encoder, untuk **semua** PC tujuan (satu encoder
per PeerSession).

Faktor `scaleDown` yang dikirim server dihitung relatif terhadap 1080p
(`1080 / tinggiProfil`). Karena capture HP bisa sudah lebih kecil dari
1080p, remote menerjemahkan ulang faktor itu terhadap tinggi capture lokal
sendiri (`serverScaleToCapture`) supaya ukuran tidak ter-downscale dua kali.
Faktor server dan faktor user digabung dengan mengambil yang lebih agresif
(`effectiveScaleDown`).

## Aturan Penetapan Profil (QualityManager)

Dievaluasi setiap `StageState` berubah dan setiap 10 s:

1. Untuk tiap stream live, tentukan **posisi**: `mainProgram` (slot index 0 Program atau slot terbesar), `smallProgram`, `preview`, `hidden`.
2. Profil awal: `mainProgram → high`, `smallProgram → medium` jika slot ≥ 40% lebar canvas, selain itu `low`; `preview → low`; `hidden → low`.
3. Jika `pauseHidden` aktif: `hidden` → `quality_request {maxFps: 1, maxBitrateKbps: 100}` (video hampir diam, koneksi tetap hidup).
4. **Budget**: `sum(bitrate) ≤ budgetKbps` (default 25 000). Jika melebihi, turunkan satu tingkat mulai dari posisi `hidden` → `preview` → `smallProgram`; `mainProgram` diturunkan terakhir.
5. Kirim `quality_request` hanya bila profil berubah (hindari spam).
6. Hysteresis: kenaikan profil ditunda 5 s setelah penurunan terakhir.

## Adaptasi Berdasarkan Jaringan

Dari `stats` remote (loss, rtt) dan `getStats()` server (packetsLost, jitter, framesDropped):

- `lossPct > 5` selama 3 sampel berturut (6 s) → turun satu tingkat untuk stream itu, catat `degradedUntil`.
- `lossPct < 1` dan `rtt < 100` selama 10 sampel (20 s) → kembali ke profil yang ditetapkan Stage.
- Penurunan karena jaringan tidak pernah melebihi batas bawah `low`.

## Audio dari HP (share layar & kamera)

### Share layar di Android tidak pernah membawa audio

`getDisplayMedia` di Android **tidak pernah** mengembalikan track audio.
Di `flutter_webrtc` → `GetUserMediaImpl.getDisplayMedia` array `audioTracks`
selalu diisi kosong, jadi flag `'audio': true` pada constraints **diabaikan**.
Konsekuensinya:

- Flag `audio: true` di `getDisplayMedia` bukan bukti mikrofon aktif.
- Capture audio mikrofon yang terpisah harus diminta eksplisit.

### Cara yang benar: mikrofon dicapture terpisah lalu digabung

Remote (`media_remote/lib/features/webrtc/peer_session_manager.dart`,
`_ensureMicTrack`):

1. `getDisplayMedia({'audio': useMic, 'video': ...})` → stream video.
2. Bila stream belum punya track audio dan mikrofon diminta:
   `getUserMedia({'audio': true, 'video': false})` → track mikrofon, lalu
   `stream.addTrack(micTrack)` ke stream yang **sama**.
3. `micEnabled` diisi dari hasil nyata (`stream.getAudioTracks().isNotEmpty`),
   bukan dari flag yang diminta.

Semua PC tujuan memakai `MediaStream` yang sama, jadi satu track mikrofon
ter-encode di setiap PC (encoder audio jauh lebih murah daripada video).

### Snapshot stream di server

Server membuat snapshot `MediaStream` **per event `onTrack`**. Track audio
biasanya tiba **setelah** video, jadi snapshot pertama hanya berisi video.
Konsekuensi & penanganannya:

- `PeerManager.onTrack` → `RendererPool.rebindSource(sourceId, stream)`
  (arahkan renderer ke snapshot terbaru).
- `RelayManager` menunggu `sourceSettleDelay` (400 ms) sebelum membangun link
  relay, supaya link dibuat sekali dengan track lengkap.
- `RelayLeaf._addSource` meng-update snapshot tiap track baru datang, bukan
  berhenti di track pertama.
- `MediaSource.hasAudio` dihitung dari track yang benar-benar ada — bukan
  hardcode `true`.

### Status audio di server (dikirim HP, dicatat server)

- HP mengirim `stream_started{hasAudio: …}` — nilainya berasal dari
  `stream.getAudioTracks().isNotEmpty` **setelah** track mikrofon digabung.
- Server **mencatat** payload itu di `DeviceRegistry` (`ActiveStream.hasAudio`)
  sehingga UI perangkat bisa menampilkan status audio. Sebelumnya payloadnya
  ada di protokol tapi diabaikan server.
- Selain itu, saat track audio benar-benar tiba lewat `onTrack`, server
  menandai stream punya audio — itu bukti track mic masuk ke server, bukan
  sekadar klaim HP.

### Cara menguji tanpa perangkat

```bash
tools/audio_check.sh
```

Yang terverifikasi: keputusan capture mic di sisi remote, penerimaan
`stream_started.hasAudio` oleh server, penandaan stream saat track audio
tiba, dan kejujuran `MediaSource.hasAudio`.

Yang **tidak** terverifikasi tanpa perangkat: audio benar-benar terdengar di
output server, latensi (glass-to-glass), mutu encoding, dan perilaku saat
izin mic dicabut di tengah share.

Tanpa `rebindSource`, `RTCVideoRenderer.setVolume` (yang iterasi
`getAudioTracks()` dari snapshot) tidak pernah menyentuh track audio, jadi
slider volume/dbisu tidak berpengaruh pada suara.

## Biaya Decode di PC

- Perkiraan: 1080p30 H.264 ≈ 1 core modern/ 3–4 stream dengan hardware decode; 720p30 ≈ 2× lebih ringan; 480p ≈ 4×.
- Target 9 stream: 1×high + 8×low ≈ setara 3 stream 1080p → aman di i5 gen 8 dengan iGPU.
- Grid 3×3 tanpa slot utama: 9×low.
- `RendererPool.maxRenderers` default 16; halaman Konten dibatasi 6 preview live; Preview + Program maksimum 18 slot teoretis tetapi praktis ≤ 12 karena layout terbesar 9 + PiP.
- Thumbnail Konten boleh memakai `RTCVideoView` dengan `filterQuality: FilterQuality.low`.

## Pengukuran via `getStats()`

Server tiap 2 s per PeerConnection:
- `inbound-rtp` (video): `framesPerSecond`, `frameWidth/Height`, `bytesReceived` → bitrate delta, `packetsLost`, `jitter`, `framesDropped`.
- `candidate-pair` dengan `nominated/selected` = true: `currentRoundTripTime`, `availableIncomingBitrate`.
- `local-candidate`/`remote-candidate` dari pair terpilih: `protocol`, `candidateType`.
- `inbound-rtp` (audio): `audioLevel` → VU meter.

Hasil disimpan ke `DeviceRegistry` dan ditampilkan di Perangkat/Beranda/overlay Stage.

## Reconnect & ICE Restart

- `iceConnectionState`: `disconnected` → tunggu 3 s; jika belum `connected` → `restartIce` (remote `createOffer({iceRestart:true})`), maks 3×.
- `failed` → langsung restart; jika 3× gagal → remote tutup PC, buat baru, kirim `stream_started` ulang dengan `streamId` sama.
- WebSocket putus → remote backoff 1/2/5/10 s; setelah `hello_ack`, remote mengirim ulang `stream_started` untuk stream aktif lalu offer baru; server mencocokkan `deviceId:streamId` sehingga slot di Stage tetap.
- Server menahan `MediaSource` yang `signalLost` selama `lostGraceSec` (default 10) sebelum slot dikosongkan.
- Server **tidak** langsung menutup PC yang `failed`: ditunggu 20 s (`PeerManager.failedGrace`) agar ICE restart dari HP bisa memakai PC yang sama (DTLS tetap cocok). PC `closed` dibuang langsung.
- Server membedakan ICE restart dari PC baru lewat fingerprint DTLS di offer (`sdp_utils.dart`): fingerprint berubah → PC server lama dibuang dan dibuat baru; offer ulang untuk stream yang sudah ada tidak dihitung ke batas `maxStreams`.
- `config_update {iceRestart: true}` → remote `setConfiguration` (ICE server/mode baru) lalu ICE restart; bila `setConfiguration` gagal, PC dibuat ulang.
- Implementasi: remote `reconnect_policy.dart` (mesin status murni, diuji tanpa plugin) + `RtcSender`; server `PeerManager`.

## Ringkasan Parameter Config

```json
{ "budgetKbps": 25000, "maxStreams": 9, "defaultProfile": "medium",
  "pauseHidden": false, "lostGraceSec": 10, "maxRenderers": 16,
  "profiles": { "low": {"w":854,"h":480,"fps":20,"kbps":600},
                "medium": {"w":1280,"h":720,"fps":30,"kbps":1500},
                "high": {"w":1920,"h":1080,"fps":30,"kbps":3500} } }
```
