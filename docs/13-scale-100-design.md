# 13 — Desain Skala 100 PC (NSVC v3)

Status: **Stage 0 — dokumen desain**. Tidak ada kode yang berubah di stage ini.
Sumber keputusan: `.claude/plans/scale-100-pc.md`.
Target rilis: 1 HP → 100 PC di LAN, tanpa layanan internet.

Semua angka di dokumen ini adalah **ESTIMASI**, kecuali dinyatakan lain.
Angka pasti (latensi, CPU, failover) baru diisi di Stage 7 →
[`14-scale-load-test-results.md`](14-scale-load-test-results.md).

---

## 1. Masalah

### 1.1 Mesh murni = N encoder di HP

Arsitektur sekarang (v2) adalah mesh: setiap HP yang berbagi membuat satu
`RTCPeerConnection` **per PC tujuan**.

- `media_remote/lib/features/webrtc/peer_session.dart:14-18` — "Satu
  RTCPeerConnection untuk satu server".
- `media_remote/lib/features/webrtc/peer_session_manager.dart:85` —
  `_sessions: Map<String, PeerSession>` keyed `serverId`.
- `media_remote/lib/features/webrtc/peer_session_manager.dart:228-261` —
  `_startStream` melakukan loop atas `ConnectionManager.activeConnections` dan
  membuka satu session per server.
- `media_remote/lib/features/webrtc/peer_session.dart:117-120` — tiap session
  memanggil `pc.addTrack(track, stream)` untuk track yang **sama**.

Karena `addTrack` per PC, libwebrtc menjalankan **encoder video terpisah per
PC**. Konsekuensinya:

| Jumlah PC tujuan | Encoder aktif di HP | Bitrate uplink HP (720p, `medium` = 1500 kbps) |
|---|---|---|
| 2 | 2 | ~3 Mbps |
| 8 | 8 | ~12 Mbps (serta 8× CPU encode) |
| 100 | 100 | ~150 Mbps (dan 100× CPU encode) |

Angka dari `media_server/lib/core/config/app_config.dart:64-68`
(`defaultProfiles`: low 600 kbps, medium 1500 kbps, high 3500 kbps) dan
`media_remote/lib/features/webrtc/capture_sizing.dart:7-20` (resolusi `auto`
turun ke 480p di ≥5 PC).

Pada 100 PC, HP harus menjalankan 100 encoder hardware secara paralel dan
mengirim 150–350 Mbps. Encoder HP adalah batas **fisik**, bukan masalah kode:
`TODO.md:413` sudah mencatat ini untuk 8 PC, dan angkanya linier.

### 1.2 Upload N kali

`media_remote/lib/features/upload/upload_service.dart:138-227` — `upload()`
loop `activeConnections`, `dio.post` multipart penuh ke
`http://host:port/api/upload` **per PC**, membaca file dari disk ulang tiap
iterasi (`MultipartFile.fromFile`).

File 2 GB (batas `media_server/lib/features/upload/file_store.dart:72`) ke
100 PC = **200 GB** keluar dari HP dan 100× baca disk di HP.

### 1.3 Yang **bukan** masalah

- **Signaling.** `media_remote/lib/features/signaling/connection_manager.dart:59`
  sudah memisahkan signaling (`Map<String, ServerConnection>`) dari media
  layer. Menambah relay tidak menyentuh jalur ini.
- **Server sebagai penerima.** `PeerManager` sudah menangani banyak HP; yang
  belum ada adalah arah **downstream** (server → PC).

---

## 2. Keputusan arsitektur

### 2.1 Tabel perbandingan

| Opsi | Keputusan | Alasan |
|---|---|---|
| **A. Hub/relay PC, re-encode di level aplikasi (Flutter/Dart)** | **Dipakai** | Reuse 100% infra yang ada: `RTCPeerConnection`, `SignalingHub`, HTTP upload. Tidak butuh proses native/runtime baru, bisa ship bertahap. |
| **B. SFU native (LiveKit / mediasoup / ion-sfu)** | **Ditunda** (revisit setelah Stage 7) | True zero-re-encode, tapi-butuh proses Node/Go/native terpisah di tiap PC hub → artefak deploy baru, lifecycle proses, attack surface tambahan. Bertentangan dengan posture "LAN-only, install sederhana" (`docs/01-requirements.md`). Secara struktur = "hub + ganti mesin forwarding", jadi layak jadi **stage lanjutan**, bukan prasyarat. |
| **C. RTP multicast LAN (IGMP)** | **Ditolak sebagai jalur utama** | Zero re-encode dan nol biaya fan-out, tapi bergantung IGMP snooping switch/router yang tidak bisa diverifikasi/dikontrol saat install; AP Wi-Fi konsumen sering drop multicast. Boleh jadi opsi lanjutan "wired-only" bila ada permintaan eksplisit. |

### 2.2 Koreksi penting: hub **tetap** re-encode

`flutter_webrtc ^1.6.3` (kedua app) adalah wrapper tipis atas
`RTCPeerConnection` / `addTrack` / `MediaStream`. **Tidak ada** primitive
forwarding RTP di binding Dart:

- tidak ada Insertable Streams,
- tidak ada `RTCRtpScriptTransform`,
- tidak ada akses `RtpSender` di level paket.

`addTrack(remoteTrack)` ke PC kedua **selalu** melewati encoder lagi. Maka
"hub forward tanpa re-encode" **tidak bisa** dicapai tanpa komponen native.

Yang benar-benar dicapai:

| Yang berubah | Sebelum (mesh) | Sesudah (hub) |
|---|---|---|
| Encoder di HP | N (N = jumlah PC) | **1** (hanya ke hub) |
| Encode di PC | 0 (PC hanya decode) | **1 set per node relay** (dihitung di §4) |
| Decode di PC | 1 per PC | 1 per PC leaf + 1 per node relay |
| Hop latensi | 1 (HP → PC) | 1..3 (HP → hub → sub-relay → leaf) |

Per tier, biaya encode **tidak menumpuk per kedalaman per node** — tapi
latensi bertambah satu hop per tier.

### 2.3 Konsekuensi yang harus diuji di Stage 2

`addTrack` dari `MediaStream` yang sama ke banyak PC **mungkin** tetap
menjalankan satu encoder per child di libwebrtc (bukan 1 encode dibagi).
Kalau terbukti, fan-out per node harus diturunkan dan tree diperdalam.
Ini peroxid **Stage 2** (sebelum Stage 3) — lihat §7 risiko 1.

---

## 3. Topologi

### 3.1 Diagram

```mermaid
flowchart TB
  subgraph HP[HP — 1 encoder]
    S[Stream HP 720p/480p]
  end

  HUB[Hub PC — tier 0\n1 decode + 1 set encode\nfan-out ≤ 20]
  R1[Sub-relay 1 — tier 1\n1 decode + 1 set encode]
  R2[Sub-relay 2 — tier 1]
  R3[Sub-relay 3 — tier 1]
  R4[Sub-relay 4 — tier 1]
  R5[Sub-relay 5 — tier 1]
  L[Leaf PC × 100\n1 decode, tanpa encode]

  S -->|offer/answer/ice — media| HUB
  HUB -->|relay_offer/answer/ice| R1 & R2 & R3 & R4 & R5
  R1 --> L
  R2 --> L
  R3 --> L
  R4 --> L
  R5 --> L

  HUB -.->|topology_update| R1 & R2 & R3 & R4 & R5
  HUB -.->|topology_update| S
  HUB -.->|hub_heartbeat 500ms| S & R1 & R2 & R3 & R4 & R5
```

### 3.2 Angka fan-out

- Fan-out default: **20** node anak per node relay (rentang yang diizinkan
  16–25).
- Kedalaman maksimum: **3 hop** untuk 100 PC.
- Bentuk tree untuk 100 PC (fan-out 20):
  - tier 0: 1 hub
  - tier 1: `ceil(99 / 20)` = **5 sub-relay**
  - tier 2: **99–100 leaf** (4 sub-relay berisi 20 leaf, 1 berisi 19–20)
  - total node: **106 PC** (1 + 5 + 100)
- Node leaf: hanya decode, tidak encode, tidak punya PC ke HP.

### 3.3 Peran node

Enum peran (akan ditambahkan di Stage 1 ke `shared/lib/src/protocol.dart`):

| Peran | Deskripsi | PC ke HP | PC ke anak | Encode ke anak |
|---|---|---|---|---|
| `none` | PC biasa, hanya menerima stream & menjalankan stage | tidak | tidak | tidak |
| `hub` | tier 0, menerima stream HP, fan-out ke sub-relay | tidak | ya | ya |
| `subRelay` | tier ≥ 1, menerima dari parent, fan-out ke leaf | tidak | ya | ya |
| `leaf` | ujung tree, hanya decode & tampil | tidak | tidak | tidak |

### 3.4 Siapa pegang signaling ke siapa

| Jalur | Protokol | Keterangan |
|---|---|---|
| HP → semua PC | WebSocket signaling yang ada (`hello`, `stage_command`, `quality_request`, `file_uploaded`, …) | **Tidak berubah.** HP tetap terhubung ke setiap PC untuk kontrol. Hanya jalur **media** yang dikurangi ke 1. |
| HP → hub | `offer` / `answer` / `ice` | Tidak berubah bentuknya; HP membuka tepat 1 `PeerSession` ke hub. |
| hub → sub-relay/leaf | `relay_offer` / `relay_answer` / `relay_ice` | Pesan **relay** terpisah dari `offer`/`answer`/`ice` supaya server tahu ini stream relay, bukan sumber. |
| node → anak | `topology_update` | Bentuk tree + peran saat ini; dikirim saat set child berubah. |
| hub → semua | `hub_heartbeat` (500 ms), `hub_failover` | Deteksi hub mati (Stage 4). |

Kunci: `serverId = host:port`; peta state di kedua app memakai key itu.

---

## 4. Estimasi CPU & bandwidth per node

> **Semua angka di bagian ini adalah ESTIMASI.** Diverifikasi di Stage 7.
> Rumus ditulis eksplisit supaya bisa dihitung ulang setelah pengukuran nyata.

### 4.1 Parameter dasar

Profil bitrate (`media_server/lib/core/config/app_config.dart:64-68`):

| Profil | Resolusi | FPS | Bitrate |
|---|---|---|---|
| `low` | 854×480 | 20 | 600 kbps |
| `medium` | 1280×720 | 30 | 1500 kbps |
| `high` | 1920×1080 | 30 | 3500 kbps |

Estimasi biaya CPU **per inti** (desktop x86, H.264):

| Operasi | 480p20 | 720p30 | 1080p30 | Sumber asumsi |
|---|---|---|---|---|
| Decode (software) | ~2 % | ~6 % | ~12 % | ~1 % inti per 1000 piksel/detik |
| Encode (software, x264) | ~8 % | ~25 % | ~50 % | rasio ~4:1 terhadap decode |
| Encode (hardware, NVENC/QSV) | ~1 % | ~3 % | ~5 % | encoder HW ada di semua PC showroom |

Angka ini **estimasi kasar dari prinsip pertama**, bukan hasil pengukuran. Stage 2
mengukur CPU hub sungguhan (`tools/perf_snapshot.sh` / `.ps1`) dan mengoreksi
tabel ini.

### 4.2 Biaya per node relay (fan-out F)

**Skenario A — encode dibagi (1 encoder per node, optimistis):**

```
CPU_node = Decode(1) + Encode(1)
BW_out   = F × b          (b = bitrate per stream anak)
BW_in    = b
```

**Skenario B — encode per child (1 encoder per PC anak, pesimis):**

```
CPU_node = Decode(1) + F × Encode(1)
BW_out   = F × b
BW_in    = b
```

> Skenario B punya **bandwidth sama** dengan A, tapi CPU berbeda `F` kali.
> Karena itu pengukuran Stage 2 mengukur CPU, bukan bandwidth.

### 4.3 Tabel biaya (b = 1500 kbps = 720p `medium`)

| Node | F | Skenario A (CPU) | Skenario B (CPU) | BW in | BW out |
|---|---|---|---|---|---|
| Hub (tier 0) | 5 | 6 % + 25 % = **31 %** | 6 % + 5×25 % = **131 %** | 1,5 Mbps | 7,5 Mbps |
| Sub-relay (tier 1) | 20 | 6 % + 25 % = **31 %** | 6 % + 20×25 % = **506 %** | 1,5 Mbps | 30 Mbps |
| Leaf | 0 | 6 % = **6 %** | 6 % = **6 %** | 1,5 Mbps | — |

**Bacaan:**

- Skenario B pada fan-out 20 **tidak layak** tanpa encoder hardware
  (506 % dari satu inti untuk satu sub-relay; dengan HW encode ~6 % + 20×3 % =
  66 % — masih di atas 1 inti, jadi butuh fan-out lebih kecil atau lebih
  banyak inti).
- Skenario A pada fan-out 20 **layak** (31 % dari satu inti).
- Karena itu **Stage 2 wajib mengukur** mana yang terjadi, dan Stage 3
  menentukan fan-out final (16–25) dari hasil itu.

Dengan encoder hardware (Skenario B, HW):

| Node | F | CPU (HW encode) |
|---|---|---|
| Hub | 5 | 6 % + 5×3 % = **21 %** |
| Sub-relay | 20 | 6 % + 20×3 % = **66 %** |

### 4.4 Latensi per hop

```
latensi_total = encode_HP + hop × (decode + encode + jaringan) + decode_leaf
```

| Komponen | Estimasi (LAN kabel gigabit) |
|---|---|
| Encode di HP | 10–30 ms |
| Decode di hub | 3–8 ms |
| Encode di node relay | 10–40 ms (SW), 3–10 ms (HW) |
| Jaringan per hop | 1–5 ms |
| Decode di leaf | 3–8 ms |

| Kedalaman | Estimasi p50 | Estimasi p95 | Target v3 |
|---|---|---|---|
| 1 hop (HP → hub → leaf, tanpa sub-relay) | 40–80 ms | 80–140 ms | — |
| 2 hop (+ 1 sub-relay) | 70–130 ms | 140–220 ms | — |
| 3 hop (kedalaman maks) | 100–180 ms | 200–320 ms | **p95 < 500 ms** |

Target p95 < 500 ms tetap tercapai pada kedalaman 3 menurut estimasi ini —
**dengan margin**. Margin ini hilang kalau ternyata per-child encode (Skenario
B) memaksa fan-out turun dan kedalaman naik ke 4–5.

### 4.5 Total bandwidth LAN (100 leaf, b = 1500 kbps)

```
BW_total = (jumlah edge × b) = 104 edge × 1,5 Mbps ≈ 156 Mbps agregat
```

Tercatat di banyak link sekaligus (link berbeda), jadi **bukan** 156 Mbps di
satu kabel — tiap node punya uplink ~1,5 Mbps dan downlink ~F×b. Yang perlu
dijaga: link hub → sub-relay membawa 20 × 1,5 = **30 Mbps** (masih jauh di
bawah 1 Gbps).

Kalau tree diperdalam (fan-out 8, kedalaman 4): total edge ≈ 112, BW per link
turun ke 8 × 1,5 = 12 Mbps, latensi naik ~1 hop. Trade-off yang harus
diukur, bukan ditebak.

---

## 5. Upload berantai

Dari §1.2: 2 GB × 100 PC = 200 GB dari HP.

Solusi v3 (dirinci di Stage 5):

1. HP meng-upload **sekali** ke hub (`POST /api/upload`, route yang sudah ada).
2. Hash SHA-256 dihitung streaming saat file dibaca (satu kali baca disk).
3. Hub memverifikasi checksum, lalu menyiarkan `file_uploaded` yang memuat
   `checksum` + `sourceHubId` + ukuran.
4. Node non-hub yang belum punya file menarik (`GET /api/files/<id>`) dari
   **parent-nya** — mengikuti tree, bukan langsung dari hub.
5. Tarik Partial: simpan `.part` + offset, lanjutkan dengan
   `Range: bytes=<offset>-`, verifikasi checksum, pindahkan ke final.
6. Node yang selesai menarik re-broadcast ke child-nya sendiri.

Efek: HP upload 1× (2 GB), total trafik LAN tetap ±200 GB tapi **tersebar**
dan **paralel**, dan bisa di-resume saat jaringan putus.

---

## 6. Daftar yang di-supersede

| Lokasi | Isi lama | Status baru |
|---|---|---|
| `TODO.md:399-400` | "8+ PC serentak, semua PC terima kualitas sama" | **Di-supersede.** v3: 100 PC lewat hub; kualitas tetap seragam, tapi encode terjadi di node relay. |
| `TODO.md:413` | "8 encoder paralel di HP — batas fisik" | **Di-supersede** oleh encode-tunggal-ke-hub. Batas fisik HP tetap ada, tapi hanya 1 encoder. |
| `TODO.md:415` | "Perubahan protokol memutus kompatibilitas" | Berlaku. Stage 1 menaikkan `protocolVersion` 1 → 2; **APK & server harus update bersamaan**. |
| `docs/03-protocol.md:118` | "Satu RTCPeerConnection per device" | Berubah menjadi "per **link** (HP→hub, hub→child)". |
| `docs/11-roadmap.md` bagian "Roadmap v2" | v2 multi-PC 8+ | Ditambah bagian "Roadmap v3 — Skala 100" (di bawah). |
| `docs/02-architecture.md:23` | `PeerManager[PeerManager deviceId→RTCPeerConnection]` | Ditambah `RelayManager` (Stage 2). |
| `docs/06-streaming-quality.md` | Budget 25 Mbps, `maxStreams` 9 | `maxStreams` tetap = batas **sumber** yang masuk ke satu server. Batas **leaf** per hub = config baru `maxRelayLeaves` (default 8, Stage 2) — bukan resource yang sama. |

---

## 7. Risiko terbuka

Angka-angka risiko di sini **tidak boleh disembunyikan** dan harus muncul apa adanya di
hasil Stage 7.

1. **Hub tetap re-encode.** Bukan zero-copy. SFU native (opsi B) ditunda,
   bukan ditolak selamanya. Bila re-encode per child terbukti (Skenario B),
   fan-out per node turun dan kedalaman naik — target p95 < 500 ms makin
   sulit dicapai.
2. **Hub = titik kontensi CPU.** Failover (Stage 4) hanya **memindahkan** titik
   kontensi, tidak menghilangkannya. Angka CPU hub adalah unknown terbesar
   sebelum Stage 7.
3. **Wi-Fi vs kabel.** Fan-out 16–25 diasumsikan PC **kabel**. Di Wi-Fi
   mungkin perlu tree lebih dalam / fan-out lebih kecil. Harus diuji nyata.
4. **mDNS Android dengan 100 server** belum terbukti (plugin `nsd`). Fallback
   manual IP + QR harus tetap jadi jalur utama di kelas ini.
5. **Bump protokol memutus semua APK/server lama sekaligus.** Stage 1 harus
   ship bersamaan di kedua app.
6. **Election dinamis ditunda.** Backup hub di-pin manual bukan solusi final
   untuk deployment tanpa operator.
7. **`addTrack` per child di hub mungkin tetap encoder per child** di
   libwebrtc (bukan 1 encode dibagi). Kalau terbukti, fan-out per node turun
   dan kedalaman naik; dicek di **Stage 2 sebelum Stage 3**.

---

## 8. Kriteria lulus (angka, wajib dilaporkan apa adanya)

Diisi di Stage 7 → `docs/14-scale-load-test-results.md`.

| Metrik | Target | Status |
|---|---|---|
| 100 PC semua tampil | < 10 s | belum diukur |
| p95 latensi glass-to-glass | < 500 ms | belum diukur |
| CPU HP sustained | < 60 % | belum diukur |
| CPU hub | laporkan angka nyata (unknown terbesar) | belum diukur |
| Failover hub | < 3 s | belum diukur |

Bila ada yang gagal: tulis angka asli + tandai **GAGAL** di tabel, lalu
fix-and-rerun terbatas. **Jangan turunkan target diam-diam.**

---

## 9. Peta stage (ringkas)

| Stage | Isi | Output utama |
|---|---|---|
| 0 | Dokumen desain + perbandingan | dokumen ini |
| 1 | Protokol v2 | `protocolVersion = 2`, `RelayRole`, pesan relay/topology |
| 2 | Hub tunggal, 1 HP → 8 PC | `RelayManager` (server), `hub_selector` (remote) |
| 3 | Tree bertingkat 1 → 100 | `topology_builder` (pure logic) + test |
| 4 | Failover hub < 3 s | `hub_election` + `hub_failover` |
| 5 | Upload berantai | checksum + resume + pull berantai |
| 6 | UI 100 PC + rate limit + observability | list builder, batch connect, panel topologi |
| 7 | Load test & chaos test | `docs/14-scale-load-test-results.md` |
