# 03 — Protokol Pesan

Transport: WebSocket teks JSON di `ws://<ip>:45678/ws`. Satu koneksi per perangkat.

## Amplop

```json
{ "v": 1, "type": "stats", "id": "uuid-v4", "token": "k7Qx…", "payload": { } }
```

- `v` — versi protokol, integer. Server menolak `v` ≠ 1 dengan `error {code: "UNSUPPORTED_VERSION"}`.
- `type` — snake_case, lihat tabel.
- `id` — UUID pesan; dipakai untuk korelasi (`pong.replyTo`, `show_response.replyTo`, `error.replyTo`).
- `payload` — objek, boleh kosong `{}`.
- `token` — opsional di amplop; `sessionToken` dari `hello_ack`. Wajib pada setiap pesan R→S setelah `hello_ack` (lihat di bawah). Bila ada, harus string. Field ini tidak ditulis ke JSON bila kosong.

Pesan tanpa salah satu field wajib (`v`, `type`, `id`, `payload`) → `error {code: "BAD_MESSAGE"}`; sebelum `hello_ack`, pesan selain `hello` → `error {code: "NOT_AUTHENTICATED"}` + close.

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
| `ErrorCode` | `BAD_MESSAGE`, `UNSUPPORTED_VERSION`, `NOT_AUTHENTICATED`, `AUTH_FAILED`, `BLOCKED`, `FORBIDDEN`, `LIMIT_REACHED`, `NOT_FOUND`, `INTERNAL` |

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
| `server_info` | S→R | — | OS, nama, MAC server (v2) |
| `window_command` | R→S | source | minimize/restore jendela server (v2) |
| `window_state` | S→R | — | state jendela server saat ini (v2) |
| `resolution_request` | R→S | source | ganti resolusi capture di HP (v2) |
| `talkback_offer` | S→R | — | SDP offer audio balik server→HP (v2) |
| `talkback_answer` | R→S | — | SDP answer talkback (v2) |
| `talkback_ice` | ↔ | — | ICE candidate untuk talkback (v2) |
| `error` | S→R | — | kesalahan |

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
Satu `RTCPeerConnection` per device. `streamId` dipakai untuk mencocokkan track dengan `stream_started`. Renegosiasi (track baru) tetap memakai `offer` dengan `streamId` baru.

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

### `file_uploaded` (S→R broadcast)
```json
{ "fileId": "abc123", "name": "video.mp4", "size": 10485760, "type": "file", "uploaderDeviceId": "a1b2" }
```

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
{ "os": "Windows 10.0.19045", "name": "STUDIO-PC", "macAddress": "A4:83:E7:11:22:33", "version": "1.0.0" }
```
Dikirim server tepat setelah `hello_ack`. Semua field bersifat best-effort —
`macAddress` boleh tidak ada bila OS tidak menyediakannya (dibaca sekali saat
server start via `getmac`/`ifconfig`/sysfs). Remote memakai `name` sebagai
label PC di daftar.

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

## HTTP

| Method | Path | Auth | Keterangan |
|---|---|---|---|
| GET | `/health` | — | `{ok:true, name, version, devices}` |
| GET | `/ws` | — | upgrade WebSocket |
| POST | `/api/upload` | Bearer | multipart field `file`; `{ok, fileId, name, size}` |
| GET | `/api/files` | Bearer | daftar file |
| GET | `/api/files/:id` | Bearer | unduh/stream file (untuk thumbnail remote) |
| DELETE | `/api/files/:id` | Bearer (operator) | hapus |

`Authorization: Bearer <sessionToken>`. Token tak dikenal → 401. Role kurang → 403.

## Otorisasi

| Aksi | source | operator |
|---|---|---|
| Kirim stream, stats, show_request, youtube_open/close, web_open/close | ✓ | ✓ |
| Upload file | ✓ | ✓ |
| `window_command`, `resolution_request` | ✓ | ✓ |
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
