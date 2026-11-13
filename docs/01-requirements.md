# 01 — Requirement & Scope

Network Sharing Video Center (NSVC): `media_server` (Flutter desktop, Windows target, macOS testing) dan `media_remote` (Flutter Android). Banyak HP terhubung ke satu server di LAN; operator memilih/menggabungkan sumber ke layar TV lewat alur Preview → Take → Program.

## Aktor

| Aktor | Perangkat | Peran |
|---|---|---|
| Operator | PC server (atau HP dengan role `operator`) | Mengatur Stage, perangkat, jaringan |
| Sumber (source) | HP/tablet Android | Share layar/kamera/file/YouTube, minta tampil |
| Penonton | TV/monitor | Hanya melihat output Program |

## Functional Requirements

### Discovery
- **FR-01** Server mem-broadcast layanan mDNS `_mediaserver._tcp` port 45678 dengan TXT `ver=1`, `name=<hostname>`. Port bisa diubah user; bila port terpakai server memakai port bebas berikutnya (maks 20) dan mengumumkan port yang benar-benar dipakai. Port umum (8080/8000/3000) dihindari agar tidak bentrok dengan aplikasi lain di PC.
- **FR-02** Remote menemukan semua server di LAN dan menampilkannya sebagai daftar live.
- **FR-03** Remote menyediakan input IP:port manual (fallback bila mDNS gagal, mis. emulator).
- **FR-04** Remote auto-connect bila hanya 1 server ditemukan dan server itu pernah dipairing.

### Pairing
- **FR-10** Server menampilkan PIN 4 digit; PIN bisa digenerate ulang oleh operator.
- **FR-11** `hello` wajib membawa PIN benar; salah → `error` + koneksi ditutup.
- **FR-12** Server membalas `hello_ack` berisi `sessionToken` dan `role` (`source` default, `operator` bila ditetapkan).
- **FR-13** Perangkat yang diblokir ditolak tanpa memeriksa PIN.
- **FR-14** Token sesi dipakai untuk otorisasi HTTP (`Authorization: Bearer`).

### Streaming
- **FR-20** Remote dapat mengirim kamera (depan/belakang) dan layar via WebRTC. Audio mikrofon boleh ikut sebagai track tambahan pada share layar/kamera, tetapi **tidak ada share mikrofon berdiri sendiri** (tombol mic dihapus).
- **FR-21** Satu `RTCPeerConnection` per perangkat; satu perangkat boleh mengirim beberapa track (`streamId` berbeda).
- **FR-22** Ganti kamera dan kamera↔layar memakai `replaceTrack` tanpa renegosiasi penuh bila memungkinkan.
- **FR-23** Remote mengirim `stream_started`/`stream_stop` beserta `streamId`, `kind`, resolusi.
- **FR-24** Share layar Android menjalankan foreground service `mediaProjection` sebelum capture dan menampilkan notifikasi.
- **FR-25** Remote menerapkan `quality_request` via `RTCRtpSender.setParameters` tanpa renegosiasi.

### Multi-source & Stage
- **FR-30** Server menerima hingga N stream aktif (default 9, dapat dikonfigurasi); kelebihan ditolak dengan `error`.
- **FR-31** Layout bawaan: single, side-by-side, grid2x2, grid3x3, pip-1, pip-3, spotlight-filmstrip.
- **FR-32** Setiap slot diisi stream HP, file video/gambar, YouTube, atau kosong.
- **FR-33** Preview dan Program terpisah; **Take** menyalin Preview → Program dengan transisi cut atau fade 300 ms.
- **FR-34** Operator dapat langsung menampilkan satu sumber ke Program (Single) dengan klik dua kali / tombol "Tampilkan di Program".
- **FR-35** Scene preset: simpan layout + isi slot (berdasarkan `deviceId`+`kind`), hotkey 1–9 (ke Preview), Shift+1–9 (langsung Program).
- **FR-36** Sumber terputus → placeholder "Sinyal hilang" lalu slot dikosongkan setelah N detik (default 10).
- **FR-37** Satu sumber boleh tampil di beberapa slot.
- **FR-38** Opsi auto-fill slot kosong saat sumber baru mulai.
- **FR-39** Server mengirim `stage_state` ke setiap perangkat yang statusnya berubah (on_air/preview/standby, slot, layout).
- **FR-40** HP dapat mengirim `show_request`; server menampilkan notifikasi; operator setuju/tolak atau mode auto-approve. **Since v2**: auto-approve aktif secara default (semua HP bisa langsung mengoperasikan stage tanpa menunggu persetujuan operator); toggle di UI Pengaturan dihapus.
- **FR-41** Audio mixer: volume 0–150% & mute per sumber, mode "ikut slot utama" / "campur semua ON AIR", master volume, VU meter.
- **FR-42** Output Program dapat ditampilkan fullscreen di monitor terpilih (jendela kedua) atau fullscreen di jendela utama.

### Konten
- **FR-50** Content registry mencatat semua sumber (live, file, YouTube) dengan metadata & status.
- **FR-51** Halaman Konten menampilkan grid thumbnail live (maks 6 preview live bersamaan), file, YouTube; filter per tipe/HP.
- **FR-52** Upload file via `POST /api/upload` (multipart, Bearer token), ekstensi mp4/mkv/mov/jpg/png/webp/mp3, maks 2 GB.
- **FR-53** `GET /api/files` daftar file; `DELETE /api/files/:id` hanya operator.
- **FR-54** YouTube diputar di server melalui embed resmi; `youtube_open {videoId}` / `youtube_close`; maks 2 aktif.
- **FR-55** Wallpaper Windows dapat diganti dari file yang diupload (`wallpaper_set`); macOS hanya simulasi.

### Perangkat & Monitoring
- **FR-60** Server ping WebSocket tiap 2 s; RTT rata-rata bergerak 5 sampel; riwayat 60 s; offline setelah 3 ping tak dibalas.
- **FR-61** Remote mengirim `stats` tiap 2 s (bitrate, fps, resolusi, rtt, loss, jitter, transport).
- **FR-62** Halaman Perangkat menampilkan tabel realtime + panel detail (sparkline ping, stream aktif) dan aksi kick/block/rename/setRole/tampilkan.
- **FR-63** Beranda menampilkan ringkasan: HP online, stream aktif, rata-rata ping, transport, sumber ON AIR, PIN, IP. **Since v2**: QR pairing besar (≥300×300 px) di tengah, teks `IP:port` dan PIN besar di bawahnya, serta daftar HP yang sedang terhubung.

### Multi-PC (v2)
- **FR-120** Remote dapat terhubung ke **beberapa server PC sekaligus**. Satu HP dapat mengirim stream yang sama ke semua PC yang terhubung.
- **FR-121** Setiap PC punya `RTCPeerConnection` sendiri di sisi remote; satu `MediaStream` lokal di-`addTrack` ke semua PC (libwebrtc menangani encode per-PC di native layer).
- **FR-122** Remote menyimpan daftar PC tersimpan di SQLite (`saved_servers`). Koneksi ulang tanpa PIN bila `sessionToken` masih valid.
- **FR-123** Remote menampilkan sheet daftar PC: status per PC, transport aktif, tombol putus, dan (untuk operator) tombol minimize/restore jendela server.
- **FR-124** Server mengirim `server_info` (OS, nama host, MAC bila ada) tepat setelah `hello_ack`; remote memakai nama itu untuk menampilkan PC.
- **FR-125** HP operator dapat mengirim `window_command` (`minimize` / `restore` / `query`); server membalas `window_state`.
- **FR-126** Remote dapat memilih preset resolusi capture: `auto` / 480p / 720p / 1080p. `auto` menurunkan resolusi seiring bertambahnya jumlah PC tujuan (≤2 PC → 720p, ≤4 PC → ~540p, >4 PC → 480p).
- **FR-127** Server dapat mengirim `resolution_request` ke remote; remote menerapkan constraint tanpa renegosiasi.
- **FR-128** Talkback: server menangkap mikrofonnya dan mengirim audio ke HP (`talkback_offer`/`answer`/`ice`). Tombol talkback di server aktif secara manual.
- **FR-129** Saat remote berbagi video (kamera/layar), speaker HP dimute agar tidak terjadi gema; mikrofon tetap aktif.
- **FR-130** Layar HP mati (`paused`) tidak menghentikan share; aplikasi yang ditutup (`detached`) memutus semua koneksi.
- **FR-131** Wakelock aktif selama share supaya layar HP tidak tidur sendiri.
- **FR-132** Auto-show: saat HP mulai share (layar/kamera), sumber **langsung** tampil di Program setiap PC yang terhubung dan output **otomatis fullscreen** — tanpa operator menekan tombol/tab apa pun. Layout dipilih otomatis sesuai jumlah sumber (1→single, 2→side_by_side, 3–4→grid2x2, 5+→grid3x3).
- **FR-133** Output fullscreen otomatis bisa diperkecil (Esc / tombol), dan keluar fullscreen otomatis saat sumber video terakhir berhenti.
- **FR-134** Auto-show berkas/YouTube/Web bersifat **aditif**: sumber yang sudah tampil di Program tidak ditendang — sumber baru masuk slot berikutnya dan layout menyesuaikan jumlah sumber. Auto-show live stream (FR-132) tetap mengganti penuh.
- **FR-135** Daftar berkas di HP dikelompokkan per berkas fisik: satu berkas yang dikirim ke N PC tampil **satu tile** (dengan penanda jumlah PC), bukan N tile duplikat.
- **FR-136** HP operator dapat mengontrol playback berkas di semua PC sekaligus: **putar serempak** (`playAt` dengan waktu mulai absolut — tiap PC menghitung posisi terhadap jam lokalnya), jeda, dan ulang dari awal; perintah dikirim ke tiap PC memakai `fileId` salinannya sendiri (`control`).
- **FR-137** Pengaturan remote (preset resolusi, skala capture, mikrofon saat berbagi) **persisten** antar sesi aplikasi. Default mikrofon untuk share layar/kamera diambil dari pengaturan ini, bukan hardcode.

### Jaringan
- **FR-70** Mode transport: Auto (UDP→TCP), UDP saja, TCP saja, Relay saja.
- **FR-71** Konfigurasi ICE server (STUN/TURN) dengan kredensial, dapat ditambah/dihapus/dites.
- **FR-72** Perubahan jaringan disebarkan via `config_update`; "Terapkan" memicu ICE restart di semua perangkat.
- **FR-73** Budget bitrate total server dibagi otomatis ke semua stream berdasarkan posisi di Stage.
- **FR-74** Server mendeteksi transport aktif per perangkat dari `getStats()` (candidate-pair terpilih).

### UI
- **FR-80** Server memakai `fluent_ui` tema gelap gaya Windows 10 dengan sidebar `NavigationView` dan acrylic/mica.
- **FR-81** Halaman: Beranda, Perangkat, Konten, Stage, Jaringan, Pengaturan, Log.
- **FR-82** Shortcut: Space = Take, F11 = fullscreen output, 1–9 scene, Shift+1–9 scene langsung Program, Esc keluar fullscreen.
- **FR-83** Remote menampilkan banner status Stage (ON AIR / PREVIEW / STANDBY) realtime.

### Remote Control
- **FR-90** HP dengan role `operator` dapat mengirim `stage_command` (setLayout, assignSlot, take, recallScene) dan `control` (play/pause/stop/seek/volume).
- **FR-91** Server menolak `stage_command`/`control` dari role `source` dengan `error`.

### Rilis
- **FR-100** Build Android release `--split-per-abi` dengan signing.
- **FR-101** Build Windows via GitHub Actions, artifact zip berisi semua DLL.
- **FR-102** Installer Inno Setup menambah aturan firewall TCP 45678-45697 + UDP, dihapus saat uninstall.
- **FR-103** Log terpusat (2000 baris memori + file harian) dengan halaman Log, filter, ekspor.
- **FR-104** Rilis Windows menyertakan runtime Visual C++ 2015–2022: DLL CRT disalin app-local ke folder `Release\` (zip + installer) dan `vc_redist.x64.exe` dipasang diam-diam oleh installer bila runtime belum ada di PC tujuan.

## Non-Functional Requirements

| ID | Kebutuhan |
|---|---|
| NFR-01 | Latensi glass-to-glass < 300 ms di LAN Wi-Fi 5 GHz, transport UDP |
| NFR-02 | Profil default 720p30 ~1.5 Mbps; high 1080p30 ~3.5 Mbps; low 480p20 ~0.6 Mbps |
| NFR-03 | 9 stream simultan di PC i5 gen 8+ dengan GPU terintegrasi, tiap stream ≤ 720p saat grid 3×3 |
| NFR-04 | Reconnect otomatis WebSocket < 5 s; pemulihan stream & slot otomatis setelah reconnect |
| NFR-05 | Perubahan Take tampil di Program < 100 ms (cut), fade 300 ms |
| NFR-06 | Server tetap responsif saat satu perangkat gagal (isolasi error per device) |
| NFR-07 | Budget bitrate total default 25 Mbps, dapat dikonfigurasi |
| NFR-08 | UI tabel Perangkat update 1 s tanpa flicker |
| NFR-09 | Semua konfigurasi persisten di file JSON (app support dir) |

## Batasan Platform

- Android minSdk 24 (default Flutter 3.47, diputuskan 10 Nov 2026; sebelumnya 23); share layar membutuhkan Android 10+ dan foreground service tipe `mediaProjection` (Android 14+ wajib).
- Audio sistem Android saat share layar tidak didukung `flutter_webrtc` secara stabil → hanya audio mikrofon yang bisa ikut pada share layar/kamera.
- macOS dipakai untuk pengujian; acrylic tidak tersedia → fallback solid. Wallpaper hanya simulasi.
- Windows membutuhkan Visual Studio Build Tools (Desktop C++) untuk build lokal; firewall harus mengizinkan TCP 45678-45697 dan UDP.
- Emulator Android tidak menerima mDNS dari host → gunakan IP manual `10.0.2.2:45678`.
- YouTube hanya lewat embed resmi (webview); tidak ada download/ekstraksi stream.

## Di Luar Scope v1

- Perekaman Program ke file.
- Streaming keluar (RTMP/HLS) ke internet.
- Audio sistem Android saat share layar.
- Chat/komentar antar perangkat.
- Multi-server / failover.
- Klien iOS dan web.
- Enkripsi end-to-end tambahan di luar DTLS-SRTP bawaan WebRTC.
- Manajemen pengguna/akun; otorisasi hanya PIN + role per sesi.
