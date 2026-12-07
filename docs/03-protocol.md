# 03 — Protokol Pesan

Transport: WebSocket teks JSON di `ws://<ip>:45678/ws`. Satu koneksi per perangkat.

## Amplop

```json
{ "v": 2, "type": "stats", "id": "uuid-v4", "token": "k7Qx…", "payload": { } }
```

- `v` — versi protokol, integer. Server menolak `v` ≠ 2 dengan `error {code: "UNSUPPORTED_VERSION"}` dan menutup koneksi. Pesan error dibalas **memakai versi klien** supaya APK lama tetap bisa membacanya.
- `type` — snake_case, lihat tabel.
- `id` — UUID pesan; dipakai untuk korelasi (`pong.replyTo`, `show_response.replyTo`, `error.replyTo`).
- `payload` — objek, boleh kosong `{}`.
- `token` — opsional di amplop; `sessionToken` dari `hello_ack`. Wajib pada setiap pesan R→S setelah `hello_ack` (lihat di bawah). Bila ada, harus string. Field ini tidak ditulis ke JSON bila kosong.

Pesan tanpa salah satu field wajib (`v`, `type`, `id`, `payload`) → `error {code: "BAD_MESSAGE"}`; sebelum `hello_ack`, pesan selain `hello` → `error {code: "NOT_AUTHENTICATED"}` + close.

> **Penting — versi 2 memutus kompatibilitas.** `v` dinaikkan dari 1 ke 2
> untuk NSVC v3 (skala 100 PC). APK dan server **harus diperbarui
> bersamaan**: versi berbeda saling menolak dengan `UNSUPPORTED_VERSION`.
> Remote menampilkan "Versi tidak cocok — perbarui APK dan server." dan
> **tidak** mencoba connect ulang otomatis (percobaan ulang tidak akan
> pernah berhasil).

### Token per pesan

- `hello` tidak membawa `token` (token baru diterima di `hello_ack`).
- Setiap pesan R→S lain, termasuk `pong` dan `stats`, wajib membawa `token` yang sama dengan `sessionToken` milik **koneksi WebSocket itu**. Token dari koneksi lama (grace 60 s) hanya berlaku untuk HTTP; setelah reconnect, remote harus memakai token dari `hello_ack` yang baru.
- Server membandingkan token dalam waktu konstan. Token kosong atau salah → `error {code: "NOT_AUTHENTICATED", replyTo: <id>}`, pesan **tidak** diproses, dan server mencatat peringatan ke Log tanpa nilai token.
- Setelah 3 pesan berturut-turut dengan token kosong/salah, server menutup koneksi dengan close code `4003` (`invalid token`). Satu pesan bertoken benar mereset hitungan.
- Remote menempelkan token di satu jalur kirim (`SignalingClient.send`). Pesan selain `hello` yang akan dikirim sebelum `hello_ack` diterima pada koneksi saat ini dibuang (log debug), karena server pasti menolaknya.
- Pesan S→R tidak membawa `token`: server adalah endpoint tepercaya, dan remote hanya bicara ke server yang dipilihnya.
- Nilai token tidak boleh ditulis ke log di sisi mana pun.

## Enum

| Enum | Nilai |
|---|---|
| `Role` | `source`, `operator` |
| `StageStatus` | `on_air`, `preview`, `standby` |
| `StreamKind` | `screen`, `camera` |
| `ContentType` | `screen`, `camera`, `file`, `image`, `youtube`, `web` |
| `QualityProfile` | `low`, `medium`, `high` |
| `TransportMode` | `auto`, `udp_only`, `tcp_only`, `relay_only` |
| `Transition` | `cut`, `fade` |
| `WindowCommand` (v2) | `minimize`, `restore`, `query` |
| `WindowState` (v2) | `normal`, `minimized`, `maximized` |
| `ResolutionPreset` (v2) | `auto`, `p480`, `p720`, `p1080` |
| `RelayRole` (v3) | `none`, `hub`, `sub_relay`, `leaf` |
| `ErrorCode` | `BAD_MESSAGE`, `UNSUPPORTED_VERSION`, `NOT_AUTHENTICATED`, `AUTH_FAILED`, `BLOCKED`, `FORBIDDEN`, `LIMIT_REACHED`, `NOT_FOUND`, `HUB_UNREACHABLE` (v3), `TOPOLOGY_CONFLICT` (v3), `INTERNAL` |

## Daftar Pesan

Arah: `R→S` remote ke server, `S→R` server ke remote, `↔` dua arah.

| type | Arah | Role pengirim | Ringkas |
|---|---|---|---|
| `hello` | R→S | — | pairing |
| `hello_ack` | S→R | — | token + role + config awal |
| `offer` | R→S | source/operator | SDP offer per `streamId` |
| `answer` | S→R | — | SDP answer |
| `ice` | ↔ | — | ICE candidate |
| `stream_started` | R→S | source/operator | track mulai |
| `stream_stop` | ↔ | — | hentikan stream (S→R = perintah) |
| `ping` | S→R | — | `{t}` |
| `pong` | R→S | — | `{t, replyTo}` |
| `stats` | R→S | — | metrik WebRTC |
| `config_update` | S→R | — | transport/ice/profil |
| `quality_request` | S→R | — | profil kualitas target |
| `stage_state` | S→R | — | status device di Stage |
| `show_request` | R→S | source/operator | minta tampil |
| `show_response` | S→R | — | hasil |
| `control` | R→S | **operator** | kontrol player |
| `stage_command` | R→S | **operator** | kontrol Stage |
| `stage_snapshot` | S→R | — | state Stage penuh (untuk operator) |
| `wallpaper_set` | R→S | **operator** | ganti wallpaper |
| `youtube_open` | R→S | source/operator | buka YouTube |
| `youtube_close` | R→S | source/operator | tutup YouTube |
| `web_open` | R→S | source/operator | buka halaman web |
| `web_close` | R→S | source/operator | tutup halaman web |
| `file_uploaded` | S→R | — | broadcast file baru |
| `kick` | S→R | — | putus paksa |
| `server_info` | S→R | — | OS, hostname, nama alias, MAC server (v2); dikirim ulang ke semua HP saat nama alias berubah |
| `server_rename` | R→S | source/operator | ganti nama alias server; server membalas `server_info` ke semua HP |
| `window_command` | R→S | source | minimize/restore jendela server (v2) |
| `window_state` | S→R | — | state jendela server saat ini (v2) |
| `resolution_request` | R→S | source | ganti resolusi capture di HP (v2) |
| `talkback_offer` | S→R | — | SDP offer audio balik server→HP (v2) |
| `talkback_answer` | R→S | — | SDP answer talkback (v2) |
| `talkback_ice` | ↔ | — | ICE candidate untuk talkback (v2) |
| `topology_update` | S→R / node→node | — | bentuk tree & peran saat ini (v3) |
| `relay_offer` | node→node | — | SDP offer untuk link relay hub→child (v3) |
| `relay_answer` | node→node | — | SDP answer link relay (v3) |
| `relay_ice` | ↔ | — | ICE candidate link relay (v3) |
| `hub_failover` | R→S (HP→backup) | — | minta backup menjadi hub (v3.4) |
| `hub_elect` | node→node | — | usulan kandidat hub (v3, belum dipakai) |
| `hub_heartbeat` | S→R / node→HP | — | heartbeat hub tiap ~500 ms (v3.4) |
| `error` | ↔ | — | kesalahan; HP→PC membawa `TOPOLOGY_CONFLICT` |

## Detail & Contoh

### `hello` (R→S)
```json
{ "pin": "4821", "deviceId": "a1b2…", "name": "Tablet Budi", "model": "Samsung SM-T510",
  "osVersion": "Android 14", "appVersion": "1.0.0",
  "capabilities": { "screen": true, "camera": true, "file": true, "h264": true } }
```
Validasi: `pin` kosong atau 4 digit; `deviceId` 8–64 char; `name` 1–40 char; `capabilities` boolean map.
`deviceId` dibangkitkan sekali di remote (UUID) dan disimpan di `shared_preferences`; stabil antar sesi.

> **Catatan (v2):** tidak ada lagi `StreamKind.mic` / `ContentType.mic` —
> berbagi mikrofon sebagai sumber terpisah dihapus. Track audio mikrofon
> tetap boleh ikut pada stream `screen`/`camera` (lihat `stream_started`
> `hasAudio`). `capabilities` tidak lagi mengirim `"mic"`.

`pin` kosong berarti remote **tidak** mengirim PIN: server hanya menerima lewat
pairing memory (`rememberPairing`, 24 jam, lihat bagian "Pairing PIN" di bawah).
Percobaan seperti ini **tidak dihitung** sebagai kegagalan PIN (tidak bisa
mengunci IP), karena PIN kosong bukan tebakan PIN — PIN server selalu 4 digit.

### `hello_ack` (S→R)
```json
{ "sessionToken": "k7Qx…", "role": "source", "serverName": "MediaServer-PC",
  "config": { "transportMode": "auto", "iceServers": [ { "urls": ["stun:stun.l.google.com:19302"] } ],
              "defaultProfile": "medium", "maxStreams": 9 } }
```
`sessionToken` 32 byte random base64url. Di WebSocket, token wajib ditempel di setiap pesan R→S berikutnya pada koneksi ini (lihat "Token per pesan"). Untuk HTTP (`Authorization: Bearer`), token berlaku sampai koneksi putus + grace 60 s (untuk upload yang sedang berjalan saat reconnect).

### `offer` / `answer` (↔)
```json
{ "streamId": "scr-1", "sdp": "v=0…", "sdpType": "offer" }
```
Satu `RTCPeerConnection` per **link** (HP→hub, hub→child) — bukan per device.
`streamId` dipakai untuk mencocokkan track dengan `stream_started`. Renegosiasi
(track baru) tetap memakai `offer` dengan `streamId` baru. Lihat bagian
[Hub/Relay Topology](#hubrelay-topology) untuk link relay (`relay_offer`).

### `ice` (↔)
```json
{ "streamId": "scr-1", "candidate": "candidate:…", "sdpMid": "0", "sdpMLineIndex": 0 }
```
Dalam mode `udp_only`/`tcp_only`, penerima **membuang** candidate yang protokolnya tidak sesuai (lihat `07-transport-modes.md`).

### `stream_started` (R→S)
```json
{ "streamId": "scr-1", "kind": "screen", "width": 1280, "height": 720, "fps": 30, "hasAudio": false }
```
Server membuat entri ContentRegistry dengan `sourceId = "<deviceId>:<streamId>"`.

### `stream_stop` (↔)
```json
{ "streamId": "scr-1", "reason": "user" }
```
S→R berarti perintah operator; remote wajib menghentikan track dan membalas `stream_stop` sendiri.

### `ping` / `pong`
```json
{ "t": 1731200000000 }
{ "t": 1731200000000, "replyTo": "<id ping>" }
```
Remote **wajib** membalas segera di handler pesan (bukan di isolate lain). Server menghitung RTT = now − t.

### `stats` (R→S), tiap 2 s
```json
{ "streamId": "scr-1", "bitrateKbps": 1450, "fps": 29, "width": 1280, "height": 720,
  "rttMs": 23, "lossPct": 0.4, "jitterMs": 6, "transport": "udp", "candidateType": "host",
  "audioLevel": 0.12, "orientation": "landscape" }
```

### `config_update` (S→R)
```json
{ "transportMode": "tcp_only", "iceServers": [ { "urls": ["turn:10.0.0.5:3478?transport=tcp"], "username": "u", "credential": "p" } ],
  "defaultProfile": "medium", "iceRestart": true }
```
`iceRestart: true` → remote melakukan `createOffer({iceRestart: true})` untuk semua stream aktif.

### `quality_request` (S→R)
```json
{ "streamId": "scr-1", "profile": "low", "maxBitrateKbps": 600, "maxFps": 20, "scaleDown": 2.0 }
```
Remote menerapkan ke `RTCRtpSender.parameters.encodings[0]` lalu `setParameters`.

### `stage_state` (S→R)
```json
{ "status": "on_air", "layoutId": "grid2x2",
  "slots": [ { "sourceId": "a1b2:scr-1", "deviceId": "a1b2", "index": 0, "kind": "screen", "label": "Budi" } ],
  "previewSlots": [] }
```
Dikirim hanya saat status device berubah. `status` = agregat: `on_air` jika ≥1 stream di Program, else `preview` jika ≥1 di Preview, else `standby`.

`slots`/`previewSlots` berisi **hanya slot milik perangkat penerima** (per-device), agar
remote bisa decides "ON AIR" tanpa perlu tahu semua slot server. `sourceId` =
`"<deviceId>:<streamId>"` untuk live, `"file:<id>"`, `"yt:<videoId>"`, `"web:<id>"`.

### `show_request` / `show_response`
```json
{ "streamId": "cam-1", "message": "Presentasi kelompok 2" }
{ "replyTo": "<id request>", "approved": true, "target": "program", "slotIndex": 2 }
```
`target` ∈ `program`, `preview`, `null` (ditolak). Timeout 60 s → `approved: false, reason: "timeout"`.

Untuk berkas upload atau YouTube (B9.6), kirim `sourceId` alih-alih `streamId`:
```json
{ "sourceId": "file:3f2a…", "message": "Video kelompok 2" }
{ "sourceId": "yt:dQw4w9WgXcQ" }
```
`sourceId` hanya boleh `file:<id>`, `yt:<videoId>`, atau `web:<id>` (maks 80 karakter) dan harus sudah terdaftar di server; bila tidak → `show_response {approved: false, reason: "not_found"}`. Sumber live selalu lewat `streamId` (server menyusun `<deviceId>:<streamId>` dari koneksi pengirim, jadi HP tidak bisa meminta stream milik HP lain).

### `control` (R→S, operator)
```json
{ "sourceId": "file:abc123", "action": "seek", "value": 42.5 }
{ "sourceId": "file:abc123", "action": "playAt", "value": 1731000000 }
```
`action` ∈ `play`, `pause`, `stop`, `seek` (detik), `volume` (0–1.5), `loop` (bool), `mute` (bool), `playAt` (detik Unix).

`playAt` dipakai untuk **playback serempak antar PC**: pengirim menetapkan
waktu absolut (detik Unix) saat posisi 0 harus tampil; tiap server menghitung
selisih terhadap jam lokalnya lalu melompat ke posisi yang sesuai — PC yang
menerima pesan lebih lambat tetap menampilkan bingkai yang sama pada saat yang
sama. `control` hanya berlaku untuk sumber berkas (`file:<id>`) yang sedang
diputar di server itu; pesan untuk sumber lain diabaikan dengan log peringatan.

### `stage_command` (R→S, operator)
```json
{ "command": "assignSlot", "args": { "target": "preview", "slotIndex": 1, "sourceId": "a1b2:scr-1" } }
```
| command | args |
|---|---|
| `setLayout` | `target` (`preview`/`program`), `layoutId` |
| `assignSlot` | `target`, `slotIndex`, `sourceId` (null = kosongkan) |
| `swapSlots` | `target`, `a`, `b` |
| `take` | `transition` |
| `showSingle` | `sourceId` |
| `recallScene` | `sceneId`, `target` |
| `saveScene` | `name` |
| `setMasterVolume` | `value` |
| `setSourceVolume` | `sourceId`, `value`, `mute` |

Server membalas `stage_snapshot` ke semua operator setelah perubahan.

### `stage_snapshot` (S→R, operator)
```json
{ "preview": { "layoutId": "single", "slots": [ { "index": 0, "sourceId": null } ] },
  "program": { "layoutId": "grid2x2", "slots": [ … ] },
  "sources": [ { "sourceId": "a1b2:scr-1", "type": "screen", "deviceName": "Tablet Budi", "isLive": true } ],
  "scenes": [ { "id": "s1", "name": "Pembukaan", "hotkey": 1 } ],
  "audio": { "master": 1.0, "mode": "main_slot" } }
```

### `wallpaper_set` (R→S, operator)
```json
{ "fileId": "abc123" }
```
Balasan: `wallpaper_set` S→R `{ "ok": true }` atau `error`.

### `youtube_open` / `youtube_close`
```json
{ "videoId": "dQw4w9WgXcQ", "title": "Opsional" }
{ "videoId": "dQw4w9WgXcQ" }
```
`videoId` wajib cocok `^[A-Za-z0-9_-]{11}$`. `sourceId = "yt:<videoId>"`. Melebihi 2 aktif → `error LIMIT_REACHED`.

### `web_open` / `web_close`
```json
{ "url": "https://example.com/halaman", "title": "Opsional" }
{ "url": "https://example.com/halaman" }
```
`url` wajib http/https valid (8–2048 karakter). Server membuat id pendek dan mendaftarkan
konten `sourceId = "web:<id>"` (URL disimpan di registry server, bukan di sourceId).
Melebihi 2 aktif → `error LIMIT_REACHED`. Dirender server lewat webview (`loadUrl`),
bukan embed IFrame YouTube.

### `file_uploaded` (S→R broadcast / S→R beralamat, v3 Stage 5)
```json
{ "fileId": "abc123", "name": "video.mp4", "size": 10485760, "type": "file", "uploaderDeviceId": "a1b2" }
```

Field opsional v3 Stage 5 untuk **tarik berantai**:

| Field | Opsional | Arti |
|---|---|---|
| `checksum` | ya | SHA-256 isi berkas, 64 hex huruf kecil |
| `sourceHubId` | ya | `host:port` hub asal rantai (null/tidak ada = mesh) |
| `from` | ya | `host:port` induk yang menyimpan berkas (dihitung hub) |
| `to` | ya | `host:port` node tujuan; **ada** = perintah tarik, bukan pengumuman |
| `pullToken` | ya | token tarik berumur 1 jam, hanya berlaku untuk `fileId` ini |

- **Broadcast (tanpa `to`)** = berkas baru tersedia di PC pengirim; remote
  menambahkannya ke daftar berkas dan mengelompokkannya per `checksum`.
- **Beralamat (`to` terisi)** = perintah tarik untuk PC tujuan. Remote
  **tidak** memasukkannya ke daftar berkas (kalau dimasukkan, berkas tampak
  sudah ada di semua PC padahal belum), melainkan meneruskannya ke PC tujuan
  lewat `HubSelector.forwardFileUpload`. Field `from` **tidak ditulis ulang**
  HP — PC tujuan mencocokkannya dengan `parentId` yang dihitung hub sendiri.
  Perbedaan ini penting: hub bisa menghitung IP sedangkan HP mengenalnya
  sebagai hostname mDNS.
- PC tujuan lalu `GET http://<from>/api/files/<fileId>` dengan header
  `x-nsvc-pull-token` (dan `Range: bytes=<offset>-` bila melanjutkan `.part`),
  memverifikasi checksum, lalu menyiarkan `file_uploaded` biasa ke remote
  (yang akan mengirim perintah tarik ke anak-anaknya). Rantai berhenti di
  leaf.
- PC **mengabaikan** `file_uploaded` beralamat bila `to` bukan dirinya,
  `from` ≠ `parentId` hasil `HubEndpoint.normalize`, atau checksum tidak
  valid. Hub mengabaikan semua pesan beralamat (hub tidak menarik dari siapa
  pun).

### `kick` (S→R)
```json
{ "reason": "operator" }
```
Server menutup koneksi setelah mengirim. `reason` ∈ `operator`, `blocked`, `server_shutdown`.

### `error` (S→R)
```json
{ "code": "FORBIDDEN", "message": "stage_command requires operator role", "replyTo": "<id>" }
```

## Pesan v2 — Multi-PC

### `server_info` (S→R)
```json
{ "os": "Windows 10.0.19045", "name": "STUDIO-PC", "serverName": "PC-01", "macAddress": "A4:83:E7:11:22:33", "version": "1.0.0", "chainUpload": true }
```
Dikirim server tepat setelah `hello_ack`. Semua field bersifat best-effort —
`macAddress` boleh tidak ada bila OS tidak menyediakannya (dibaca sekali saat
server start via `getmac`/`ifconfig`/sysfs).

- `name` — **hostname** PC (maks 40). Dipakai remote hanya untuk mencocokkan
  alamat hub (`HubSelector._resolveServerId`), bukan untuk label.
- `serverName` — **nama alias** server (opsional, 1–40 setelah
  `sanitizeServerName`). Remote memakainya sebagai label PC di semua daftar
  dan menyimpannya ke `saved_servers.name`. Server lama yang tidak
  mengirimnya → remote memakai `name` seperti sebelumnya.

Server juga mengirim `server_info` ke **semua** HP yang terhubung setiap kali
nama alias berubah — dari halaman Settings PC maupun lewat `server_rename` dari
HP mana pun — sehingga nama di PC, mDNS, dan semua HP selalu sama. Ganti nama
**tidak** me-restart server (koneksi HP tetap hidup); hanya registrasi mDNS
yang diumumkan ulang dengan nama baru.

`chainUpload` (v3 Stage 5, opsional) menandai build server yang **mengerti**
`file_uploaded` beralamat + `GET /api/files/:id` dengan `Range` dan
`x-nsvc-pull-token`. Field absen = server versi lama. Remote hanya meng-upload
sekali ke hub bila **semua** PC yang terhubung mengumumkan `true`; satu PC
lama saja membuat remote kembali ke mesh supaya tidak ada PC yang kehilangan
berkas.

### `server_rename` (R→S)
```json
{ "name": "Lab Utama" }
```
HP meminta server memakai nama alias baru. `name` wajib string ≤ 40 yang tidak
kosong setelah `sanitizeServerName` (karakter kontrol dibuang, spasi
dirapikan); selain itu → `error {code: "BAD_MESSAGE"}`. Boleh dikirim role
`source` maupun `operator`.

Server menyimpan nama ke `config.json` (`serverName`), lalu mengirim
`server_info` berisi `serverName` baru ke **semua** HP — termasuk pengirim,
yang memakainya sebagai konfirmasi (`ConnectionManager.renameServer` menunggu
maks 5 s). Karena nama disimpan di PC, HP hanya bisa mengganti nama PC yang
sedang terhubung. HP yang sedang tidak terhubung menerima nama baru lewat
`hello_ack.serverName` + `server_info` saat tersambung lagi.

Nama default server = username yang login di PC (`USERNAME` di Windows,
`USER`/`LOGNAME` di macOS/Linux), lalu nama komputer. Config lama yang masih
berisi default otomatis `MediaServer-<host>` dimigrasi sekali ke default baru;
nama pilihan user tidak diubah.

### `window_command` (R→S)
```json
{ "command": "minimize" }
```
`command` ∈ `minimize`, `restore`, `query`. Mengatur jendela server.
`query` dibalas `window_state`:

### `window_state` (S→R)
```json
{ "state": "normal" }
```
`state` ∈ `normal`, `minimized`, `maximized`.

### `resolution_request` (R→S)
```json
{ "preset": "p720" }
```
`preset` ∈ `auto`, `p480`, `p720`, `p1080`. HP memberitahu server resolusi
capture yang sedang dipakai. Server memakai ini sebagai **batas atas profil
kualitas**: p480 → `low`, p720 → `medium`, p1080/`auto` → tanpa batas.

HP juga menerapkan presetnya sendiri di sisi lokal:
- **kamera** — capture dibuka ulang pada ukuran preset (720p = 1280×720,
  480p = 640×480, 1080p = 1920×1080). `MediaStreamTrack.applyConstraints`
  tidak mengubah ukuran frame di `flutter_webrtc`, jadi kamera harus
  dibuka ulang; `replaceTrack` dipakai, tanpa negosiasi ulang.
- **layar** — `MediaProjection` terkunci ke ukuran layar dan tidak bisa
  di-resize, jadi preset diterapkan lewat encoder
  (`scaleResolutionDownBy`), juga tanpa negosiasi ulang.
- **mikrofon** — tidak ada video, jadi preset tidak berpengaruh.

Skala/zoom output (100% / 75% / 50%) dipilih user di HP dan diterapkan lewat
encoder (`scaleResolutionDownBy`) untuk **semua** PC tujuan.

### `talkback_offer` / `talkback_answer` / `talkback_ice`
```json
{ "streamId": "…", "sdp": "v=0…" }
{ "streamId": "…", "candidate": "candidate:…", "sdpMid": "0", "sdpMLineIndex": 0 }
```
Alur audio dua arah: server menangkap mikrofonnya, mengirim `talkback_offer`
ke HP; HP membalas `talkback_answer`, lalu pertukaran `talkback_ice`. Audio
dari server diputar lewat loudspeaker HP (`Helper.setSpeakerphoneOn`).
Sesi talkback terpisah dari sesi stream — `streamId` talkback tidak sama
dengan `streamId` video.

## Hub/Relay Topology

Bagian ini menjelaskan pesan v3 (NSVC v3 — skala 100 PC). Desain lengkap:
[`13-scale-100-design.md`](13-scale-100-design.md).

### Peran node

| `RelayRole` | wire | Arti |
|---|---|---|
| `none` | `none` | PC biasa — bukan bagian tree |
| `hub` | `hub` | lapis 0: menerima stream HP, fan-out ke sub-relay |
| `subRelay` | `sub_relay` | lapis ≥ 1: menerima dari parent, fan-out ke leaf |
| `leaf` | `leaf` | ujung tree: hanya decode & menampilkan |

### Urutan handshake

```mermaid
sequenceDiagram
  participant H as HP
  participant HB as Hub (lapis 0)
  participant R as Sub-relay / Leaf

  Note over H,HB: Jalur media — TIDAK berubah dari v1
  H->>HB: offer {streamId, sdp}
  HB-->>H: answer {streamId, sdp}
  H->>HB: ice {streamId, candidate}

  Note over HB,R: Jalur relay — pesan terpisah
  HB->>R: relay_offer {streamId, sdp}
  R-->>HB: relay_answer {streamId, sdp}
  HB->>R: relay_ice {streamId, candidate}
  R-->>HB: relay_ice {streamId, candidate}

  HB-->>H: topology_update {hubId, role, parentId, childIds, tier, fanOutMax}
  HB-->>R: topology_update {hubId, role, parentId, childIds, tier, fanOutMax}
  HB-->>H: hub_heartbeat {hubId, seq, loadPct}  (tiap ~500 ms)
```

- **HP → hub** memakai `offer` / `answer` / `ice` — **tidak berubah** dari v1.
  HP tetap membuka WebSocket signaling ke **semua** PC untuk kontrol; hanya
  jalur **media** yang dikurangi ke 1 (ke hub).
- **Hub → child** memakai `relay_offer` / `relay_answer` / `relay_ice`.
  Dipisahkan dari `offer`/`answer`/`ice` supaya server tahu ini stream
  relay, bukan sumber dari HP.
- **PC belum punya kanal ke PC lain (berlaku Stage 2–3).** Sesuai diagram di
  atas, pesan relay seolah dikirim langsung hub → child; di implementasi
  pesan itu **dititipkan lewat HP**: pengirim mengirim ke HP yang melaporkan
  PC tujuan, HP meneruskan ke PC tujuan berdasarkan field `to` (HP
  satu-satunya yang punya WebSocket ke semua PC). HP juga menulis ulang
  `from`/`to` memakai `serverId` yang ia kenal (host:port dari discovery),
  karena hub bisa mengenali dirinya sebagai IP sedangkan HP menemukannya
  lewat hostname mDNS. Detail:
  [`13-scale-100-design.md`](13-scale-100-design.md) §"Hasil awal Stage 3".
- Hub mengumumkan perannya lewat `topology_update{role: "hub"}` (tanpa `to`)
  segera setelah HP terautentikasi (dan setiap kali bentuk tree berubah).
  Saat toggle hub dimatikan, hub mengirim `topology_update{role: "none"}`
  dan HP kembali ke mesh.
- **Stage 3 — penugasan tree beralamat.** Hub menghitung tree dari laporan
  tiap HP, lalu mengirim satu `topology_update` per node dengan `to` = node
  tersebut. HP **tidak** mengubah pilihan hub-nya untuk pesan beralamat; ia
  hanya meneruskan. Node non-hub menerapkan `role`/`parentId`/`childIds`/
  `childOwners` dari pesan itu.
- `topology_update` dikirim setiap kali bentuk tree berubah (set anak
  berubah, node masuk/keluar, re-parent saat failover).
- `hub_heartbeat` dikirim hub tiap ~500 ms ke semua node & HP. 3 heartbeat
  hilang (≈1,5 s) → hub dianggap mati dan HP mempromosikan backup
  (`relayBackupHubId` yang diumumkan lewat `topology_update.backupId`).
  Bila belum pernah ada heartbeat (hub versi Stage 3), HP tidak menganggap hub
  mati hanya karena diam — perilakunya sama dengan Stage 3 (mesh saat socket
  putus). Lihat "Failover hub" di bawah.

### Failover hub (Stage 4)

```mermaid
sequenceDiagram
  participant H as HP
  participant A as Hub A (mati)
  participant B as Hub B (backup, di-pin)

  H--xA: hub_heartbeat (hilang 3×)
  Note over H: 1,5 s tanpa heartbeat → failover
  H->>B: hub_failover {newHubId: B, newHubHost, newHubPort, graceDeadlineMs: 0}
  B->>B: promoteToHub() (runtime, config tidak berubah)
  B-->>H: topology_update {role: hub, backupId}
  B-->>H: hub_heartbeat {hubId: B, seq: 1…}
  H->>B: offer {streamId, sdp} (sesi media baru)
```

- **Backup dipilih manual** oleh operator di Pengaturan Jaringan PC (`host:port`
  PC lain); belum ada election dinamis berbasis `loadPct`.
- HP mengirim `hub_failover` **hanya ke backup yang sedang terhubung** ke HP
  itu. Bila backup tidak terhubung (atau belum di-pin), HP kembali ke mesh —
  lebih baik daripada menunggu hub yang tidak pernah hidup.
- Backup tidak mengubah config: setelah restart ia kembali mengikuti
  `relayHubEnabled`. Promosi hanya berlaku sampai proses berhenti.
- Sesi media ke hub baru dibuat **baru** (offer/answer biasa dari HP), bukan
  ICE restart: sesi ke hub lama sudah tidak bisa dipakai setelah hub berganti.
  ICE restart tetap dipakai untuk gangguan jaringan biasa pada hub yang sama.
- `graceDeadlineMs` dikirim `0` dan belum dipakai penerima (reserved).

### Dua hub aktif — `TOPOLOGY_CONFLICT`

Bila HP menerima `topology_update{role: "hub"}` dari dua PC yang sama-sama
masih terhubung, aturannya deterministik: **id terkecil menang**
(perbandingan string `host:port`, jadi semua HP memilih pemenang yang sama).
HP mengirim `error{code: "TOPOLOGY_CONFLICT", winnerHubId, loserHubId}` ke PC
yang kalah; PC itu berhenti menjadi hub (`standDown`) sampai toggle hub di
config-nya diubah operator. Hub lama yang **sudah putus** tidak dianggap
saingan — promosi backup memang menghasilkan hub baru.

### `topology_update` (S→R / node→node)
```json
{ "hubId": "192.168.1.10:45678", "role": "sub_relay",
  "parentId": "192.168.1.10:45678", "childIds": ["192.168.1.30:45678"],
  "tier": 1, "fanOutMax": 20,
  "from": "192.168.1.10:45678", "to": "192.168.1.20:45678",
  "childOwners": { "192.168.1.30:45678": "a1b2c3d4" } }
```
`role` wajib salah satu dari `none` / `hub` / `sub_relay` / `leaf`.
`parentId` null (tidak ditulis) untuk hub. `tier` = indeks lapis relay
(0 = hub, 1 = anak hub, dst). `fanOutMax` = batas anak per node relay.

| Field | Opsional | Arti |
|---|---|---|
| `from` | ya | `host:port` pengirim asli; diisi hub |
| `to` | ya | `host:port` node tujuan; **ada** = penugasan beralamat |
| `childOwners` | ya | anak → `deviceId` HP yang meneruskan sinyal pengirim ke anak itu |
| `backupId` | ya | `host:port` PC backup hub (Stage 4); hanya diisi hub |
| `chainUpload` | ya | hub menyatakan tree siap menerima satu upload berantai (Stage 5) |

- **HP → hub (laporan):** `topology_update{role: "none", childIds: [...]}` berisi
  PC lain yang dijumpai HP itu. Hub memakai laporan ini untuk membangun
  adjacency dan tree — bukan daftar leaf datar seperti Stage 2.
- **Hub → node (penugasan):** `topology_update{role: "sub_relay"|"leaf",
  parentId, childIds, childOwners, from: hub, to: node}`. Wajib `to`,
  `parentId`, `tier ≥ 1`; `childOwners` wajib mencakup semua `childIds`.
  Penerima menolak `relay_offer` yang `from`-nya bukan `parentId` setelah
  penugasan diterima.
- **`childOwners` dipakai sub-relay** untuk mengirim `relay_offer`/`relay_ice`
  ke anaknya lewat HP yang terhubung ke keduanya (hub mengirim penugasan
  lewat HP yang melaporkan node).
- **`backupId`** hanya muncul di broadcast hub (tanpa `to`). HP menyimpannya
  dan memakainya saat failover; node lain mengabaikannya. Server tidak
  mengumumkan `backupId` bila nilainya kosong, tidak valid, atau menunjuk PC
  itu sendiri.
- **`chainUpload`** (Stage 5) hanya muncul di broadcast hub, dan bernilai
  `true` bila server ini hub, tree sudah dihitung, dan tidak ada kandidat anak
  yang belum punya penugasan (`RelayManager.canChainUpload`). Nilainya tetap
  `true` walau tree hanya berisi hub; HP yang wajib mensyaratkan `childIds`
  tidak kosong sebelum memilih rantai. Bila hub mengumumkan ulang tanpa
  `chainUpload`, HP **mencabut** nilai lama dan kembali ke mesh.

### `relay_offer` / `relay_answer` / `relay_ice` (node↔node)
```json
{ "streamId": "relay:…", "sdp": "v=0…", "sdpType": "offer",
  "kind": "screen", "from": "192.168.1.10:45678", "to": "192.168.1.20:45678" }

{ "streamId": "relay:…", "sdp": "v=0…", "sdpType": "answer",
  "from": "192.168.1.20:45678", "to": "192.168.1.10:45678" }

{ "streamId": "relay:…", "candidate": "candidate:…", "sdpMid": "0",
  "sdpMLineIndex": 0, "from": "192.168.1.20:45678",
  "to": "192.168.1.10:45678" }
```
Bentuknya sama dengan `offer`/`answer`/`ice`; bedanya hanya type pesan, supaya
penerima tahu itu stream relay (bukan sumber).

Field tambahan (opsional, **tidak** menaikkan `protocolVersion` — klien lama
mengabaikannya):

| Field | Ada di | Arti |
|---|---|---|
| `kind` | `relay_offer` | `screen` / `camera` — label sumber di leaf |
| `from` | ketiganya | `host:port` pengirim asli (diisi hub/leaf, ditulis ulang HP) |
| `to` | ketiganya | `host:port` tujuan; HP memakai ini untuk meneruskan |

- Penerima `relay_offer` hanya memproses bila `to` tidak ada **atau** cocok
  dengan salah satu identitasnya: `ip:port`, `hostname:port`, atau
  `hostname.local:port` (port selalu ikut dibandingkan — banyak PC memakai
  port default yang sama).
- Bila `to` tidak ada, pesan dianggap pengiriman langsung (hanya mungkin bila
  kelak PC punya kanal ke PC lain). Saat ini HP selalu mengisi `to`.
- Penolakan `kind` yang bukan `screen`/`camera`, atau `from`/`to` kosong,
  memakai `BAD_MESSAGE` yang sudah ada.

### `hub_failover` (HP→backup)
```json
{ "newHubId": "192.168.1.20:45678", "newHubHost": "192.168.1.20",
  "newHubPort": 45678, "graceDeadlineMs": 0 }
```
Dikirim HP ke PC backup saat hub lama berhenti mengirim heartbeat. Penerima
mempromosikan dirinya menjadi hub (runtime, config tidak berubah) lalu
mengumumkan `topology_update{role: "hub"}` + mulai `hub_heartbeat`.
`graceDeadlineMs` = lama waktu hub lama masih boleh melayani (0 = langsung
berhenti); saat ini selalu 0 dan belum dipakai penerima.

### `hub_elect` (node→node)
```json
{ "candidateId": "192.168.1.30:45678", "loadPct": 42.5 }
```
Usulan kandidat hub. Nama wire ini sudah direservasi di v2; belum dipakai —
Stage 4 memakai backup yang di-pin manual, dan `loadPct` belum diukur
(selalu 0 di `hub_heartbeat`).

### `hub_heartbeat` (hub→HP / hub→node)
```json
{ "hubId": "192.168.1.10:45678", "seq": 7, "loadPct": 0 }
```
`seq` naik monoton per hub. Receiver memakai **waktu dinding** untuk mendeteksi
heartbeat hilang (3×500 ms = 1,5 s) dan menyimpan `seq` untuk diagnostik;
watchdog di HP berjalan tiap 200 ms. Heartbeat dari PC yang bukan hub aktif
diabaikan.

### Error baru

| code | Arti |
|---|---|
| `HUB_UNREACHABLE` | Hub tidak bisa dihubungi (ICE gagal / timeout / proses mati). |
| `TOPOLOGY_CONFLICT` | Ada dua hub aktif bersamaan, atau tree tidak konsisten. |

### Upload berantai (Stage 5)

```mermaid
sequenceDiagram
  participant H as HP
  participant HB as Hub
  participant N as Node (anak)
  participant C as Child (cucu)

  H->>HB: POST /api/upload {file, checksum, chain=1}
  HB->>HB: tulis chunk + hitung SHA-256, cocokkan checksum
  HB-->>H: 200 {fileId, checksum, chain: true, childCount: 1}
  HB-->>H: file_uploaded (broadcast, checksum+sourceHubId)
  HB->>H: file_uploaded {to: N, from: HB, pullToken, checksum}
  H->>N: teruskan file_uploaded (from tidak diubah)
  N->>HB: GET /api/files/<id> + x-nsvc-pull-token [+ Range]
  HB-->>N: 200/206 + x-nsvc-checksum
  N->>N: verifikasi checksum → simpan final
  N-->>H: file_uploaded (broadcast, sourceHubId: HB)
  N->>H: file_uploaded {to: C, from: N, pullToken}
  H->>C: teruskan
  C->>N: GET ...
```

- Hanya **hub** yang menerima upload berantai. `chain=1` diabaikan node
  biasa; response `chain:false` memberitahu HP bahwa ia harus mengirim
  sendiri ke PC lain.
- Hub memakai `childOwners`/penugasan tree untuk menentukan `to` tiap anak,
  dan mengirim perintah tarik lewat HP pemilik anak itu (sama seperti
  `relay_offer`). `from` diisi identitas induk **menurut hub**.
- Node yang menerima perintah tarik memverifikasi `from == parentId`
  (dinormalisasi `HubEndpoint.normalize`) sebelum menarik. Setelah berhasil,
  ia menyiarkan `file_uploaded` biasa **dan** meneruskan perintah tarik ke
  anak-anaknya sendiri.
- Resume: `.part` disimpan di direktori upload; tarikan berikutnya memakai
  `Range: bytes=<panjang .part>-`. Server yang mengabaikan `Range` (membalas
  200) membuat penerima menulis ulang dari nol — tidak menghasilkan berkas
  dobel. `416` membuang `.part` supaya bisa diulang.
- Checksum wajib: header `x-nsvc-checksum` dari induk, `checksum` di
  payload, dan checksum isi yang diterima harus sama. Beda satu byte →
  gagal, `.part` dihapus, tidak didaftarkan.
- Pull token berumur **1 jam** dan hanya berlaku untuk satu `fileId`.
  Menghapus berkas di induk mencabut tokennya; berkas yang gagal ditarik
  tidak muncul di registry node.

`TOPOLOGY_CONFLICT` dari HP membawa `winnerHubId` dan `loserHubId`; PC yang
kalah berhenti menjadi hub (`standDown`) sampai toggle hub di config-nya
diubah.

## HTTP

| Method | Path | Auth | Keterangan |
|---|---|---|---|
| GET | `/health` | — | `{ok:true, name, version, devices}` |
| GET | `/ws` | — | upgrade WebSocket |
| POST | `/api/upload` | Bearer | multipart field `file` + opsional `checksum`, `chain` |
| GET | `/api/files` | Bearer | daftar file |
| GET | `/api/files/:id` | Bearer / pull token | unduh/stream file; mendukung `Range` untuk resume |
| DELETE | `/api/files/:id` | Bearer (operator) | hapus |

`Authorization: Bearer <sessionToken>`. Token tak dikenal → 401. Role kurang → 403.

### `POST /api/upload` (v3 Stage 5)

Field multipart: `file` (wajib), `checksum` (opsional, 64 hex huruf kecil),
`chain` (`"1"` bila HP ingin hub menyebarkan). Server **selalu** menghitung
SHA-256 saat menulis chunk; bila `checksum` dikirim dan berbeda → `400
{"error":"checksum_mismatch"}`, berkas dihapus, tidak didaftarkan. Format
bukan hex → `400 {"error":"bad_checksum"}`.

```json
{ "ok": true, "fileId": "abc123", "name": "video.mp4", "size": 10485760,
  "checksum": "9f86d08…", "chain": true, "childCount": 2 }
```

`chain` = `true` hanya bila server ini hub dengan tree lengkap **dan** request
membawa `chain=1`. `childCount` = jumlah node yang dikirimi perintah tarik.
`chain:false` berarti HP harus mengirim sendiri ke PC lain (fallback mesh).

### `GET /api/files/:id` (v3 Stage 5)

- `Range: bytes=<start>-` atau `bytes=<start>-<end>` → `206` +
  `Content-Range: bytes <start>-<end>/<size>`; di luar ukuran → `416` +
  `Content-Range: bytes */<size>`. `Accept-Ranges: bytes` selalu dikirim.
- Header `x-nsvc-checksum` berisi SHA-256 berkas (bila tersedia).
- Auth: `Authorization: Bearer <sessionToken>` **atau**
  `x-nsvc-pull-token: <token>`. Pull token diterbitkan per berkas, berumur
  1 jam, dan dicabut saat berkas dihapus. Token untuk berkas lain ditolak
  `401`.
- `DELETE /api/files/:id` mencabut semua pull token berkas itu.

## Otorisasi

| Aksi | source | operator |
|---|---|---|
| Kirim stream, stats, show_request, youtube_open/close, web_open/close | ✓ | ✓ |
| Upload file | ✓ | ✓ |
| `window_command`, `resolution_request` | ✓ | ✓ |
| `server_rename` (ganti nama alias PC) | ✓ | ✓ |
| `control`, `stage_command`, `wallpaper_set`, DELETE file | ✗ | ✓ |
| Menerima `stage_snapshot` | ✗ | ✓ |

Role ditetapkan per `deviceId` oleh operator PC (persisten di config). Default `source`.

## Pairing PIN

- 4 digit, dibangkitkan acak saat server start; dapat digenerate ulang (semua koneksi lama tetap valid).
- Salah 5× dari IP yang sama dalam 1 menit → IP ditolak 5 menit (`error AUTH_FAILED`, `retryAfterSec`).
- Remote menyimpan `deviceId` + `serverId` yang pernah berhasil; saat reconnect tetap kirim PIN yang terakhir berhasil (server dapat menerima PIN lama untuk `deviceId` yang pernah berhasil selama ≤ 24 jam, konfigurasi `rememberPairing`).
- **Pairing tanpa PIN:** untuk server yang pernah dipakai, remote boleh mengirim `hello` dengan `pin` kosong; server menerimanya hanya lewat pairing memory (≤ 24 jam). Percobaan `pin` kosong **tidak menambah** hitungan kegagalan PIN, jadi tidak bisa mengunci IP (lihat juga: PIN kosong tidak pernah cocok dengan PIN 4 digit, jadi tidak ada informasi yang bocor).
- Setelah server menolak autentikasi, remote **tidak** mencoba ulang otomatis dengan PIN yang sama — user diminta memasukkan PIN lewat dialog.

## Versi

`v` dinaikkan hanya jika ada perubahan tak kompatibel. Field baru yang opsional tidak menaikkan versi; penerima mengabaikan field tak dikenal.

## QR Pairing (cadangan mDNS)

Server menampilkan QR (tombol **Tampilkan QR** di kartu PIN) berisi
`nsvc://pair?host=<ip>&port=<port>&pin=<4 digit>&name=<nama server>`.
Remote memindainya (`mobile_scanner`) lalu langsung mengirim `hello` dengan PIN
tersebut. Parser/encoder ada di `features/pairing/pairing_qr.dart` (identik di
kedua app); QR lain atau isi tidak valid diabaikan. QR memuat PIN, jadi
perlakukan seperti PIN yang tampil di layar (ganti PIN bila QR terlihat orang
yang tidak berhak).
