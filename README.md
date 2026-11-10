# Network Sharing Video Center (NSVC)

Aplikasi Flutter dua bagian untuk menampilkan layar, kamera, mikrofon, file, dan
YouTube dari banyak HP Android ke satu PC lewat Wi-Fi lokal. PC (`media_server`)
memilih HP mana yang tampil atau menggabungkan beberapa HP dalam satu layout,
lalu mengirim hasilnya ke TV atau monitor. HP (`media_remote`) menjadi sumber
konten, dan HP yang diberi peran operator juga bisa mengatur Stage.

```
 HP Android (media_remote) ─┐
 HP Android (media_remote) ─┼── Wi-Fi LAN ──> PC server (media_server) ──HDMI──> TV / monitor
 HP Android (media_remote) ─┘   WS :45678          Preview → TAKE → Program
                                WebRTC media
```

- `media_server`: Windows (target rilis), dikembangkan di macOS.
- `media_remote`: Android 7.0+ (minSdk 24 dari default Flutter; share layar butuh Android 10+).

> Status: semua fitur di bawah sudah ditulis dan lulus `flutter analyze` +
> `flutter test`, tetapi **uji di perangkat asli belum dijalankan**. Lihat
> [Status](#status).

## Fitur

**Sumber dari HP**

- Share layar (foreground service `mediaProjection`), kamera depan/belakang
  (ganti kamera tanpa renegosiasi), dan mikrofon lewat WebRTC.
- Kirim file dari galeri atau berkas lain (mp4, mkv, mov, jpg, jpeg, png, webp,
  mp3; maks 2 GB) dengan progress bar. File diputar di slot lewat `media_kit`;
  mp3 tampil sebagai ikon musik.
- YouTube: tempel tautan (watch, youtu.be, shorts, embed), diputar di PC lewat
  **player embed resmi** (IFrame API di `webview_windows`), maks 2 aktif.
  Ini satu-satunya fitur yang butuh internet di PC. Hanya berjalan di Windows;
  di macOS slot YouTube hanya menampilkan keterangan.
- **Minta Tampil** (`show_request`) untuk semua jenis sumber: live, file, dan
  YouTube. Permintaan masuk antrean di halaman Stage; operator menyetujui atau
  menolak (atau auto-approve). Tanpa jawaban 60 detik dianggap ditolak.
- Banner status di HP: STANDBY / PREVIEW / ON AIR.
- Audio sistem Android **tidak** ikut saat share layar (keterbatasan
  `flutter_webrtc`); yang dikirim hanya mikrofon.

**Server**

- Halaman: Beranda, Perangkat, Konten, Stage, Jaringan, Pengaturan, Log.
- Stage dengan dua bus, **Preview** dan **Program**. Tombol **TAKE** (atau
  **Spasi**) dengan transisi Cut atau Fade 300 ms.
- 7 layout: single, side-by-side, grid2x2, grid3x3, pip-1, pip-3,
  spotlight-filmstrip. Slot memakai rect relatif, isi slot diseret dari daftar
  sumber.
- Scene preset: di halaman Stage **1–9** memanggil scene ke Preview,
  **Shift+1–9** langsung ke Program, **Ctrl/Cmd+S** menyimpan isi Preview
  sebagai scene baru, **F11** menyalakan/mematikan output fullscreen. Scene disimpan per `deviceId`, jadi tetap cocok setelah HP
  reconnect. State Stage dan scene dipulihkan saat server dibuka ulang.
- Sumber putus → slot menampilkan "Sinyal hilang", lalu dikosongkan setelah
  ±10 detik.
- Audio mixer: master volume, volume 0–150% dan mute per sumber, mode "ikut
  slot utama" atau "campur semua ON AIR".
- Output Program fullscreen ke monitor pilihan (jendela yang sama dipindah ke
  monitor itu; keluar dengan tombol keluar atau **Esc**).
- Perangkat: tabel realtime (ping, transport, bitrate), panel detail dengan
  sparkline ping, aksi kick / block / rename / jadikan operator.
- Kontrol studio dari HP operator: TAKE, Cut/Fade, layout, isi slot, scene,
  master volume.
- Mode transport: Auto, UDP only, TCP only, Relay only. Transport aktif dibaca
  dari `getStats()` dan ditampilkan per perangkat.
- Manajemen kualitas: anggaran bitrate total (default 25 Mbps) dibagi menurut
  posisi di Stage. HP di slot utama mendapat kualitas tinggi, slot kecil dan
  yang tidak tampil diturunkan lewat `quality_request` (`setParameters`).
  Adaptasi otomatis saat paket hilang tinggi.
- Reconnect otomatis (backoff 1/2/5/10 s) dan ICE restart; slot tetap terisi
  setelah HP tersambung lagi.
- Halaman Log: filter level/sumber/HP, cari, salin, ekspor `.txt`. PIN dan
  token disamarkan.
- Ganti wallpaper Windows dari gambar yang diupload (perintah operator,
  `SystemParametersInfoW`). Di macOS hanya simulasi (ditulis ke log).

Belum ada: perekaman, streaming ke
internet, klien iOS/web.

## Quick start (pengguna)

### 1. Pasang server di PC Windows

- Pakai installer `NSVC-Server-Setup-<versi>.exe` (lihat
  [`installer/README.md`](installer/README.md)) atau ekstrak zip build Windows
  dari GitHub Actions lalu jalankan `media_server.exe`.
- Installer menambahkan aturan firewall (TCP 45678-45697, UDP 5353, dan aturan program
  untuk media WebRTC). Kalau memakai zip, izinkan saat Windows Firewall
  bertanya, untuk jaringan **Private**.
- YouTube butuh WebView2 Runtime (sudah ada di Windows 10 20H2+ dan Windows 11)
  dan koneksi internet di PC.
- Catat **PIN pairing** dan alamat IP server di kartu PIN pada sidebar (juga
  tampil besar di Beranda, PIN bisa dibuat ulang).

### 2. Pasang aplikasi di HP

- Pasang APK `media_remote` (dari artefak CI atau rilis).
- Sambungkan HP ke Wi-Fi yang sama dengan PC. **Matikan data seluler**, atau
  pilih "Tetap terhubung" saat Android memberi tahu Wi-Fi tidak punya internet.
  Tanpa ini Android bisa mengalihkan lalu lintas ke data seluler.

### 3. Sambungkan

1. Buka aplikasi. Server di LAN muncul otomatis lewat mDNS
   (`_mediaserver._tcp`). Kalau hanya ada satu server dan pernah dipairing,
   aplikasi tersambung otomatis.
2. Kalau server tidak muncul, tekan **Pindai QR dari server** lalu arahkan
   kamera ke QR dari tombol **Tampilkan QR** di kartu PIN sidebar server (QR
   berisi IP, port, dan PIN, jadi langsung tersambung). Atau pakai **input
   alamat manual** `IP:45678` (IP dari Beranda server).
3. Masukkan PIN 4 digit (tidak perlu bila lewat QR).
4. Di Home, pilih **Share Screen**, **Share Kamera**, **Mikrofon**,
   **Kirim File**, atau **YouTube**, lalu tekan **Minta Tampil**. Operator
   menyetujui di halaman Stage, sumber masuk Preview, lalu TAKE ke Program.

### 4. HP sebagai operator

Di server, halaman **Perangkat** → pilih HP → **Jadikan operator**. Menu
**Kontrol Studio** lalu muncul di HP itu. Hak operator hanya bisa diberikan dari
server.

## Jaringan & troubleshooting

- Di satu LAN, aplikasi berjalan penuh **tanpa internet, tanpa STUN, dan tanpa
  TURN** (koneksi host langsung). Satu-satunya pengecualian adalah YouTube.
- Port: HTTP + WebSocket `/ws` di **TCP 45678**, mDNS di **UDP 5353**, media
  WebRTC lewat port UDP dinamis.

| Gejala                                | Penyebab umum                                                                   | Solusi                                                                                 |
| ------------------------------------- | ------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------- |
| Server tidak muncul di daftar         | Router dengan AP/Client Isolation, firewall memblokir UDP 5353, atau Wi-Fi tamu | Input alamat manual `IP:45678`; matikan isolation; izinkan firewall                  |
| Tersambung tapi video tidak tampil    | Firewall memblokir UDP untuk `media_server.exe`, atau isolation               | Izinkan aplikasi di firewall (installer sudah melakukannya); coba mode TCP only + TURN |
| HP sering putus / ke data seluler     | Wi-Fi tanpa internet                                                            | Matikan data seluler atau pilih "Tetap terhubung"                                      |
| Emulator Android tidak melihat server | Emulator tidak menerima mDNS dari host                                          | Input manual `10.0.2.2:45678`                                                        |
| PIN ditolak terus                     | Salah 5×                                                                       | Tunggu lockout 5 menit                                                                 |
| Relay only gagal                      | TURN belum dipasang                                                             | Pasang coturn, lihat di bawah                                                          |

Mode transport (halaman **Jaringan**, lalu **Terapkan ke perangkat aktif**):

| Mode           | Kapan dipakai                               | Butuh TURN                              |
| -------------- | ------------------------------------------- | --------------------------------------- |
| Auto (default) | Hampir selalu; UDP dulu, TCP/relay cadangan | Tidak                                   |
| UDP only       | LAN bersih, latensi terendah                | Tidak                                   |
| TCP only       | Firewall memblokir UDP                      | Ya (TURN `?transport=tcp`) agar andal |
| Relay only     | Uji TURN atau NAT ketat                     | Ya                                      |

TURN bersifat opsional. Konfigurasi coturn siap pakai (port 3478, relay
49160–49200) ada di [`infra/coturn/`](infra/coturn/README.md). Detail mode
transport: [`docs/07-transport-modes.md`](docs/07-transport-modes.md).

## Developer

### Kebutuhan

- Flutter **3.47.6** stable, Dart **3.13.5**.
- Android SDK (dipakai SDK 37) untuk `media_remote`; HP Android asli untuk uji
  share layar dan mDNS.
- Windows: Visual Studio 2022 Build Tools dengan workload *Desktop development
  with C++* untuk build `media_server` lokal. Rilis Windows dibangun di GitHub
  Actions.
- macOS (dev server): **Xcode penuh**, bukan hanya Command Line Tools. Catatan:
  build macOS **belum terverifikasi** di mesin penulis karena Xcode belum
  terpasang; sejauh ini verifikasi hanya lewat `flutter analyze` dan
  `flutter test`. Izin Local Network dan entitlement jaringan sudah ada di
  `media_server/macos/Runner/`.

### Perintah

```bash
# media_server
cd media_server
flutter pub get
flutter analyze
flutter test
flutter run -d macos              # dev di Mac
flutter build windows --release   # di Windows / CI

# media_remote
cd media_remote
flutter pub get
flutter analyze
flutter test
flutter devices                   # cari device-id
flutter run -d <device-id>        # HP Android asli
flutter build apk --release
```

### Struktur

```
.
├── media_server/          # Flutter desktop (Windows/macOS)
│   └── lib/
│       ├── core/          # protocol, logger, config, network (shelf HTTP/WS)
│       ├── features/      # pairing, devices, webrtc, stage, audio, content,
│       │                  # upload, player, youtube, wallpaper, network, output, discovery
│       └── ui/            # shell, pages, widgets (fluent_ui)
├── media_remote/          # Flutter Android
│   └── lib/
│       ├── core/          # protocol, logger, config
│       ├── features/      # discovery, signaling, webrtc, screen, stage, upload, youtube
│       └── ui/            # screens, widgets
├── docs/                  # spesifikasi (sumber kebenaran)
├── infra/coturn/          # TURN opsional
├── installer/             # Inno Setup (media_server.iss)
├── tools/                 # perf_snapshot.ps1/.sh, create_android_keystore.sh
├── .github/workflows/     # build.yml
└── TODO.md                # progres & catatan
```

Logika (protokol, registry, stage, quality) dipisah dari widget dan diuji tanpa
UI. Semua state memakai Riverpod.

### File yang wajib identik di kedua app

File ini ada di `media_server/lib/` dan `media_remote/lib/` dan **harus sama
persis**. Ubah keduanya dalam satu perubahan:

- `core/protocol/protocol.dart` (semua pesan WebSocket; perubahan juga harus
  masuk `docs/03-protocol.md`)
- `features/webrtc/ice_filter.dart`
- `features/webrtc/rtc_stats.dart`
- `features/webrtc/sdp_utils.dart`
- `core/logger/log_redactor.dart`

Cek cepat:

```bash
for f in core/protocol/protocol.dart features/webrtc/ice_filter.dart \
         features/webrtc/rtc_stats.dart features/webrtc/sdp_utils.dart \
         core/logger/log_redactor.dart; do
  diff -q media_server/lib/$f media_remote/lib/$f
done
```

### Dokumen

| No | Dokumen                                                                |
| -- | ---------------------------------------------------------------------- |
| 01 | [Requirement &amp; scope](docs/01-requirements.md)                      |
| 02 | [Arsitektur &amp; diagram](docs/02-architecture.md)                     |
| 03 | [Protokol WebSocket](docs/03-protocol.md)                               |
| 04 | [Struktur kode](docs/04-code-structure.md)                              |
| 05 | [Konfigurasi platform &amp; permission](docs/05-platform-config.md)     |
| 06 | [Streaming &amp; kualitas](docs/06-streaming-quality.md)                |
| 07 | [Mode transport](docs/07-transport-modes.md)                            |
| 08 | [Desain Stage](docs/08-stage-design.md)                                 |
| 09 | [Desain UI](docs/09-ui-design.md)                                       |
| 10 | [Rencana pengujian](docs/10-testing.md)                                 |
| 11 | [Roadmap](docs/11-roadmap.md)                                           |
| 12 | [Checklist uji manual &amp; performa](docs/12-manual-test-checklist.md) |

### Alur kerja

Proyek dibangun bertahap dari dua daftar prompt di `.claude/plans/`:
`PLAN.md` (P1–P11, menghasilkan `docs/`) dan `BUILD.md` (B0.1–B12.4, kode).
Satu prompt per sesi, sesuai urutan. Dokumen `docs/` adalah sumber kebenaran;
kalau keputusan berubah, perbarui dokumennya di perubahan yang sama. Aturan
lengkap ada di [`CLAUDE.md`](CLAUDE.md).

## Rilis

- **Android signing:** buat keystore dengan `tools/create_android_keystore.sh`,
  lalu salin `media_remote/android/key.properties.example` menjadi
  `key.properties` dan isi. Keystore dan `key.properties` jangan di-commit.
  Kalau `key.properties` tidak ada, build release memakai debug signing (cukup
  untuk uji, bukan untuk distribusi).
- **CI:** `.github/workflows/build.yml` menjalankan analyze + test untuk kedua
  app, membangun zip Windows dan installer, serta APK Android. Push tag `v*`
  membuat GitHub Release dengan artefak tersebut.
- **Installer Windows:** `installer/media_server.iss` (Inno Setup) menghasilkan
  `installer/Output/NSVC-Server-Setup-<versi>.exe`, menambahkan aturan firewall
  saat pasang dan menghapusnya saat uninstall. Detail di
  [`installer/README.md`](installer/README.md).

## Keamanan

- Pairing dengan **PIN 4 digit**, lalu server memberi `sessionToken`. Token
  dipakai sebagai `Authorization: Bearer` untuk HTTP (upload, daftar file).
- PIN salah 5× dari alamat yang sama → lockout 5 menit. Perangkat yang diblokir
  ditolak tanpa pemeriksaan PIN.
- Peran `source` (default) dan `operator`. Hanya server yang memberi hak
  operator; perintah stage/kontrol/wallpaper dari `source` ditolak
  (`FORBIDDEN`). HP tidak bisa meminta stream HP lain.
- Upload: whitelist ekstensi, maks 2 GB (413 bila lebih), path dan karakter
  khusus dibuang dari nama file, file disimpan dengan nama uuid di folder
  `uploads/`. Hapus file hanya untuk operator.
- PIN, token, password, dan kredensial TURN disamarkan `***` sebelum masuk log
  atau file log. Isi stream tidak pernah disimpan.
- YouTube hanya lewat player embed resmi. Tidak ada unduh atau ekstraksi stream.
- Server LAN memakai HTTP/WS tanpa TLS; media WebRTC tetap terenkripsi
  DTLS-SRTP. Gunakan di jaringan yang dipercaya.

## Status

Progres lengkap, penyimpangan dari rencana, dan catatan ada di
[`TODO.md`](TODO.md). Server: 148 test, remote: 58 test, semua lulus; `flutter analyze` bersih di kedua app.

Belum diverifikasi di perangkat asli:

- Aplikasi server belum pernah dijalankan (Xcode belum terpasang di mesin dev,
  dan Windows hanya lewat CI). Tampilan UI, pemutar file `media_kit`, dan
  webview YouTube belum dicoba.
- Remote belum diuji di HP Android asli: share layar + foreground service,
  Minta Tampil untuk tiap jenis sumber, kontrol studio operator, start/stop
  berulang.
- `getStats` dan `setParameters` sungguhan (transport, statistik, kualitas)
  hanya diuji dengan unit test.
- Reconnect, ICE restart, dan putus-sambung Wi-Fi hanya diuji lewat mesin
  status murni.
- Wallpaper Windows (FFI) belum dicoba di Windows asli; hanya jalur simulasi.
- coturn (`infra/coturn`) belum dijalankan.
- Uji manual dan performa ([`docs/12-manual-test-checklist.md`](docs/12-manual-test-checklist.md))
  belum dijalankan, jadi **batas jumlah stream belum ditetapkan**. Default
  `maxStreams` 9 hanya target, bukan angka yang sudah teruji.

Keputusan terbuka (lihat `TODO.md`): token saat ini diperiksa per koneksi
WebSocket (sesuai `docs/03-protocol.md`), bukan di setiap pesan seperti di
`CLAUDE.md`; dependensi `desktop_multi_window` sudah dihapus.
