
# Network Sharing Video Center

Aplikasi Flutter dua bagian untuk berbagi layar, video, audio, kamera, dan YouTube dari banyak HP Android ke satu PC (server) lewat jaringan lokal. Server memilih HP mana yang tampil, atau menggabungkan beberapa HP dalam satu layar, lalu mengirimnya ke TV atau monitor.

- `media_server`: Windows (dikembangkan dan diuji di macOS). Menjalankan signaling, dashboard, dan stage.
- `media_remote`: Android. **Since v2**: satu HP bisa menyambung ke banyak PC sekaligus; stream yang sama dikirim ke semua PC.
- `shared` (paket `nsvc_shared`): kode bersama (protokol, ice_filter, rtc_stats, sdp_utils, log_redactor, pairing_qr). **Protokol ada satu tempat saja**; kedua app mengimpor dari sini.
- Lokasi proyek: `/Users/dandiramdani/Projects/network-sharing-video-center`

## Cara kerja di proyek ini

Pekerjaan dibagi dua tahap, dan kedua daftar prompt-nya ada di repo:

1. **PLAN.md** (P1 sampai P11): hasilnya disimpan ke `docs/01-requirements.md` sampai `docs/11-roadmap.md`.
2. **BUILD.md** (B0.1 sampai B12.4): membangun kode sesuai urutan.

Aturan kerja:

- Kerjakan **satu prompt per sesi**, sesuai urutan. Jangan melompat ke prompt berikutnya tanpa diminta.
- Sebelum menulis kode, baca dokumen `docs/` yang relevan. Dokumen itu adalah sumber kebenaran untuk struktur folder, protokol, dan keputusan arsitektur.
- Kalau kode dan dokumen berbeda, tanyakan mana yang benar. Jangan diam-diam mengubah salah satunya.
- Kalau sebuah keputusan berubah, perbarui dokumen di `docs/` pada perubahan yang sama.
- Selesaikan satu langkah sampai bisa dijalankan sebelum mulai langkah berikutnya.

## Stack

- **Umum:** Flutter/Dart, Riverpod, `flutter_webrtc` (satu PeerConnection per perangkat).
- **Server:** `shelf`, `shelf_router`, `shelf_web_socket`, `shelf_multipart`, `nsd`, `media_kit`, `window_manager`, `screen_retriever`, `fluent_ui`, `flutter_acrylic`, `webview_windows`, `ffi` (wallpaper Windows), `qr_flutter` (QR pairing cadangan mDNS).
- **Remote:** `web_socket_channel`, `dio`, `file_picker`, `permission_handler`, `device_info_plus`, `shared_preferences`, `sqflite` + `path` (daftar PC tersimpan, v2), `nsd`, `mobile_scanner` (pindai QR pairing saat mDNS gagal), `wakelock_plus` (layar tetap hidup saat share, v2).
- **Jaringan:** HTTP dan WebSocket `/ws` di port **45678** (`kDefaultPort`). mDNS `_mediaserver._tcp`. TURN (coturn) port 3478 dengan relay 49160 sampai 49200, opsional.

**Port:** jangan memakai port umum (8080, 8000, 3000, 5000) karena rawan bentrok dengan aplikasi lain di PC yang sama. Default `45678` dipilih di rentang 32768–49151: di bawah rentang ephemeral Windows/macOS (49152–65535) sehingga tidak direbut OS, dan di luar rentang relay TURN. Port bisa diubah user di Pengaturan. Bila port terpakai, `ServerService` otomatis memakai port bebas berikutnya (sampai 20 port) dan **port yang benar-benar dipakai** itulah yang diumumkan lewat mDNS, QR, dan sidebar — jangan pernah memakai `cfg.port` untuk menampilkan atau mengumumkan alamat.

## Perintah umum

```bash
flutter pub get                      # di tiap app
flutter analyze                      # harus bersih sebelum selesai
flutter test                         # unit test
flutter run -d macos                 # media_server saat dev di Mac
flutter run -d <device-id>           # media_remote di HP Android asli
flutter build windows --release      # build server (dijalankan di GitHub Actions)
flutter build apk --release          # build remote
```

Emulator Android tidak bisa melihat mDNS di LAN. Pakai input alamat manual `10.0.2.2:45678`.

## Aturan arsitektur

**Protokol**

- Semua pesan WebSocket didefinisikan **sekali** di paket `shared/` (`nsvc_shared`). Kedua app mengimpor file yang sama. Jangan menulis ulang tipe pesan di salah satu sisi.
- File di `media_server/.../protocol.dart` dan `media_remote/.../protocol.dart` sekarang hanya berisi `export 'package:nsvc_shared/...'` sebagai shim kompatibilitas; kode baru harus langsung mengimpor `package:nsvc_shared/nsvc_shared.dart`.
- Menambah atau mengubah tipe pesan berarti memperbarui `shared/lib/src/protocol.dart`, `docs/03-protocol.md`, dan test di kedua sisi pada perubahan yang sama.
- Pesan `offer`, `answer`, `ice` selalu membawa `streamId`, karena satu perangkat bisa mengirim lebih dari satu stream.

**WebRTC**

- Satu `RTCPeerConnection` per perangkat di sisi server, dikelola `PeerManager` (peta `deviceId` ke PC). Tutup dan bersihkan PC saat perangkat putus.
- **Since v2 (remote)**: satu `RTCPeerConnection` per **PC tujuan**, dikelola `PeerSessionManager` (peta `serverId` ke `PeerSession`). Satu `MediaStream` lokal di-`addTrack` ke semua PC — libwebrtc yang menangani encode per-PC di native layer. **Jangan** membuat `MediaStream` terpisah per PC.
- `SignalingClient` dan `RtcSender` hanya **wrapper backward-compat** di atas `ConnectionManager` dan `PeerSessionManager`. Kode baru harus memakai `ConnectionManager` / `PeerSessionManager` langsung.
- Mode transportasi: Auto (UDP dulu, TCP sebagai cadangan), UDP only, TCP only (saring kandidat ICE berdasarkan `protocol`), dan Relay only (`iceTransportPolicy: 'relay'`). Transport aktif dibaca dari candidate-pair `getStats()`, bukan dari konfigurasi.
- TURN **opsional**. Di satu LAN, aplikasi harus jalan penuh tanpa TURN, tanpa STUN, dan tanpa internet. Jangan membuat fitur apa pun yang bergantung pada server eksternal.
- Kualitas diatur server lewat `quality_request` dalam batas anggaran bitrate, memakai `setParameters`. HP di slot utama mendapat kualitas tinggi, HP di slot kecil atau tidak tampil diturunkan.
- Resolusi capture diatur remote lewat `resolution_request` / `applyConstraints`. Preset `auto` menurunkan resolusi mengikuti **jumlah PC tujuan** (lihat `adaptiveWidth`/`adaptiveHeight`).

**Multi-PC (v2)**

- `ConnectionManager` (remote) mengelola banyak `ServerConnection`; `PeerSessionManager` mengelola banyak `PeerSession`. Keduanya bereaksi terhadap `ConnectionManagerState` — server yang baru terhubung langsung menerima stream yang sedang aktif.
- `serverId` = `host:port`. Semua map state memakai key itu.
- Sesi talkback terpisah dari sesi stream: `talkback_receiver.dart` (remote) dan `talkback_sender.dart` (server), pesan `talkback_offer`/`answer`/`ice`.
- `server_info` dikirim server tepat setelah `hello_ack` (OS + nama host). `window_command` hanya boleh datang dari role `operator`.

**Stage (compositor)**

- Layout: single, side-by-side, grid2x2, grid3x3, pip-1, pip-3, spotlight-filmstrip. Slot memakai rect relatif (0..1), bukan piksel.
- Ada dua layar logis, **Preview** dan **Program**. Tombol TAKE memindahkan Preview ke Program (cut atau fade).
- **Auto-show (v2):** saat HP mulai share, sumber **langsung** ditaruh di Program dan output PC **otomatis fullscreen** — tanpa operator menekan apa pun. Layout dipilih otomatis sesuai jumlah sumber video (`StageController.autoShowSources` / `autoLayoutFor`: 1→single, 2→side_by_side, 3–4→grid2x2, 5+→grid3x3). Dipicu di `StageSync.onSourceAdded`/`onSourceLost`. Output fullscreen bisa di-Esc / diperkecil (`OutputManager.disable`). Saat sumber video terakhir hilang, output keluar fullscreen otomatis.
- `StageController` adalah satu-satunya pemilik state stage. UI hanya membaca dan mengirim perintah.
- Renderer dipakai bersama lewat pool: satu stream yang tampil di dua tempat tidak boleh dirender dua kali.
- Batas keras jumlah stream yang didekode sekaligus ditentukan oleh uji performa di B11.3. Jangan menjanjikan angka tanpa uji itu.

**State dan UI**

- Riverpod untuk semua state. Tidak ada state global lewat singleton atau variabel statis.
- Riverpod 3.x **tidak punya `StateProvider`** lagi. Pakai `NotifierProvider` / `AsyncNotifierProvider`.
- Server memakai `fluent_ui` dengan tema gelap (`#202020` / `#2B2B2B` / `#3A3A3A`, aksen `#0078D4`), sidebar akrilik di Windows 10 atau mica di Windows 11, dan title bar kustom. Pakai widget bersama (StatCard, PingBadge, TransportChip, DeviceAvatar, OnAirBadge, LiveBadge, VuMeter, Sparkline) sebelum membuat widget baru.
- Logika (protokol, registry, stage, quality) dipisah dari widget supaya bisa diuji tanpa UI.
- **Remote (v2)**: layar utama = `DashboardScreen` (menggantikan `HomeScreen`). `DiscoveryScreen` untuk mencari/menyambung PC, `ServerListSheet` untuk daftar PC yang tersambung. Back diblokir (`PopScope`) selama share.
- **Remote (v2)**: daftar PC tersimpan disimpan di SQLite (`saved_servers`), bukan SharedPreferences. `session_migration.dart` memindahkan data v1 sekali saja saat startup.

## Keamanan dan batasan konten

- Pairing memakai **PIN 4 digit**, lalu `sessionToken`. Setiap pesan setelah `hello_ack` wajib membawa token yang valid. Pesan dari perangkat tanpa token ditolak.
- Peran: `source` (membagikan konten) dan `operator` (boleh mengatur stage). Hak operator hanya diberikan oleh server.
- Batasi percobaan PIN yang salah per perangkat. Jangan menulis PIN atau token ke log.
- Upload file: validasi tipe dan ukuran, buang path dari nama file, simpan di folder khusus.
- **YouTube hanya lewat player embed resmi** (IFrame API di `webview_windows`). Jangan membuat kode yang mengekstrak atau mengunduh stream YouTube.
- Mengganti wallpaper memakai `SystemParametersInfoW` lewat FFI di Windows. Di macOS hanya simulasi (tulis log), jangan mengubah wallpaper pengguna saat dev.

## Catatan platform

- **Android 14+:** screen capture butuh foreground service bertipe `mediaProjection`. Deklarasikan di manifest, dan mulai service sebelum memanggil capture.
- **Foreground service untuk SEMUA mode share (v2):** `ScreenCaptureService.kt` (dipakai lewat `MediaForegroundService` Dart) dinyalakan untuk **layar, kamera, dan mic** dengan `foregroundServiceType` sesuai mode (`mediaProjection`/`camera`/`microphone`). Tanpa ini, Android men-suspend proses saat app masuk background → WebSocket + WebRTC putus. Jadi share **tetap jalan saat layar mati / app di background** untuk semua mode. Saat `detached`, koneksi **tidak** diputus bila sedang share (dibiarkan hidup oleh foreground service).
- **Audio sistem di Android terbatas.** Jangan berasumsi bisa menangkap audio dari semua aplikasi. Tampilkan keterbatasan itu di UI.
- **mDNS:** server mengumumkan layanan, HP mencarinya. Siapkan cadangan kalau mDNS gagal: input IP manual dan scan QR (berisi IP, port, PIN). Router dengan AP/Client Isolation, atau firewall yang memblokir UDP 5353, membuat discovery gagal.
- **Android dan Wi-Fi tanpa internet:** Android bisa mengalihkan lalu lintas ke data seluler. Dokumentasikan agar pengguna mematikan data seluler atau memilih "Tetap terhubung".
- **Windows:** installer (Inno Setup) menambahkan aturan firewall untuk port 45678 dan UDP 5353.
- **macOS saat dev:** beri izin Local Network dan entitlement jaringan di `macos/Runner/*.entitlements`.

## Gaya kode

- Dart sesuai `flutter_lints`. `flutter analyze` harus bersih.
- Nama file `snake_case.dart`, satu kelas publik utama per file.
- Pesan commit dan komentar kode: bahasa Indonesia atau Inggris, tapi konsisten dalam satu file. Nama identifier selalu bahasa Inggris.
- Jangan menambahkan dependensi baru tanpa alasan. Kalau perlu, sebutkan alasannya dan perbarui bagian Stack di file ini.
- Tangani error jaringan secara eksplisit (putus, timeout, ICE gagal). Jangan menelan exception diam-diam. Tulis ke halaman Log dan beri pesan yang bisa dipahami pengguna.

## Pengujian

- Unit test: serialisasi protokol, `DeviceRegistry`, `StageController` (layout, TAKE, restore slot setelah reconnect), `QualityManager`, validasi PIN dan token.
- Uji manual dan performa di B11.3: banyak HP sekaligus, putus-sambung Wi-Fi, mode TCP/UDP/relay, jaringan tanpa internet.
- Fitur dianggap selesai kalau: `flutter analyze` bersih, tes relevan lulus, dan sudah dicoba berjalan (bukan hanya dikompilasi).

## Yang tidak boleh dilakukan

- Jangan mengubah `protocol.dart` di satu sisi saja.
- Jangan menambah ketergantungan ke internet atau layanan cloud.
- Jangan menyimpan atau mencatat PIN, token, atau isi stream.
- Jangan merender stream yang sama dua kali.
- Jangan mengerjakan beberapa prompt BUILD sekaligus.
- Jangan menyatakan "selesai" tanpa menjalankan aplikasinya.

## Saat melapor

Akhiri tiap pekerjaan dengan singkat: apa yang berubah, file yang disentuh, cara mencobanya, dan hal yang belum teruji. Kalau ada risiko atau keputusan yang butuh jawaban saya, tulis di bagian terpisah di akhir.
