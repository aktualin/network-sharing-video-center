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
PC**. Konsekuensinya (bitrate per PC = 1,5–3,5 Mbps untuk `medium`–`high`,
`media_server/lib/core/config/app_config.dart:64-68`):

| Jumlah PC tujuan | Encoder aktif di HP | Uplink HP (1,5–3,5 Mbps/PC) | Resolusi capture (`auto`) |
|---|---|---|---|
| 2 | 2 | 3–7 Mbps | 1280×720 |
| 8 | 8 | 12–28 Mbps | 640×480 |
| 100 | 100 | **150–350 Mbps** | 640×480 |

Resolusi `auto` turun sesuai jumlah PC tujuan
(`media_remote/lib/features/webrtc/capture_sizing.dart:7-20`): 720p untuk ≤2
PC, 960×540 untuk 3–4, 480p untuk ≥5.

Pada 100 PC, HP harus menjalankan 100 encoder hardware secara paralel dan
mengirim 150–350 Mbps (batas atasnya `high` 3,5 Mbps × 100 = 350 Mbps).
Encoder HP adalah batas **fisik**, bukan masalah kode: `TODO.md:413` sudah
mencatat ini untuk 8 PC, dan angkanya linier.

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
| Hop latensi | 1 (HP → PC) | 2..4 (HP → hub → sub-relay → leaf) |

Per lapis, biaya encode **tidak menumpuk per kedalaman per node** — tapi
latensi bertambah satu hop jaringan per lapis.

### 2.3 Konsekuensi yang harus diuji di Stage 2

`addTrack` dari `MediaStream` yang sama ke banyak PC **mungkin** tetap
menjalankan satu encoder per child di libwebrtc (bukan 1 encode dibagi).
Kalau terbukti, fan-out per node harus diturunkan dan tree diperdalam.
Ini peroxid **Stage 2** (sebelum Stage 3) — lihat §7 risiko 1 dan matriks
CPU di §4.3b (Skenario B vs A).

---

## 3. Topologi

### 3.1 Diagram

```mermaid
flowchart TB
  subgraph HP[HP — 1 encoder]
    S[Stream HP 480p/720p]
  end

  HUB[Hub PC — lapis 0\n1 decode + 1 set encode\nfan-out ≤ 20]
  A1[Sub-relay A — lapis 1\n1 decode + 1 set encode]
  A2[Sub-relay B — lapis 1]
  A3[Sub-relay C — lapis 1]
  A4[Sub-relay D — lapis 1]
  A5[Sub-relay E — lapis 1]
  L[Leaf PC — 100 node\n1 decode, tanpa encode]

  S -->|offer/answer/ice — media| HUB
  HUB -->|relay_offer/answer/ice| A1 & A2 & A3 & A4 & A5
  A1 --> L
  A2 --> L
  A3 --> L
  A4 --> L
  A5 --> L

  HUB -.->|topology_update| A1 & A2 & A3 & A4 & A5
  HUB -.->|topology_update| S
  HUB -.->|hub_heartbeat 500ms| S & A1 & A2 & A3 & A4 & A5
```

> Diagram menampilkan tree **kedalaman minimum** untuk 100 leaf (fan-out 20):
> HP → hub → 5 sub-relay → 100 leaf. Bentuk yang lebih dalam (4 lapis) adalah
> perluasan — dipakai kalau fan-out diturunkan, lihat §3.2.

### 3.2 Angka fan-out

- Fan-out default: **20** node anak per node relay (rentang yang diizinkan
  16–25).
- Kedalaman maksimum: **3 lapis node** — hub (lapis 0) + sub-relay (lapis 1)
  + leaf (lapis 2). Bentuk yang lebih dalam (4 lapis) hanya boleh bila
  `topology_builder` tidak bisa memenuhi fan-out dengan 3 lapis — dan itu
  perlu dicatat sebagai deviasi.

Dua cara membaca "100 PC", keduanya dicatat supaya tidak ambigu:

| Makna | Bentuk tree minimum (fan-out 20) | Total node | Lapis |
|---|---|---|---|
| **100 PC sebagai leaf** (100 PC yang *menampilkan* video) | 1 hub + 5 sub-relay + 100 leaf | **106** | 2 |
| **100 PC total** (termasuk hub & sub-relay) | 1 hub + 5 sub-relay + 94 leaf | **100** | 2 |

Perhitungan 100 leaf (fan-out 20): lapis 1 = `ceil(100 / 20)` = **5
sub-relay**; tiap sub-relay punya ≤ 20 leaf → total 100 leaf. **Lapis 2 sudah
cukup.**

Lapis 3 (4 lapis node total) dipakai hanya bila fan-out diturunkan. Contoh
100 leaf dengan fan-out 8: 1 hub → 13 sub-relay (lapis 1) → sebagian punya
sub-relay lapis 2 → 100 leaf, total node ≈ 114, latensi +1 lapis.

Tiap node relay tidak boleh punya > `fanOutMax` anak — dijamin
`topology_builder` (Stage 3), yang juga ditegaskan memilih **kedalaman
minimum** (bukan 3) bila cukup.

- Node leaf: hanya decode, tidak encode, tidak punya PC ke HP.

### 3.3 Peran node

Enum peran (akan ditambahkan di Stage 1 ke `shared/lib/src/protocol.dart`):

| Peran | Deskripsi | PC ke HP | PC ke anak | Encode ke anak |
|---|---|---|---|---|
| `none` | PC biasa, hanya menerima stream & menjalankan stage | tidak | tidak | tidak |
| `hub` | lapis 0, menerima stream HP, fan-out ke sub-relay | tidak | ya | ya |
| `subRelay` | lapis ≥ 1, menerima dari parent, fan-out ke leaf | tidak | ya | ya |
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
| Hub (lapis 0) | 5 | 6 % + 25 % = **31 %** | 6 % + 5×25 % = **131 %** | 1,5 Mbps | 7,5 Mbps |
| Sub-relay (lapis 1) | 20 | 6 % + 25 % = **31 %** | 6 % + 20×25 % = **506 %** | 1,5 Mbps | 30 Mbps |
| Leaf | 0 | 6 % = **6 %** | 6 % = **6 %** | 1,5 Mbps | — |

### 4.3b Matriks resolusi × bitrate × fan-out

Resolusi yang dipakai `auto` di HP (lihat §1.1): 720p (≤2 PC), 540p (3–4),
480p (≥5). Bitrate diambil dari `defaultProfiles` sebagai analog
(`medium` = 720p, `low` = 480p; 540p interpolasi antara keduanya).

**CPU node relay** (Skenario B = encode per child, worst case; Skenario A
satu encode per node):

| Resolusi | b (kbps) | Encode SW | Encode HW | CPU_A (F=20) | CPU_B (F=20) | BW_out (F=20) |
|---|---|---|---|---|---|---|
| 480p20 | 600 | ~8 % | ~1 % | 2 + 8 = **10 %** | 2 + 20×8 = **162 %** | 12 Mbps |
| 540p30 | 1000 | ~15 % | ~2 % | 4 + 15 = **19 %** | 4 + 20×15 = **304 %** | 20 Mbps |
| 720p30 | 1500 | ~25 % | ~3 % | 6 + 25 = **31 %** | 6 + 20×25 = **506 %** | 30 Mbps |

**Decode leaf** (lapis 2): 480p ~2 % · 540p ~4 % · 720p ~6 % dari satu inti.

**Bacaan penting dari matriks:**

- Di **480p** (resolusi `auto` pada ≥5 PC tujuan — dan ini yang dipakai di
  skenario 100 PC!), Skenario B dengan fan-out 20 = 162 % dari satu inti →
  **tidak layak tanpa encoder hardware**, dan dengan HW (2 + 20×1 = **22 %**)
  **layak**.
- Di **720p**, Skenario B = 506 % dari satu inti → tidak layak sama sekali,
  bahkan dengan HW (2 + 20×3 = 66 %, sudah di atas 1 inti).
- Skenario A pada fan-out 20 **layak** di semua resolusi (10–31 % dari satu inti).
- Karena itu **Stage 2 wajib mengukur** mana yang terjadi (A atau B), dan
  Stage 3 menentukan fan-out final (16–25) dari hasil itu.
- Bandwidth per link (12–30 Mbps) selalu di bawah 1 Gbps, jadi **link bukan
  bottleneck**; CPU adalah.

Dengan encoder hardware (Skenario B, HW, resolusi 720p):

| Node | F | CPU (HW encode) |
|---|---|---|
| Hub | 5 | 6 % + 5×3 % = **21 %** |
| Sub-relay | 20 | 6 % + 20×3 % = **66 %** |

### 4.4 Latensi per lapis

Definisi: **lapis** = indeks node relay pada tree (0 = hub, 1 = sub-relay
lapis 1, 2 = sub-relay lapis 2). **Hop jaringan** = jumlah tautan media =
`lapis + 1` (HP→lapis0, lapsis0→lapis1, …, lapsisN→leaf).

```
latensi_total = encode_HP + Σ_lapis (decode + encode + jaringan) + decode_leaf
```

| Komponen | Estimasi (LAN kabel gigabit) |
|---|---|
| Encode di HP | 10–30 ms |
| Decode di hub | 3–8 ms |
| Encode di node relay | 10–40 ms (SW), 3–10 ms (HW) |
| Jaringan per hop | 1–5 ms |
| Decode di leaf | 3–8 ms |

| Lapis | Jalur | Hop | Estimasi p50 | Estimasi p95 | Target v3 |
|---|---|---|---|---|---|
| 0 | HP → hub → leaf | 2 | 40–80 ms | 80–140 ms | — |
| 1 | HP → hub → sub-relay → leaf | 3 | 70–130 ms | 140–220 ms | — |
| 2 | HP → hub → sub-relay → sub-relay → leaf | 4 | 100–180 ms | 200–320 ms | **p95 < 500 ms** |

Target p95 < 500 ms tetap tercapai pada lapis 2 menurut estimasi ini —
**dengan margin**. Margin ini hilang kalau ternyata per-child encode (Skenario
B) memaksa fan-out turun dan kedalaman naik (lapis 3–4).

### 4.5 Total bandwidth LAN (100 leaf)

Resolusi `auto` pada 100 PC tujuan = **480p** (`low`, b = 600 kbps) —
lihat §1.1. Jumlah edge media untuk 100 leaf:

```
edge = 1 (HP→hub) + 5 (hub→sub-relay) + 100 (sub-relay→leaf) = 106
BW_total_agregat = 106 × 0,6 Mbps ≈ 64 Mbps
```

Tercatat di banyak link sekaligus (link berbeda), jadi **bukan** 64 Mbps di
satu kabel — tiap node punya uplink ~0,6 Mbps dan downlink ~F×b. Yang perlu
dijaga: link sub-relay → leaf membawa 20 × 0,6 = **12 Mbps** (dalam skenario
720p: 30 Mbps) — masih jauh di bawah 1 Gbps.

Kalau tree diperdalam (fan-out 8, 4 lapis): total edge ≈ 114, BW per link
turun ke 8 × 0,6 = 4,8 Mbps, latensi naik 1 lapis. Trade-off yang harus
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
| `docs/11-roadmap.md` bagian "Roadmap v2" | v2 multi-PC 8+ | Ditambah bagian "Roadmap v3 — Skala 100" di `docs/11-roadmap.md`. |
| `docs/02-architecture.md:23` | `PeerManager[PeerManager deviceId→RTCPeerConnection]` | Ditambah `RelayManager` (Stage 2). |
| `docs/06-streaming-quality.md` | Budget 25 Mbps, `maxStreams` 9 | `maxStreams` tetap = batas **sumber** yang masuk ke satu server. Batas **anak per node** = config `maxRelayLeaves` (default 8 di Stage 2, **20** sejak Stage 3) — bukan resource yang sama. |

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

Diisi di Stage 7 → `docs/14-scale-load-test-results.md`. Semua angka di bawah
diambil dari run yang artefaknya ter-commit di `docs/scale-load-test/`.

| Metrik | Target | Status (lihat `docs/14-scale-load-test-results.md`) |
|---|---|---|
| 100 PC semua tampil | < 10 s | ramp 100 klien **124 ms** — tapi hanya jalur signaling, media tidak diukur (**teruji sebagian**) |
| p95 latensi glass-to-glass | < 500 ms | **belum terukur** — tidak ada jalur media dalam uji beban (p95 signaling 7 ms) |
| CPU HP sustained | < 60 % | **belum terukur** — tidak ada HP Android dalam uji beban |
| CPU hub | laporkan angka nyata (unknown terbesar) | **12,3 %** puncak pada 100 klien (signaling saja; beban encode tidak diukur; rentang antar run 8–16 %) |
| Failover hub | < 3 s | **1 604 ms** (proses lokal kill + promosi backup) — **teruji sebagian** |

Bila ada yang gagal: tulis angka asli + tandai **GAGAL** di tabel, lalu
fix-and-rerun terbatas. **Jangan turunkan target diam-diam.**

---

## 9. Peta stage (ringkas)

| Stage | Isi | Output utama |
|---|---|---|
| 0 | Dokumen desain + perbandingan | dokumen ini |
| 1 | Protokol v2 | `protocolVersion = 2`, `RelayRole`, pesan relay/topology |
| 2 | Hub tunggal, 1 HP → 8 PC | `RelayManager` (server), `hub_selector` (remote) |
| 3 | Tree bertingkat 1 → 100 | `topology_builder` (pure logic) + test; penugasan beralamat lewat HP |
| 4 | Failover hub < 3 s | `hub_election` + `hub_failover` |
| 5 | Upload berantai | checksum + resume + pull berantai |
| 6 | UI 100 PC + rate limit + observability | list builder, batch connect, panel topologi |
| 7 | Load test & chaos test | `docs/14-scale-load-test-results.md` + `media_server/tool/load_test_runner.dart` |

---

## 10. Checklist Stage 0 (pemetaan ke rencana)

| Butir rencana | Terisi di | Status |
|---|---|---|
| 1. Masalah: mesh N-encoder, angka upload, 2 GB × 100 | §1.1, §1.2 | ✅ |
| 2. Keputusan arsitektur (tabel A/B/C) + koreksi "hub tetap re-encode" | §2.1, §2.2 | ✅ |
| 3. Diagram topologi (mermaid), fan-out 20 (16–25), kedalaman ≤ 3 | §3.1, §3.2 | ✅ |
| 4. Tabel estimasi CPU/bandwidth (resolusi × bitrate × fan-out) + latensi per hop | §4.1–§4.5 | ✅ |
| 5. Model peran `none\|hub\|subRelay\|leaf` + siapa pegang signaling | §3.3, §3.4 | ✅ |
| 6. Daftar yang di-supersede + Roadmap v3 | §6, `docs/11-roadmap.md`, `TODO.md` | ✅ |
| 7. Risiko terbuka | §7 | ✅ |
| **Juga:** bagian "NSVC v3" di `TODO.md` | `TODO.md` §"NSVC v3 — Skala 100 PC" | ✅ |
| **Lulus bila:** rumus estimasi jelas, tidak ada kode berubah | §4 (semua rumus ditulis eksplisit); commit `92bc4db` hanya berisi `docs/` + `TODO.md` | ✅ |

---

## 11. Hasil awal Stage 2 (implementasi)

Kode Stage 2 sudah masuk di branch `feat/scale-100-pc`; angka di §4 masih
**estimasi**.

### Yang dibangun

| Sisi | Berkas | Isi |
|---|---|---|
| Server | `features/relay/relay_manager.dart` | Hub: kandidat anak dari HP, batas `maxRelayLeaves`, `addTrack` dari `MediaSource` hasil decode, offer/ICE per anak, tutup pada `failed` |
| Server | `features/relay/relay_leaf.dart` | Leaf: terima `relay_offer`, jawab, daftarkan stream masuk sebagai sumber live + `content_registry` + `stage_sync` |
| Server | `features/relay/relay_identity.dart` | `ip:port` + varian hostname untuk mencocokkan `to` |
| Server | `config/app_config.dart`, `network_settings.dart`, `ui/pages/network_page.dart` | `relayHubEnabled` (default mati), `maxRelayLeaves` (default 8, 1–25), toggle + slider |
| Remote | `features/webrtc/hub_selector.dart` | Deteksi hub dari `topology_update`, target sesi (`sessionTargets`), penerusan sinyal (`relayTarget`), laporan kandidat leaf |
| Remote | `features/webrtc/peer_session_manager.dart` | Satu sesi media ke hub saat relay aktif; rekonsiliasi mesh ⇄ relay |
| Remote | `features/webrtc/capture_sizing.dart` | `effectiveEncodeTargets()` — resolusi adaptif tidak turun karena jumlah PC |

### Penyimpangan dari rencana (disengaja)

1. **HP menjadi relai signaling.** Rencana menggambar `relay_offer` hub → child
   langsung, padahal PC tidak punya kanal ke PC lain. Pesan relay dititipkan
   lewat HP dengan field opsional `from`/`to`; HP menulis ulang keduanya
   memakai `serverId` yang ia kenal. Tidak menaikkan `protocolVersion`.
2. **Daftar anak tidak diisi manual di UI.** HP mengirim
   `topology_update{role: none, childIds: [...]}` berisi PC lain yang ia
   jumpai; hub memakai daftar itu sebagai kandidat, dipotong
   `maxRelayLeaves`. Ini heuristik Stage 2, diganti pertukaran kandidat
   proper di Stage 3/4.
3. **Leaf menerima otomatis** selama bukan hub. Belum ada opt-in per-PC.
4. **Satu sumber per hub.** Bila hub menerima sumber kedua (HP lain), sumber
   itu diabaikan dengan peringatan sampai Stage 3 menambah multi-sumber.

### Yang teruji otomatis

- `RelayManager.normalizeCandidates` / `plannedLinks` (dedupe, buang diri
  sendiri, batas, lewati yang gagal).
- `RelayLeaf.deviceIdFor` / `sourceIdFor` — `sourceId` tetap terpecah benar
  oleh `SourceId`.
- `nodeIdsFor` — pencocokan `to` untuk IP, hostname, dan `hostname.local`.
- Remote: `sessionTargets` (mesh vs hub vs hub putus), `relayTarget`
  (echo/tanpa `to`/tidak terhubung), `effectiveEncodeTargets`.
- Serialisasi protokol `from`/`to`/`kind` + penolakan nilai tidak valid.

### Yang terverifikasi di sesi ini (bukan bukti media)

- `flutter analyze` bersih di `shared`, `media_server`, `media_remote`;
  `flutter test` **242 / 210** lulus.
- Smoke runtime macOS dari build yang memuat kode Stage 2
  (`tool/headless_server.dart`): server hidup di mode mesh
  (`relayHubEnabled=false`) dan mode hub (`true`), field config baru
  terbaca/tertulis, tanpa unhandled exception saat `RelayManager.attach()`
  + `start()`. Ini hanya membuktikan **wiring hidup**, bukan video tampil.

### Yang **TIDAK** teruji (jangan diklaim lulus)

| Butir | Alasan |
|---|---|
| Video tampil di 2–3 PC leaf nyata | butuh ≥ 2 mesin + WebRTC native; `flutter test` tidak menjalankan media |
| CPU hub saat fan-out 8 | belum ada mesin uji kedua / Windows; angka belum diukur |
| `addTrack` track hasil `onTrack` ke PC lain | native libwebrtc. Dart hanya `invokeMethod('addTrack', {trackId, streamIds})` (flutter_webrtc 1.6.3) sehingga tidak ada jaminan remote track diterima. **Risiko utama** — bila ditolak, perlu penerusan frame |
| Jalur signaling relay runtime | **nol** test otomatis untuk `RelayManager._onTopology` / `_createLink`, `RelayLeaf._onOffer`, `HubSelector.forwardRelay` (termasuk tulis ulang `from`/`to`), `PeerSessionManager._reconcileSessions`. Yang diuji hanya keputusan murni + serialisasi |
| Mesh default (relay mati) setelah refactor | `_reconcileSessions` mengubah jalur default; unit test hanya state/stop, media mesh belum dijalankan ulang secara fisik |
| Toggle + slider relay di UI Jaringan | belum ada widget test; hanya validasi angka `NetworkDraft` yang diuji |
| Failover / re-parent | Stage 4 |

Status Stage 2: **implementasi selesai; penerimaan fisik dan media TIDAK
TERUJI.**

---

## 12. Hasil awal Stage 3 (implementasi)

Status: **kode selesai + uji unit hijau; tree fisik 100 PC TIDAK TERUJI**
(satu sesi, tanpa 100 proses headless dan tanpa PC kedua/Windows).

### Yang dibangun

| Sisi | Berkas | Isi |
|---|---|---|
| Protokol | `shared/lib/src/protocol.dart` | `topology_update` mendapat `from`/`to` opsional dan `childOwners` (anak → `deviceId` HP penerus). Validasi menolak map/tipe yang salah. Tidak menaikkan `protocolVersion` (field opsional). |
| Server | `features/relay/topology_builder.dart` | Fungsi murni: laporan tiap HP → adjacency (`hub↔PC`, `PC↔PC` bila satu HP melihat keduanya) → BFS deterministik dengan `fanOutMax`. Output `RelayTopology` berisi `TopologyNode{parentId, childIds, childOwners, tier, role}` + `ownerByNode`. |
| Server | `features/relay/relay_topology.dart` | `RelayTopologyState` (penugasan PC ini) + `RelayTopologyController`; `topologyNodeFromMessage` memvalidasi penugasan beralamat (role, induk, tier, jumlah anak, HP penerus). |
| Server | `features/relay/relay_manager.dart` | Hub: simpan laporan per HP, panggil `buildRelayTopology` saat laporan berubah, kirim `topology_update` **beralamat** per node lewat HP pelapor, fan-out hanya ke `childIds` sendiri. Sub-relay: sumber dari induk → fan-out ke anak. Link ditutup bila anak/HP penerus berubah. |
| Server | `features/relay/relay_leaf.dart` | Validasi `from == parentId` setelah penugasan diterima; link dari induk lama ditutup saat penugasan berubah; stream masuk diserahkan ke `RelayManager.onRelaySourceAvailable` untuk diteruskan. |
| Remote | `features/webrtc/hub_selector.dart` | `topology_update` beralamat diteruskan ke PC tujuan dan **tidak** mengubah hub HP ini; laporan kandidat tanpa peer memakai `fanOutMax: 1` (protokol menolak 0). |
| Config/UI | `app_config.dart`, `network_settings.dart`, `network_page.dart` | `maxRelayLeaves` = **fan-out per node**, default **20** (1–25). UI menampilkan `PC / kedalaman / link` di hub dan `role/tier/induk/anak` di sub-relay. |

### Model sinyal (tetap lewat HP)

1. Tiap HP mengirim `topology_update{role: none, childIds: [PC yang ia lihat]}`
   ke hub. Ini **laporan**, bukan penugasan.
2. Hub menyusun adjacency dari laporan: `hub↔PC` selalu ada (HP terhubung ke
   hub), `PC A↔PC B` hanya bila satu HP melaporkan keduanya. BFS dari hub
   memilih anak sampai `fanOutMax`; kedalaman minimal.
3. Hub mengirim satu `topology_update` beralamat per node:
   `{from: hub, to: node, role, parentId, childIds, childOwners, tier,
   fanOutMax}` lewat HP yang melaporkan node itu. HP menulis ulang
   `from`/`to` lalu meneruskan.
4. Node **tidak** menghitung topologi sendiri. Sub-relay hanya menerima
   stream dari `parentId` yang ditugaskan dan mengirim ke `childIds` dengan
   HP penerus dari `childOwners`.

### Angka / rumus yang berlaku

- Tiap node relay = **1 decode + 1 set encode** per anak (bukan 1 encode per
  anak); biaya CPU per node mengikuti §4.2.
- Latensi bertambah **1 hop per lapis**: HP → hub → sub-relay → leaf = 3 hop.
- 100 PC dengan fan-out 20 cukup **kedalaman 2** (hub 20 anak; tiap anak
  mengambil sisa). Ini diverifikasi unit test untuk fan-out 16/20/25;
  target rencana ≤ 3 lapis terpenuhi dengan margin.
- Fan-out 4 pada 100 PC menghasilkan kedalaman 4 (uji batas), jadi angka
  fan-out tidak boleh diturunkan tanpa menghitung ulang kedalaman.

### Yang teruji otomatis

- `topology_builder_test.dart` (21 test): 1/8/20/21/50/100 PC; fan-out
  16/20/25/4/1; kedalaman; tidak ada node > `fanOutMax`; tiap anak punya
  HP penerus; edge hanya sah bila HP melaporkan kedua ujung; determinisme
  urutan; reflow saat node hilang/muncul; `unassigned` saat kapasitas habis.
- `relay_topology_test.dart` (14 test): parsing penugasan valid/tidak valid,
  konsistensi role ↔ anak, dedupe penugasan, perubahan revision, `clear`.
- Kedua `protocol_test.dart`: round-trip `from`/`to`/`childOwners` dan
  penolakan nilai tidak valid.
- `hub_selector_test.dart`: penugasan beralamat tidak mengubah pilihan hub;
  broadcast `role: hub` tetap menjadi hub.
- Total sesi ini: `media_server` **279 lulus**, `media_remote` **214 lulus**;
  `flutter analyze` bersih di `shared`, `media_server`, `media_remote`.

### Penyimpangan dari rencana (disengaja)

1. **Topologi dibangun dari laporan HP, bukan "daftar PC terhubung".** PC
   tidak punya kanal ke PC lain; edge hanya ada bila satu HP melihat kedua
   ujung. Konsekuensinya PC yang tidak pernah dilihat HP yang sama dengan
   node lain bisa `unassigned`. Ini dicatat eksplisit di `unassigned`, bukan
   disembunyikan.
2. **`childOwners` ditambahkan ke wire.** Tanpa ini sub-relay tidak tahu HP
   mana yang harus dipakai mengirim sinyal ke anaknya. Field opsional.
3. **Penugasan dikirim hub, bukan dihitung desentralisasi.** Sesuai rencana;
   node hanya menyimpan penugasannya.
4. **Satu sumber per node tetap berlaku.** Multi-sumber belum masuk Stage 3.
5. **Dua hub belum diselesaikan.** Bila operator menyalakan toggle hub di
   dua PC, keduanya mengumumkan `role: hub`; PC yang menganggap dirinya hub
   mengabaikan penugasan. Resolusi `TOPOLOGY_CONFLICT` masuk Stage 4.
6. **Identitas `from`/`parentId` bergantung pada HP.** Hub menulis
   `parentId` dari id yang dilaporkan HP; HP menulis ulang `from` dengan id
   yang ia kenal. Selama HP yang sama dipakai untuk melaporkan dan
   meneruskan, nilainya cocok. Alias IP vs hostname mDNS dari HP berbeda
   adalah limitasi yang belum diselesaikan.
7. **Tidak ada revoke.** Node yang hilang dari laporan tidak menerima pesan
   "kamu keluar"; anak-anaknya mendapat induk baru dan menutup link lama,
   tetapi node lama bisa tetap mengirim sampai link-nya gagal. Tidak ada
   loop media karena penerima memvalidasi `from == parentId`.

### Yang **TIDAK** teruji (jangan diklaim lulus)

| Butir | Alasan |
|---|---|
| 100 instance `headless_server` membentuk tree, fan-out terukur ≤ 25 | butuh 100 proses/mesin; angka fan-out baru diuji sebagai fungsi murni |
| p95 latensi HP → leaf terdalam | butuh media WebRTC nyata dan pengukuran end-to-end; belum ada angka |
| Matikan 1 sub-relay → hanya subtree-nya hilang, reflow | butuh tree fisik; reflow baru diuji sebagai fungsi murni |
| Video melewati hub → sub-relay → leaf (2 re-encode) | `addTrack` track hasil `onTrack` tetap risiko native (lihat §11); belum pernah dijalankan |
| Pengiriman penugasan hub → HP → PC | nol test runtime untuk `_sendAssignments`, `HubSelector.forwardRelay` pada `topology_update`, dan `RelayManager._onTopology` beralamat |
| Konflik dua hub | Stage 4 |
| Panel topologi di UI | Stage 6 |

---

## 13. Hasil awal Stage 4 (implementasi)

Status: **kode selesai + uji unit hijau; failover fisik (kill hub saat
streaming) TIDAK TERUJI**. Angka target < 3 s belum pernah diukur di mesin
nyata.

### Yang dibangun

| Sisi | Berkas | Isi |
|---|---|---|
| Shared | `shared/lib/src/hub_failover.dart` (baru) | Sumber tunggal aturan waktu & konflik: `kHubHeartbeatInterval` 500 ms, `kHubHeartbeatTimeout` 1,5 s (`kHubMissedHeartbeats` 3), `kHubWatchdogInterval` 200 ms, `kHubFailoverGraceMs` 0; `HubEndpoint` (`host:port`, parse/normalize tanpa IPv6); `resolveHubConflict`/`hubConflict` (id terkecil menang); `HubHeartbeatMonitor` (waktu diinjeksi, `expired`); `failoverTarget`. |
| Shared | `shared/lib/src/protocol.dart` | `topology_update.backupId` opsional (`host:port`). Tidak menaikkan `protocolVersion`. |
| Server | `features/relay/hub_election.dart` (baru) | Re-export aturan shared + helper server: `isSelfHubId` (alias IP/hostname/`.local`) dan `announcedBackupId` (tolak kosong/tidak valid/PC sendiri). |
| Server | `features/relay/relay_manager.dart` | `isHub = !suppressed && (config \|\| forced)`; timer `hub_heartbeat` 500 ms (`loadPct` 0); handler `hub_failover` → `promoteToHub()`; handler `error{TOPOLOGY_CONFLICT}` → `standDown()`; `backupId` diumumkan di broadcast role hub; flag promosi/penurunan di-reset hanya saat toggle hub berubah atau server berhenti. |
| Server | `features/relay/relay_leaf.dart` | `isLeaf` mengikuti `RelayManager.isHub` (bukan config), jadi promosi/penurunan langsung berlaku; link masuk ditutup saat PC menjadi hub (`onBecameHub`). |
| Server | `core/config/app_config.dart`, `features/network/network_settings.dart`, `ui/pages/network_page.dart` | `relayBackupHubId` (String?, `host:port`) + validasi; field "Backup hub (failover)" muncul saat toggle hub aktif; status hub menampilkan promosi/penurunan konflik + `backupId`; perbandingan toggle memakai `isConfigHub` supaya hub hasil failover tidak dilaporkan "perlu Simpan". |
| Remote | `features/webrtc/hub_selector.dart` | `hub_heartbeat` hanya dicatat dari hub aktif + watchdog 200 ms; `checkHeartbeatTimeout` → `failoverTarget` → kirim `hub_failover` ke backup yang terhubung; tanpa backup / backup tak terhubung → mesh; `backupId` disimpan dari `topology_update`; konflik dua hub → kirim `error{TOPOLOGY_CONFLICT, winnerHubId, loserHubId}` ke yang kalah; alias `backupId` dicocokkan lewat `HubEndpoint.normalize` dan `server_info.serverName`. |

### Alur failover yang diimplementasikan

1. Hub mengirim `hub_heartbeat{hubId, seq, loadPct: 0}` tiap 500 ms ke semua
   HP/node yang terhubung.
2. HP menyimpan waktu heartbeat terakhir untuk hub aktif. Heartbeat dari PC
   lain diabaikan. Tanpa heartbeat sama sekali (hub Stage 3) HP **tidak**
   pernah menganggap hub mati karena diam.
3. Setelah 1,5 s tanpa heartbeat (3 sampel), HP memilih backup dari
   `topology_update.backupId`. Backup harus sedang terhubung ke HP itu.
4. HP mengirim `hub_failover{newHubId, newHubHost, newHubPort,
   graceDeadlineMs: 0}` ke backup.
5. Backup mempromosikan dirinya (`promoteToHub`) tanpa mengubah config,
   menutup link relay lama, membangun tree dari nol, lalu mengumumkan
   `topology_update{role: hub}` + mulai heartbeat.
6. HP mengganti hub pilihan → `PeerSessionManager` membuka sesi media **baru**
   ke hub baru (offer/answer biasa); leaf/sub-relay menerima penugasan baru
   dari hub baru lewat HP.
7. Bila tidak ada backup yang layak: HP kembali ke mesh (semua PC terhubung
   menjadi target) — fallback Stage 2–3 dipertahankan.

Konflik dua hub: bila HP menerima `role: hub` dari PC kedua yang masih
terhubung, id terkecil menang; HP mengirim `error{TOPOLOGY_CONFLICT}` ke yang
kalah, dan PC itu berhenti menjadi hub sampai toggle di config-nya diubah.

### Yang teruji otomatis

- `media_server/test/hub_election_test.dart` (26 test): parse/normalize
  `HubEndpoint` (termasuk penolakan IPv6/skema), determinisme
  `resolveHubConflict`/`hubConflict`, monitor heartbeat (belum ada sampel,
  batas 1,5 s, perpanjangan sampel, `start`/`reset`), konstanta waktu
  konsisten, `failoverTarget` (backup terhubung / tanpa backup / backup =
  hub / backup tak terhubung), `isSelfHubId`, `announcedBackupId`,
  `nodeIdsFor`.
- `media_remote/test/hub_selector_test.dart` (+10 test): heartbeat dari hub
  aktif dicatat, heartbeat dari PC lain diabaikan, hub Stage 3 (tanpa
  heartbeat) tidak di-failover, heartbeat belum kedaluwarsa tetap di hub,
  3 heartbeat hilang tanpa backup → mesh, backup tak terhubung → mesh, hub
  baru menggantikan hub lama yang sudah putus, `backupId` disimpan.
- Kedua `protocol_test.dart` (+3 test masing-masing): round-trip `backupId`,
  field tidak dikirim bila null, tipe salah ditolak.

### Yang terverifikasi di sesi ini (bukan bukti media/failover fisik)

Dijalankan di macOS dengan `tool/headless_server.dart` (build debug) + satu
klien WebSocket sementara, satu proses server, tanpa WebRTC dan tanpa HP/PC
kedua. Port & data dir unik supaya tidak memakai instance lain.

1. **Hub dari config** (`relayHubEnabled: true`, `relayBackupHubId`
   diisi): klien menerima `topology_update{role: "hub", backupId:
   "192.168.1.20:45678"}` dan `hub_heartbeat{hubId: <self>, seq: 10,
   loadPct: 0}`; log mencatat `heartbeat hub aktif tiap 500 ms`.
2. **Konflik** — klien mengirim `error{code: "TOPOLOGY_CONFLICT",
   winnerHubId: "192.168.1.20:45678"}`: log mencatat `konflik topologi
   dilaporkan HP; pemenang …`, `heartbeat hub berhenti`, `berhenti menjadi
   hub — hub lain menang`, dan klien menerima `topology_update{role:
   "none"}`. Jadi `standDown()` terbukti berjalan, bukan hanya di unit test.
3. **Promosi lewat `hub_failover`** (`relayHubEnabled: false` di config):
   klien mengirim `hub_failover{newHubId: <self>}`; log mencatat
   `hub_failover dari HP: diminta menjadi hub` + `PC ini dipromosikan
   menjadi hub`, klien menerima `topology_update{role: "hub"}` lalu
   `hub_heartbeat{seq: 1}`. Config tidak berubah di disk.

Yang **belum** dibuktikan oleh smoke ini: perpindahan media, re-parent node
lain, deteksi heartbeat hilang di HP (klien smoke bukan `HubSelector`), dan
wall-clock < 3 s — semuanya ada di tabel TIDAK TERUJI di bawah.

### Penyimpangan dari rencana (disengaja)

1. **Re-offer memakai sesi media baru, bukan ICE restart.** Sesi ke hub lama
   sudah tidak bisa dipakai setelah hub berganti; ICE restart hanya untuk
   gangguan jaringan pada hub yang sama. Rencana menyebut ICE restart — itu
   tidak berlaku untuk pergantian hub.
2. **Backup dipilih manual** (`relayBackupHubId`), belum election dinamis.
   `hub_elect` tetap direservasi dan `loadPct` selalu 0 karena belum ada
   pengukuran beban; angka palsu lebih berbahaya daripada 0 yang jujur.
3. **`graceDeadlineMs` selalu 0 dan belum dipakai penerima.** Hub lama sudah
   mati saat failover; field dipertahankan untuk kompatibilitas.
4. **Deteksi memakai waktu dinding, bukan `seq`.** `seq` disimpan untuk
   diagnostik; jam yang dipakai hanya selisih waktu lokal HP, bukan jam hub.
5. **Hub lama yang hidup kembali bisa merebut peran.** Aturan id terkecil
   berlaku juga setelah failover: bila PC hub lama menyala lagi dan id-nya
   lebih kecil, HP berpindah kembali dan backup diminta berhenti. Konsisten
   lintas HP, tetapi menambah satu kali pergantian. Operator sebaiknya
   mematikan toggle hub di PC lama.
6. **Alias identitas belum sepenuhnya selesai.** `backupId`/`winnerHubId`
   dicocokkan lewat `HubEndpoint.normalize` dan `serverName`; PC yang hanya
   dikenal lewat IP sementara backup ditulis sebagai hostname mDNS (atau
   sebaliknya) bisa gagal dicocokkan → HP kembali ke mesh.
7. **`TOPOLOGY_CONFLICT` dipercaya dari HP mana pun yang sudah terautentikasi.**
   Tidak ada tanda tangan/konsensus; di LAN tepercaya (PIN + token) ini
   diterima, dan setiap pesan dicatat di Log dengan `deviceId`. Konsekuensinya
   HP yang rusak/berniat jahat bisa memaksa hub berhenti (`standDown`) sampai
   toggle diubah operator.

### Yang **TIDAK** teruji (jangan diklaim lulus)

| Butir | Alasan |
|---|---|
| Kill proses hub saat streaming → semua leaf tampil lagi < 3 s | butuh 2–3 PC nyata + pengukuran wall-clock; belum pernah dijalankan |
| Promosi backup **PC lain** (proses berbeda) | smoke hanya satu proses; yang terbukti: `hub_failover` → `promoteToHub` → broadcast di proses itu sendiri |
| Deteksi heartbeat hilang di HP (`HubSelector`) | hanya unit test dengan waktu diinjeksi; smoke memakai klien WebSocket mentah, bukan `HubSelector` |
| Re-parent leaf/sub-relay ke hub baru setelah failover | butuh tree fisik + media nyata |
| Video tetap mengalir setelah failover (sesi media baru) | `addTrack` track hasil `onTrack` masih risiko native (lihat §11) |
| Dua hub nyata → `TOPOLOGY_CONFLICT` dan `standDown` | butuh 2 PC dengan toggle hub menyala; smoke mengirim `error` dari klien, bukan hub kedua |
| `hub_heartbeat` 500 ms pada 100 PC | belum diukur; interval diuji sebagai konstanta |
| Field "Backup hub" di UI | belum dijalankan di aplikasi; analyze bersih |
| Alias mDNS vs IP untuk `backupId` | butuh dua mesin dengan nama host berbeda |


## 14. Hasil awal Stage 5 (implementasi)

Status: **kode selesai + uji otomatis hijau; DoD fisik (500 MB → 100 PC,
resume saat jaringan putus, wall-clock) TIDAK TERUJI**. Tidak ada angka 500 MB
atau 100 PC yang diukur di sesi ini.

### Yang dibangun

| Sisi | Berkas | Isi |
|---|---|---|
| Shared | `shared/lib/src/sha256_hex.dart` (baru) | `sha256Hex`, `isSha256Hex` (64 hex huruf kecil), `Sha256Accumulator` (streaming, `close` idempoten), `sha256Stream`. Memakai `crypto: ^3.0.8` — bukan implementasi sendiri. |
| Shared | `shared/lib/src/file_checksum.dart` (baru) | `sha256File` (baca bertahap, tidak memuat berkas ke RAM). |
| Shared | `shared/lib/src/protocol.dart` | `file_uploaded` field opsional `checksum` / `sourceHubId` / `from` / `to` / `pullToken`; `server_info.chainUpload`; `topology_update.chainUpload`. Validasi: checksum wajib 64 hex huruf kecil, kedua flag wajib bool. `protocolVersion` **tetap 2** — field opsional, penerima lama mengabaikannya. |
| Server | `features/upload/pull_token_store.dart` (baru) | token acak per `fileId`, TTL 1 jam, `allows(token, fileId)` dengan waktu diinjeksi, `revoke(fileId)`, token kedaluwarsa dipangkas saat operasi berikutnya. |
| Server | `features/upload/upload_service.dart` | Menghitung SHA-256 **saat menulis chunk** (satu lintasan I/O), memverifikasi field `checksum` (beda → 400 `checksum_mismatch` + hapus; bukan hex → 400 `bad_checksum`). `GET /api/files/:id`: `Range` 206 / 416 + `Content-Range` + `Accept-Ranges` + `x-nsvc-checksum`; auth Bearer **atau** `x-nsvc-pull-token`. `DELETE` mencabut token. Broadcast tidak lagi dilakukan di service (dipindah ke `UploadChain`) supaya tidak dobel. `parseRangeHeader` murni + `RangeParse`. |
| Server | `features/upload/upload_chain.dart` (baru) | `ChainDownloader`: tarik `http://<from>/api/files/<id>` dengan `x-nsvc-pull-token`, simpan `<id>.part`, `Range: bytes=<offset>-`, verifikasi header/payload/isi, rename ke final. `UploadChain`: hitung anak dari `RelayManager.childOwners`, terbitkan pull token, kirim `file_uploaded{to}` lewat HP pemilik anak, lalu broadcast pengumuman. `HttpClientChainGet` = transport nyata. |
| Server | `features/relay/relay_manager.dart` | `canChainUpload` = `isHub && _topology != null && pendingCandidates.isEmpty`; dikirim sebagai `topology_update.chainUpload` hanya di broadcast hub. |
| Server | `core/network/signaling_hub.dart` | `server_info.chainUpload: true` untuk build ini. |
| Server | `features/server_runtime.dart` | `UploadChain` di-attach agar upload berantai berjalan pada server yang benar-benar listen. |
| Remote | `features/signaling/server_connection.dart` | `supportsFileChain` dari `server_info.chainUpload` (absen = server lama → false); `file_uploaded` diteruskan ke handler terdaftar selain pemroses daftar berkas. |
| Remote | `features/signaling/connection_manager.dart` | `chainSupportByServer`; `file_uploaded` beralamat (`to` terisi) **tidak** dimasukkan ke daftar berkas HP. |
| Remote | `features/webrtc/hub_selector.dart` | `HubSelection.chainUpload` (dicabut bila hub mengumumkan ulang tanpa field); `forwardFileUpload` meneruskan `file_uploaded{to}` **tanpa menulis ulang `from`**. |
| Remote | `features/upload/upload_service.dart` | `UploadMode{mesh,chain}` + `planUploadTargets` (fungsi murni): chain hanya bila ≥ 2 PC, relay aktif, hub `chainUpload`, hub punya anak, dan **semua** PC mendukung. `UploadTask.checksum/note`, status `UploadStatus.hashing`; fallback mesh bila hub membalas `chain:false` atau upload ke hub gagal. |
| Remote | `features/media/media_sync_service.dart` | Pengelompokan berkas memakai checksum (fallback nama+ukuran+uploader); jumlah PC = `serverId` unik. |
| Remote | `ui/screens/upload_screen.dart` | Status "Checksum" dan catatan cara pengiriman ("Dikirim ke hub — disebar ke N PC" / "langsung ke N PC"). |

### Alur rantai yang diimplementasikan

1. HP membaca berkas sekali untuk SHA-256 (status `hashing` terlihat di UI),
   lalu memutuskan target lewat `planUploadTargets`.
2. Bila chain: satu `POST /api/upload` ke hub dengan `checksum` + `chain=1`.
   Hub menulis chunk sambil menghitung hash; beda → 400 + berkas dihapus.
3. Hub membalas `{chain: true, childCount, checksum}` lalu:
   - broadcast `file_uploaded{checksum, sourceHubId}` (pengumuman), dan
   - untuk tiap anak langsung: `file_uploaded{to, from: hub, pullToken,
     checksum, size, sourceHubId}` **lewat HP** pemilik anak
     (`topology_update.childOwners`).
4. HP meneruskan pesan beralamat apa adanya (`from` tidak diubah; hanya `to`
   yang ditulis ulang ke `serverId` versi HP).
5. Node memvalidasi `to == dirinya`, `from == parentId`
   (`HubEndpoint.normalize`), checksum valid, lalu menarik
   `GET /api/files/<id>` dengan pull token dan `Range` bila `.part` sudah ada.
6. Node memverifikasi checksum (header + payload + isi), rename `.part` →
   final, mendaftarkan berkas, menyiarkan `file_uploaded` biasa, lalu
   meneruskan perintah tarik ke anak-anaknya. Leaf berhenti di sini.
7. Bila hub menolak menyebarkan atau upload ke hub gagal: HP mengirim
   langsung ke PC yang belum menerima (fallback mesh).

### Yang teruji otomatis

- `media_server/test/file_checksum_test.dart` (10 test): vektor NIST,
  `isSha256Hex`, `Sha256Accumulator` (potongan kecil, add setelah close,
  close dua kali), berkas 1 MB bertahap, satu byte berubah → beda.
- `media_server/test/pull_token_store_test.dart` (7 test): per-berkas, token
  kosong/tak dikenal, TTL tepat batas, pemangkasan, revoke, token unik.
- `media_server/test/upload_chain_test.dart` (18 test): tarik penuh, resume
  `Range` 206, server mengabaikan `Range` (tulis ulang, tidak dobel),
  checksum salah, header induk beda, 401, 404, 416, tarikan belum lengkap
  (`.part` dipertahankan), berkas kosong, `.part` kebesaran, IPv6; plus
  `parseRangeHeader` (`N-`, `a-b`, `-N`, 416, bentuk asing).
- `media_server/test/upload_service_test.dart` (+10 test): checksum benar,
  tanpa checksum, mismatch 400 + hapus, format salah 400, `Range` 206/416 +
  `Content-Range`, pull token tanpa bearer, token berkas lain 401, delete
  mencabut token.
- `media_server/test/upload_chain_flow_test.dart` (2 test, **hub asli** +
  WebSocket + HTTP nyata): HP melaporkan 2 kandidat → `chainUpload: true`;
  upload `chain=1` → `chain:true`, `childCount:2`; dua `file_uploaded`
  beralamat dengan `from` = id hub, `sourceHubId`, `pullToken`; token itu
  dipakai `GET Range` → 206 isi benar. Tanpa anak → `chain:false`, tidak ada
  pesan beralamat.
- `media_remote/test/upload_service_test.dart` (16 test): gate chain/mesh
  (semua PC mendukung, satu PC lama, hub belum siap, tanpa anak, hub
  terputus, 1 PC, tanpa koneksi), urutan target deterministik, field
  `RemoteFile`/`UploadTask`.
- `media_remote/test/hub_selector_test.dart` (+5 test): `chainUpload` disimpan
  & dicabut, `server_info.chainUpload` → `supportsFileChain`, server tanpa
  field = tidak mendukung, `file_uploaded{to}` diteruskan **tanpa** menulis
  ulang `from`, broadcast tanpa `to` tidak diteruskan.
- `media_remote/test/media_sync_test.dart` (+3 test): checksum sama digabung
  walau nama/uploader beda; checksum beda tetap terpisah; ber-checksum tidak
  digabung dengan yang tanpa checksum.
- Kedua `protocol_test.dart` (+7 test masing-masing, total **59**): field
  Stage 5 round-trip, field tidak dikirim bila null, checksum bukan hex /
  huruf besar ditolak, flag non-bool ditolak.
- Hasil penuh sesi ini: `media_server` **362 test lulus**, `media_remote`
  **258 test lulus**, `flutter analyze` bersih di `shared`, `media_server`,
  dan `media_remote`.

### Yang terverifikasi di sesi ini (bukan bukti 100 PC)

`upload_chain_flow_test` menjalankan `ServerService` + `RelayManager`
sungguhan di port acak, satu klien WebSocket, dan HTTP multipart nyata. Yang
terbukti: hub menghitung & mencocokkan checksum, membalas `chain:true` dengan
`childCount` benar, mengirim perintah tarik beralamat dengan `from` = id hub
dan `sourceHubId`, serta pull token yang benar-benar bisa dipakai
`GET` dengan `Range` → 206. Yang **tidak** dibuktikan: PC kedua yang
menjalankan `ChainDownloader` (penarikan oleh node), transfer 500 MB, dan
resume setelah jaringan putus.

### Uji beban lokal (`tool/scale_probe.dart`)

Uji ini **bukan** pengganti DoD 100 PC: semua server berjalan sebagai proses
di satu Mac (loopback lewat IP LAN `192.168.2.1`), tanpa Wi-Fi/LAN nyata dan
tanpa HP fisik. Tujuannya mencari titik jenuh jalur upload/rantai dan
mengukur biaya CPU per node. Skrip menyalakan 1 hub + N node headless
sungguhan, satu "HP" palsu (satu `deviceId` untuk semua server, membalas
`ping`, melaporkan topologi, meneruskan pesan beralamat), meng-upload satu
berkas, lalu memverifikasi checksum di setiap node. Skrip memakai satu
`deviceId` karena `topology_update.childOwners` berisi `deviceId` HP yang
dilaporkan ke hub; kalau tiap koneksi memakai id berbeda, sub-relay gagal
mengirim perintah tarik ke anaknya.

Lingkungan: MacBook Air (Apple Silicon), macOS, Flutter **release**
(`flutter build macos --release -t tool/headless_server.dart`), berkas uji
64 MB isi acak (`.mp4`), checksum semua salinan cocok. CPU diambil dari
selisih waktu CPU `ps` tiap 250 ms (persen dari satu core; >100% berarti
beberapa thread proses). Build **debug** juga diukur hanya sebagai pembanding
— JIT membuat CPU/RSS jauh lebih tinggi.

| Uji (64 MB kecuali dicatat) | Upload ke hub | Sebar ke node | Total | CPU hub puncak | CPU node puncak | RSS hub |
|---|---|---|---|---|---|---|
| Chain 5 PC (4 anak), tree rata | 1,10 s (58 MB/s) | 1,08 s | **2,18 s** | 116% | 113% | 157→185 MB |
| Mesh berurutan 5 PC | — | — | **5,92 s** (1,08–1,29 s/PC) | 105% | 106% | 187 MB |
| Chain 9 PC (8 anak), tree rata | ±1,25 s (±51 MB/s) | 2,09 s | **3,34 s** | 133% | 84% | 140→181 MB |
| Chain 9 PC, tree fan-out 2 | ±1,08 s (±59 MB/s) | 2,38 s | **3,46 s** | 105% | 111% | 174→177 MB |
| Chain 5 PC, berkas **128 MB** | 2,21 s (60,9 MB/s) | 2,14 s | **4,34 s** | 112% | 108% | 222→307 MB |
| 100 klien WS idle di hub | hello 100 klien 65 ms | — | — | 28% (idle 5 s) | — | 83–104 MB |

Bandingkan build debug (64 MB): chain 5 PC 3,39 s (hub 109%), rata 9 PC
4,87 s (hub 167%), tree fan-out 2 9 PC 6,12 s (hub 161%), RSS 147–332 MB per
proses. Angka debug 1,3–1,8× lebih lambat dan RSS 2–4× lebih besar — jangan
dipakai sebagai kapasitas.

**Temuan**

1. **CPU SHA-256 + tulis disk adalah biaya dominan, bukan jaringan.** Satu
   node memakai ±1 core untuk menerima/menulis 64 MB (58–61 MB/s). Pada
   128 MB biayanya tepat 2× (upload 2,21 s, sebar 2,14 s) → linear, tidak ada
   lonjakan kuadratik atau buffering per berkas.
2. **Tree rata membebani hub dengan N salinan keluar.** 8 anak: hub membaca
   dan mengirim 8×64 MB (CPU 133%, 2,09 s). Fan-out 2 memotong beban hub
   menjadi 2 anak (CPU 105%) dengan tambahan wall-clock hanya 0,12 s pada 8
   node; setiap lapis tambahan menambah ±1 s untuk 64 MB. Untuk 100 PC,
   fan-out adalah tombol utama antara waktu sebar dan beban hub/uplink.
3. **Mesh berurutan 2,7× lebih lambat dari chain pada 5 PC** (5,92 s vs
   2,18 s) karena HP meng-upload dan server menghitung hash N kali. Ini belum
   menghitung uplink HP yang biasanya jauh lebih lambat dari loopback.
4. **Signaling 100 klien WS bukan bottleneck.** 100 `hello` selesai 65 ms;
   `hub_heartbeat` tetap 2 pesan/detik (broadcast, bukan 100×2); CPU hub 28%
   saat idle. Angka debug (78%) adalah biaya JIT.
5. **Tidak ada kebocoran memori.** RSS release 70–186 MB/proses untuk 64 MB;
   berkas 128 MB menaikkan hub ke 307 MB karena beberapa stream HTTP dibaca
   bersamaan, lalu turun. Tidak ada pertumbuhan yang terus naik.

**Bottleneck yang tersisa (di luar cakupan uji ini)**

- **Uplink hub saat tree rata**: 100 PC × 500 MB = 50 GB keluar dari satu
  NIC. Di 1 GbE itu ±400 s; tree fan-out wajib, bukan opsional. Belum diukur
  di LAN nyata.
- **Hash di HP** tidak diukur: skrip tidak mengirim field `checksum` (server
  tetap menghitungnya). Biaya baca+hash 500 MB di HP Android belum diketahui.
- **Berkas 500 MB tidak dijalankan**: ruang disk mesin uji hanya 2,4 GB,
  sedangkan 5 salinan 500 MB + berkas sumber butuh >3 GB.
- Angka ini dari proses di satu mesin; latensi penerusan pesan oleh HP nyata
  dan bandwidth Wi-Fi/LAN tidak terwakili.

### Penyimpangan dari rencana (disengaja)

1. **Checksum dihitung dalam lintasan baca terpisah, bukan "sekali baca".**
   Field multipart `checksum` harus diketahui sebelum body dikirim, jadi HP
   membaca berkas sekali untuk hash lalu sekali lagi saat upload. Untuk
   berkas 500 MB itu dua kali baca disk. Alternatif (hash sambil mengirim)
   tidak bisa memverifikasi di sisi server karena checksum baru diketahui
   setelah body selesai. Status `UploadStatus.hashing` dibuat supaya jeda ini
   terlihat di UI, bukan seperti hang.
2. **`from` tidak ditulis ulang saat HP meneruskan `file_uploaded`.** Sinyal
   relay menulis ulang `from`/`to` ke `serverId` versi HP, tetapi untuk
   perintah tarik `from` harus tetap identitas yang dihitung hub: PC tujuan
   mencocokkannya dengan `parentId`. Menulis ulang bisa gagal saat hub
   memakai IP sedangkan HP mengenalnya lewat hostname mDNS.
3. **Auth tarik memakai token per-berkas 1 jam, bukan `sessionToken`.**
   PC tidak punya sesi WebSocket, jadi `sessionToken` tidak tersedia. Token
   dicabut saat berkas dihapus; token berkas lain ditolak 401.
4. **`chainUpload` di `topology_update` tetap `true` walau tree hanya hub.**
   Syarat "punya anak" ditegakkan di HP (`planUploadTargets`), bukan di hub,
   karena hub tidak tahu apakah HP ingin mengirim. Bila `childIds` kosong,
   HP memilih mesh.
5. **`server_info.chainUpload` ditambahkan sebagai gerbang versi.** Tanpa
   field ini, HP tidak bisa membedakan server Stage 4 (tidak mengerti
   `Range`/pull token) dari Stage 5. Field absen = tidak mendukung, sehingga
   campuran versi otomatis jatuh ke mesh.
6. **`UploadService` tidak lagi membroadcast sendiri.** Broadcast + perintah
   tarik dipusatkan di `UploadChain.afterLocalUpload` supaya tidak ada dua
   `file_uploaded` untuk satu upload.
7. **Ukuran berkas di `file_uploaded` tetap `size` dari pengirim.** Node
   memakai `size` itu untuk memutuskan tarikan sudah lengkap; checksum tetap
   jadi verifikasi akhir. Bila `size` salah, tarikan gagal dan `.part`
   dipertahankan — tidak ada berkas rusak yang didaftarkan.

### Yang **TIDAK** teruji (jangan diklaim lulus)

| Butir | Alasan |
|---|---|
| Upload 500 MB dari HP ke hub | uji lokal hanya sampai 128 MB; disk mesin uji 2,4 GB tidak cukup untuk 5 salinan 500 MB |
| Penyebaran ke 100 PC | uji lokal hanya 8 node (proses) di satu Mac; 100 PC fisik belum dijalankan |
| Resume saat jaringan putus (bukan simulasi) | `ChainDownloader` diuji dengan transport palsu; `upload_chain_flow_test` hanya memakai satu GET utuh |
| Node di **PC fisik** menarik dari induk | uji lokal memakai 4–8 proses headless di satu Mac (bukan dua mesin/Wi-Fi) |
| Wall-clock & trafik di LAN/Wi-Fi nyata | wall-clock diukur di loopback; trafik LAN nyata tidak diukur |
| Checksum mismatch antara dua PC nyata | diuji dengan transport palsu dan HTTP satu server |
| Campuran versi nyata (APK Stage 5 + server Stage 4) | hanya unit test `supportsFileChain`/`planUploadTargets` |
| Dua upload bersamaan dari dua HP | belum diuji; `UploadChain` belum punya antrean global |
| Ruang disk & pembersihan `.part` yatim | belum ada kebijakan; `.part` yang gagal menetap sampai tarikan berikutnya |
| UI upload di HP (status hashing/note) | analyze bersih; belum dijalankan di perangkat |
| Pull token kedaluwarsa di tengah tarikan besar | TTL 1 jam diuji sebagai konstanta, bukan dengan tarikan berjam-jam |

---

## 15. Hasil awal Stage 6 (implementasi)

Status: **kode selesai + uji unit hijau**. Beban nyata 100 PC pada perangkat
fisik **TIDAK TERUJI** (lihat tabel "TIDAK TERUJI" di bawah).

### Yang dibangun

| Sisi | Berkas | Isi |
|---|---|---|
| Shared | `shared/lib/src/broadcast_limiter.dart` (baru) | `BroadcastLimiter` (*token bucket*, murni tanpa I/O) + `BroadcastReport` (hasil agregat satu broadcast: `targets/sent/failed/skipped/elapsedMs`, `allOk`, `summary`). Dipindah ke `shared/` supaya server dan HP memakai **satu** aturan laju. |
| Server | `core/network/broadcast_dispatcher.dart` (baru) | Antrean FIFO broadcast: kumpulkan target → kirim per batch (≤ `batchSize`) sesuai token bucket → hitung berhasil/gagal/lewat. Tanpa I/O (target & fungsi kirim disuntikkan) supaya bisa diuji tanpa jaringan. Timeout → target yang belum terkirim dihitung `skipped`. |
| Server | `core/network/signaling_hub.dart` | `deviceIds({onlyRole})`, `broadcastLimited()` (antrean), `lastBroadcastReport`, `pendingBroadcasts`. `broadcast()` lama tetap ada untuk pesan kontrol yang harus segera sampai. |
| Server | `features/network/network_settings.dart` | `applyToDevices()` memakai `broadcastLimited` — `config_update` ke 100 PC tidak lagi 100 frame dalam satu tick. |
| Server | `features/upload/upload_chain.dart` | Pengumuman `file_uploaded` (umum ke semua HP + ke anak) lewat antrean ber-rate-limit. |
| Server | `features/devices/device_registry.dart` | Ping **bergilir**: tick 500 ms × 4 slot = setiap PC tetap diping tiap 2 s, tapi tidak serempak. `pingSlot()`/`isPingTurn()` murni (hash deviceId) supaya sebarannya bisa diuji. |
| Server | `features/relay/relay_link_stats.dart` (baru) | `RelayLinkStat` (bitrate kbps, loss %, RTT ms, fps per edge) + `relayLinkStatsProvider`. |
| Server | `features/relay/relay_manager.dart` | Pengumpulan statistik tiap link keluar tiap 2 s (`parseStats(inbound: false)` + `deltaBetween`), mulai saat `start`/`promoteToHub`, berhenti saat `standDown`/`closeAll`. |
| Server | `ui/pages/topology_page.dart` (baru) | Halaman **Topologi**: ringkasan peran/tree (jumlah PC, kedalaman, fan-out, link aktif), daftar node berindentasi + statistik per edge, ringkasan antrean broadcast, tabel perangkat. |
| Server | `ui/shell/app_shell.dart` | Menu sidebar **Topologi** (`AppPage.topology`) + routing halaman. |
| Remote | `features/signaling/remote_broadcast.dart` (baru) | Antrean broadcast di HP: kirim `stage_command`/`window_command` ke semua PC secara bertahap, laporkan hasil per server (`BroadcastReport`). |
| Remote | `features/signaling/connection_manager.dart` | `ServerTarget` (host/port/pin → `serverId`), `BatchConnectResult`, `connectMany()` (batch connect + emit state gabungan), `broadcast()`/`broadcastAndReport()`, `lastBroadcast` di state. |
| Remote | `features/signaling/server_connection.dart` | `backoffWithJitter()` — backoff reconnect 1/2/5/10 s **+ jitter ±20 %** supaya 100 HP tidak reconnect serempak setelah router restart. |
| Remote | `ui/screens/discovery_screen.dart` | `CustomScrollView` + `SliverList.builder` (list 100 PC dibangun **lazy**), kolom pencarian (nama/IP), mode multi-pilih (tekan-tahan) + tombol **Hubungkan semua** → `connectMany`. |
| Remote | `ui/screens/link_screen.dart` | Menampilkan ringkasan broadcast terakhir ("8/10 terkirim · 1 gagal · 250 ms"). |

### Aturan rate limit yang berlaku

| Parameter | Nilai | Alasan |
|---|---|---|
| `BroadcastLimiter.maxPerSecond` | 50/detik | 100 PC ≠ 100 frame sekaligus; 50/detik ≈ 2 detik untuk 100 PC |
| `BroadcastLimiter.burst` | = `maxPerSecond` |Izinkan (maks) 50 frame back-to-back saat idle, lalu kembali bertahap |
| `BroadcastDispatcher.batchSize` | 25 | beri giliran event loop antar batch |
| `DeviceRegistry.pingTick` × `pingSlots` | 500 ms × 4 = 2 s | tiap PC tetap diping tiap 2 s (interval tidak berubah) |
| `RelayManager.linkStatsInterval` | 2 s | cukup untuk grafik, tidak membebani `getStats()` |
| `backoffWithJitter` | ±20 % | 100 HP tidak reconnect dalam tick yang sama |

### Yang teruji otomatis

| Test | Berkas | Yang dijamin |
|---|---|---|
| Token bucket | `media_server/test/broadcast_limiter_test.dart` | burst awal, refill sesuai waktu, batas atas burst, `take` tidak melebihi yang diminta, `waitFor`, `reset` |
| Antrean broadcast | `media_server/test/broadcast_dispatcher_test.dart` | target kosong, semua terkirim, yang gagal dihitung `failed`, filter role, FIFO antar pesan, laju dibatasi (200 target @100/detik ≥ 0,7 s), timeout → `skipped`, `lastReport` |
| Sebaran ping | `media_server/test/ping_stagger_test.dart` | slot deterministik, 100 device tersebar ke 4 slot tanpa slot kosong, tiap device diping tepat 1× per putaran, `pingSlots × pingTick = pingInterval` |
| Batch connect | `media_remote/test/connect_many_test.dart` | `ServerTarget.serverId`, `BatchConnectResult.allConnected`, `connectMany` meneruskan target apa adanya, server yang menolak dilaporkan gagal, `lastBroadcast` di state |
| Backoff + jitter | `media_remote/test/backoff_jitter_test.dart` | jitter selalu ±20 %, nilai berbeda tiap percobaan, batas 100 ms–60 s, jitter 0 = backoff persis, jitter 100 % bisa lebih cepat maupun lebih lambat |
| Broadcast HP | `media_remote/test/remote_broadcast_test.dart` | tanpa koneksi → laporan kosong, laju tersimpan di dispatcher, laporan masuk ke state manager |
| UI 100 PC | `media_remote/test/discovery_100_test.dart` | 100 server → hanya <40 widget yang dibangun (lazy), scroll membangun item yang belum ada, pencarian menyaring, tekan-tahan → multi-pilih → "Hubungkan semua" mengirim **satu** batch berisi 2 target |

Total: `media_server` **385 lulus**, `media_remote` **278 lulus** (semua hijau,
`flutter analyze` bersih di ketiga package).

### Penyimpangan dari rencana (disengaja)

1. **Rate limiter hanya dipakai untuk pesan yang benar-benar menyebar ke semua
   PC** (`config_update`, pengumuman `file_uploaded`, perintah stage dari HP).
   `stage_snapshot` ke operator tetap `broadcast()` langsung — operator
   menunggu snapshot dan latensi 20 ms lebih cepat terasa, sedangkan
   `config_update`/unduhan berkas tidak.
2. **Ping tidak dihapus, hanya disebar.** Interval per PC tetap 2 s; yang
   berubah adalah *fase*-nya. Menurunkan interval akan mempercepat deteksi
   device hilang, tapi menambah beban persis saat sistem sedang padat.
3. **Statistik edge diambil dari `getStats()` tiap 2 s per link.** Ini menambah
   overhead pada link yang aktif. Untuk 100 PC dengan fan-out 20, hub melakukan
   20 panggilan `getStats()` tiap 2 s — masih ringan, **tetapi belum diukur
   pada 100 node**.
4. **`BroadcastLimiter` dipindah ke `shared/`.** Semula awalnya dirancang untuk
   diletakkan di `media_server/lib/core/network/`; karena HP juga butuh
   limiter yang sama, dipindah agar tidak ada dua implementasi.
5. **Halaman Topologi baru, bukan tab di halaman Stage.** Stage sudah padat;
   observability topologi/tree punya lifecycle sendiri (diperbarui tiap
   2 s) sehingga dipisah.
6. **Multi-pilih di Discovery memakai tekan-tahan**, bukan centang di depan
   nama. 100 baris dengan 100 checkbox boros ruang; tekan-tahan + chip
   jumlah terpilih lebih ringkas.

### Yang **TIDAK** teruji (jangan diklaim lulus)

| Butir | Alasan |
|---|---|
| 100 PC nyata di UI Discovery | diuji dengan 100 `DiscoveredServer` palsu di widget test, bukan 100 server mDNS sungguhan |
| mDNS menemukan 100 PC | pemindaian mDNS tidak dijalankan pada skala 100 |
| Batch connect ke 100 PC nyata | `connectMany` diuji dengan manager palsu; belum ada 100 koneksi WebSocket bersamaan ke server sungguhan |
| Rate limit pada 100 socket nyata | `BroadcastDispatcher` diuji tanpa jaringan; beban socket sebenarnya belum diukur |
| Reconnect 100 HP setelah router restart | jitter diuji secara deterministik (RNG di-inject), belum dilihat pada 100 HP nyata |
| Halaman Topologi di UI desktop | widget + analyze bersih; belum dijalankan/dipihat di aplikasi desktop |
| Statistik edge pada link WebRTC nyata | `parseStats`/`deltaBetween` sudah ada diuji terpisah, tetapi `getStats()` pada link relay sungguhan belum dijalankan |
| CPU server dengan 100 PC + ping bergilir + topologi 2 s | belum ada profil pada 100 node |


---

## 16. Hasil awal Stage 7 (implementasi)

Status: **syarat signalling & chaos dijalankan; syarat media TIDAK TERUJI**.
Rincian lengkap (termasuk semua batasan) ada di
`docs/14-scale-load-test-results.md`. Ringkasan:

| Yang diukur | Angka |
|---|---|
| Ramp 100 klien WS ke 1 hub | 124 ms |
| Latensi signaling p50/p95/p99 | 2 ms / 7 ms / 8 ms |
| CPU & RSS hub pada 100 klien | 12,3 % / 96,7 MB |
| Fan-out `file_uploaded` ke 100 klien (rate limit 50/detik) | 1 523 ms, 100/100 diterima |
| Pembentukan tree (1 hub + 4 / 8 node) | 2 ms / 3 ms |
| Tree diperbarui setelah 2–3 node dibunuh | 321 ms / 322 ms |
| Failover: kill hub → backup dipromosikan | 1 604 ms (target < 3 s) |
| Reconnect setelah "Wi-Fi" putus 10 s (10 % klien) | 6–40 ms (20 / 50 / 100 klien) |

Angka ini **varian antar run** (ramp 106–124 ms, p95 3–9 ms, CPU hub 8–16 %)
karena beban mesin; yang dipublikasikan di atas adalah run yang artefaknya
ter-commit di `docs/scale-load-test/`.

Perkakas (semua lewat skrip, tanpa menjalankan aplikasi):

- `media_server/tool/load_test_runner.dart` (fase `signaling`, `tree`,
  `failover`; preflight port + pembersihan proses otomatis; keluaran
  JSON + CSV) dan `media_server/tool/load_test_config.dart` (logika murni
  yang bisa diuji tanpa I/O).
- `tools/load_test.sh` — build headless, jalankan fase, salin artefak, cetak
  ringkasan.
- `tools/verify.sh` — analyze + test (3 paket) + uji beban, satu perintah.

Artefak run mentah: `docs/scale-load-test/`.

---

## 17. Hasil tahap fan-out chunked + audio HP (implementasi)

Status: **logika terimplementasi + unit test hijau; performa & media nyata
TIDAK TERUJI**.

Tahap ini menjawab permintaan: "cara kerja zoom yang pakai chunking agar tidak
ada bottleneck" dan "suara dari source HP masuk ke server".

### 17.1 Batasan yang tidak bisa dihilangkan

Opsi B (§2.1) — SFU native / zero-copy — **tetap ditunda**: `flutter_webrtc
^1.6.3` tidak punya primitive forwarding RTP, jadi `addTrack` ke PC kedua
selalu lewat encoder lagi. Yang bisa dilakukan di level aplikasi adalah:

1. **Chunking fan-out** — anak dilayani per batch, bukan semuanya sekaligus.
2. **Batas encoder per link** — `maxBitrate` + `scaleResolutionDownBy` lewat
   `RTCRtpSender.setParameters`, supaya biaya encode tiap anak terkendali.

Keduanya mengurangi beban *sesaat* (ramp) dan biaya *per anak*, bukan
menghilangkan re-encode.

### 17.2 Fan-out chunked

Modul baru (murni, tanpa WebRTC native, jadi unit-testable):
`media_server/lib/features/relay/relay_fanout.dart`.

| Konsep | Isi |
|---|---|
| `RelayFanoutPolicy` | `chunkSize` (default 4), `chunkInterval` (default 500 ms), `childMaxBitrateKbps` (default 2000), `childScaleDown` (default 1.0) |
| `planRelayChunks(ids, chunkSize)` | membagi daftar anak menjadi chunk berukuran tetap, urutan dipertahankan |
| `RelayFanout` | antrean: `setDesired` → `takeNextChunk` → `markAdmitted` / `markFailed` / `release`; status *in-flight* mencegah anak diambil dua kali |
| `RelayFanoutState` | snapshot observability: desired / admitted / failed / pending / chunks |
| `RelayChunkPump` | **pemompa chunk yang dipakai produksi** (`RelayManager`): ambil satu chunk, jalankan handler, jeda `chunkInterval`, lalu chunk berikutnya. Daftar anak di-refresh **sebelum tiap chunk** (topologi berubah langsung tercermin) |

Integrasi di `relay_manager.dart`:

- `_syncLinksNow()` dirombak: menutup link usang, lalu menyerahkan antrean ke
  `RelayChunkPump` — anak dilayani **maks `chunkSize` per chunk**.
- `RelayChunkPump` menjadwalkan chunk berikutnya via `Timer(chunkInterval)`;
  timer dibatalkan kalau antrean habis. Daftar anak di-refresh sebelum tiap
  chunk, jadi topologi yang berubah (anak keluar/masuk, link putus)
  langsung tercermin.
- `_dropLink` → `markFailed` (gagal = tidak dicoba lagi) atau `release`
  (ditutup normal = boleh dicoba lagi), lalu sinkronisasi ulang.
- `_rebuildLinks` / `_closeAllLinks` → `reset()` fan-out.
- `_applyChildEncodingLimits(pc)` memasang `maxBitrate` + `scaleResolutionDownBy`
  + `degradationPreference = MAINTAIN_RESOLUTION` di tiap sender video link
  anak (via `RTCRtpSender.setParameters`).
- Config baru di `app_config.dart`: `relayChunkSize`, `relayChunkIntervalMs`,
  `relayChildBitrateKbps`, `relayChildScaleDown`.

**Verifikasi pacing (deterministik, tanpa menjalankan aplikasi).**
Karena `RelayChunkPump` yang dipakai server **juga** yang diuji unit,
pacing-nya bisa dibuktikan tanpa WebRTC native:

- `media_server/test/relay_fanout_pacing_test.dart` — 8 test dengan
  `fakeAsync`: ukuran chunk, jeda tepat `chunkInterval` (499 ms belum cukup),
  urutan terjaga, anak gagal tidak diantrekan ulang, daftar anak di-refresh
  tiap chunk, `stop()`/`reset()`.
- `media_server/tool/fanout_sim.dart` — simulasi timeline (Dart murni):
  20 anak → 5 chunk @ 500 ms → ramp ≈ 2,0 s, maksimum 4 encoder aktif
  bersamaan (dibanding 20 link sekaligus tanpa chunking). Sudah menjadi
  langkah di `tools/verify.sh`.

Efek yang diharapkan (belum diukur):

- CPU/uplink hub naik **bertahap**, bukan melompat saat 20 anak aktif
  bersamaan.
- Beban SDP/ICE ke HP tidak menumpuk dalam satu hembusan — offer/ICE anak
  relay dialihkan ke **satu** HP lewat jalur sinyal tunggal.

Yang **belum** terbukti: apakah `addTrack` per child di libwebrtc memang
menjalankan satu encoder per child (§4.3b Skenario B). Chunking +
batas bitrate membuat lonjakanCPU lebih landai, tapi **tidak** menghapus
biaya per anak kalau Skenario B ternyata benar.

### 17.3 Audio dari HP masuk ke server

Dua sebab audio tidak pernah sampai ke server:

1. **Android `getDisplayMedia` tidak pernah mengembalikan track audio.**
   `flutter_webrtc` → `GetUserMediaImpl.getDisplayMedia` selalu mengisi array
   `audioTracks` **kosong**, jadi flag `'audio': true` diabaikan.
2. **Snapshot stream di server dibuat per event `onTrack`.** Track audio
   tiba setelah video, jadi snapshot pertama hanya berisi video.

Perbaikan:

| Sisi | Perubahan |
|---|---|
| Remote (`peer_session_manager.dart`) | `_ensureMicTrack(stream, wantMic)` — mikrofon dicapture terpisah lewat `getUserMedia({'audio': true, 'video': false})`, lalu track-nya digabung ke stream yang sama (`stream.addTrack`). `micEnabled` memakai hasil nyata (bukan asumsi). |
| Server (`peer_manager.dart`) | `onTrack` memanggil `rendererPool.rebindSource(sourceId, stream)` supaya renderer diarahkan ke snapshot terbaru (bisa jadi tambahan track audio). |
| Server (`relay_leaf.dart`) | `_addSource` tidak lagi berhenti di track pertama — snapshot di-update tiap track baru datang, dan diteruskan ke sub-relay. |
| Server (`renderer_pool.dart`) | `rebindSource(sourceId, stream)` — ganti `srcObject` renderer milik sumber itu. Tanpa ini, `setVolume`/`muted` (`RTCVideoRenderer.setVolume` → `getAudioTracks()`) tidak pernah menyentuh track audio. |
| Server (`relay_manager.dart`) | `sourceSettleDelay` 400 ms — jeda pemantapan sumber sebelum link relay dibangun, supaya link dibuat **sekali** dengan track lengkap (video + audio), bukan dua kali. |
| Server (`media_source.dart`) | `MediaSource.hasAudio` dihitung dari track yang benar-benar ada (sebelumnya hardcode `true` — berbohong ke UI). |

`docs/06-streaming-quality.md` §Audio HP ditulis ulang sesuai temuan ini.

#### Verifikasi jalur audio lewat skrip (tanpa perangkat)

| Yang diuji | Cara | Status |
|---|---|---|
| Mic harus dicapture terpisah lalu digabung ke stream layar | `media_remote/lib/features/webrtc/mic_capture.dart` — keputusan capture dipisah dari eksekusi `getUserMedia` (`planMicCapture`); diuji di `media_remote/test/mic_capture_test.dart` | **LULUS** (7 test) |
| Pengumuman `stream_started.hasAudio` diterima server | Klien WS sungguhan ke server uji → `media_server/test/audio_pipeline_test.dart` | **LULUS** |
| Track audio yang tiba menandai stream punya audio (bukti, bukan klaim) | `onTrack` → `DeviceRegistry.setStreamHasAudio` | **LULUS** |
| `MediaSource.hasAudio` jujur dari track nyata | `FakeMediaStream` + `FakeMediaStreamTrack` | **LULUS** |
| Audio **benar-benar terdengar** di output server | — | **TIDAK TERUJI** — butuh HP + server sungguhan |
| Latensi audio (glass-to-glass) & mutu encoding | — | **TIDAK TERUJI** |
| Perilaku saat izin mic dicabut di tengah share | — | **TIDAK TERUJI** |

Skrip: `tools/audio_check.sh` (masih jadi bagian dari `tools/verify.sh`).

Catatan: `stream_started.hasAudio` **sebelumnya** diabaikan server —
payloadnya ada di protokol tapi tidak pernah disimpan, sehingga UI
perangkat tidak bisa menampilkan status audio. Sekarang dicatat di
`DeviceRegistry` (`ActiveStream.hasAudio`).

### 17.4 Status verifikasi

| Butir | Status |
|---|---|
| Logika chunking + antrean fan-out | **LULUS** — `media_server/test/relay_fanout_test.dart` (21 test) |
| Pacing chunk (ukuran, jeda 500 ms, urutan, gagal tidak diulang) | **LULUS** — `media_server/test/relay_fanout_pacing_test.dart` (8 test, `fakeAsync`, deterministik) |
| Simulasi timeline 20 anak → 5 chunk, ramp ≈ 2,0 s | **LULUS** — `dart run tool/fanout_sim.dart` |
| `MediaSource.hasAudio` jujur | **LULUS** — test yang sama |
| `flutter analyze` (server + remote) | **LULUS** — bersih |
| `flutter test` server / remote | **LULUS** — 435 / 278 test |
| Audio HP benar-benar terdengar di server | **TIDAK TERUJI** — butuh 2 perangkat nyata |
| Penurunan CPU hub saat fan-out besar | **TIDAK TERUJI** — butuh ≥2 PC + encode nyata |
| Ramp chunking pada encode/link nyata | **TIDAK TERUJI** — simulasi hanya membuktikan urutan & jeda, bukan beban CPU |
| Biaya 1 encoder per anak di libwebrtc (§4.3b Skenario B) | **TIDAK TERUJI** |

Catatan: `test/server_port_test.dart` pernah flaky — asumsi "port berikutnya
= `taken + 1`" tidak berlaku karena port ephemeral bisa sedang dipakai proses
lain. Assertion sudah dibuat robust (port ≠ `taken`, tetap searching ke depan,
dalam rentang `kPortProbeLimit`).

### 17.5 CI multi-runner

`.github/workflows/ci.yml` (baru) menjalankan `flutter analyze` + `flutter test`
untuk `shared`, `media_server`, dan `media_remote` di tiga runner GitHub
(`ubuntu-latest`, `macos-26-arm64`, `windows-latest`), plus uji beban & chaos
di runner **macOS Apple Silicon** (karena `tools/load_test.sh` membangun
`headless_server` untuk macOS). `.github/workflows/build.yml` membangun
Android, Windows, dan macOS sebelum membuat release.

Job build **iOS** sengaja tidak ada: `media_remote` tidak punya folder
platform `ios/`, dan menambahkannya berarti membuat platform baru +
mengimplementasikan screen capture & foreground service untuk iOS — di luar
rencana v3 dan dilarang oleh `AGENTS.md` (jangan re-create scaffold dengan
`flutter create`).

Status: konfigurasi CI ada, **belum pernah dieksekusi di GitHub** (belum ada
run).
