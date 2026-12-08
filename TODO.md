# TODO.md — Progres Network Sharing Video Center

Catatan progres eksekusi `.claude/plans/PLAN.md` (P1–P11) dan `.claude/plans/BUILD.md` (B0–B12).
Diperbarui setiap tahap selesai/gagal. Jika sesi terputus, lanjutkan dari item `[ ]` pertama.

Legenda: `[x]` selesai · `[~]` sebagian · `[ ]` belum · `[!]` gagal/diblokir (lihat catatan)

## Keputusan

- Org/bundle id **dipertahankan**: `org.mediaremote.media_remote` (Android) dan `org.mediaserver.mediaServer` (macOS). Tidak ada `flutter create` ulang; B0.1 hanya menambah dependency + struktur folder.
- Target uji utama di sesi ini: macOS (`flutter run -d macos`). Windows hanya bisa dicek lewat CI.
- Dokumen docs/ ditulis ringkas-praktis (bukan prosa panjang) agar cukup sebagai spesifikasi build.

## Fase Docs (PLAN.md P1–P11)

- [X] P1 `docs/01-requirements.md`
- [X] P2 `docs/02-architecture.md`
- [X] P3 `docs/03-protocol.md`
- [X] P4 `docs/04-code-structure.md`
- [X] P5 `docs/05-platform-config.md`
- [X] P6 `docs/06-streaming-quality.md`
- [X] P7 `docs/07-transport-modes.md`
- [X] P8 `docs/08-stage-design.md`
- [X] P9 `docs/09-ui-design.md`
- [X] P10 `docs/10-testing.md`
- [X] P11 `docs/11-roadmap.md`

## Fase Build (BUILD.md)

### Fase 0 — Setup

- [X] B0.1 dependency kedua app (struktur `lib/` dibuat bertahap per fitur)
- [X] B0.2 konfigurasi native (AndroidManifest, minSdk 23, MainActivity MethodChannel `nsvc/screen`, `ScreenCaptureService.kt`, entitlements, Info.plist). Podfile macOS belum ada (dibuat saat build pertama).
- [X] B0.3 `protocol.dart` identik di kedua app + `test/protocol_test.dart` (20 test lulus)

### Fase 1 — Server UI shell

- [X] B1.1 FluentApp + NavigationView + acrylic/mica/solid + title bar (`window_manager/legacy.dart`), ConfigStore JSON, halaman Pengaturan (aksen, nama, opsi Stage). `flutter analyze` bersih. **Belum diuji visual** (Xcode).
- [X] B1.2 widget reusable: StatCard, HoverCard, PingBadge, TransportChip, OnAirBadge, LiveBadge, RoleBadge, DeviceAvatar, SectionHeader, EmptyState, VuMeter, Sparkline + halaman Demo

### Fase 2 — Server jaringan & perangkat

- [X] B2.1 HTTP+WS server (`ServerService` shelf, `/health`, `/ws`, `routeInstallers` untuk fitur lain), `AppLogger` (ring 2000 + file harian), `ServerRuntime` bootstrap
- [X] B2.2 mDNS broadcaster (`nsd`, `_mediaserver._tcp`, TXT ver/name) — status di Beranda
- [X] B2.3 pairing PIN & role: `SignalingHub` (hello→hello_ack, lockout 5×/5 menit per IP, blokir, rememberPairing 24 jam, operatorOnly types → FORBIDDEN, ganti koneksi duplikat). Test integrasi WS nyata: `test/signaling_hub_test.dart` (11 test)
- [X] B2.4 `DeviceRegistry` ping 2 s, moving avg 5, riwayat 30 sampel, offline 3 ping, kick/block/rename/setRole. `test/device_registry_test.dart` (9 test)
- [X] B2.5 halaman Perangkat (tabel `select` per baris + panel detail sparkline + aksi). Tombol Program/Preview menunggu `deviceStageActionsProvider` (Fase 7)
- [X] B2.6 halaman Beranda (StatCard, kartu server + PIN besar + regenerate, mini Program placeholder, aktivitas 5 terakhir)

### Fase 3 — Remote

- [X] B3.1 mDNS scanner + DiscoveryScreen — `mdns_scanner.dart` (`nsd`, `_mediaserver._tcp`, IP lookup v4), `discovered_server.dart` (parse TXT + input manual `IP:port`), `discovery_screen.dart` (daftar server, refresh, input IP manual, auto-connect bila 1 server & pernah pairing). `test/discovery_test.dart` (6 test)
- [X] B3.2 signaling client & pairing — `signaling_client.dart` (WS `ws://IP:8080/ws`, `hello` + `device_info_plus`, simpan token, reconnect backoff 1/2/5/10 s, balas `ping`→`pong` seketika, tangani `kick`/`config_update`/`quality_request`/`stage_state`/`show_response`), `connection_state.dart` (status), `ping_probe.dart` (RTT via `/health`), `session_store.dart` (deviceId/nama/server terakhir/PIN, backend in-memory untuk test). `test/signaling_client_test.dart` (5 test dengan server WS palsu dart:io)
- [X] B3.3 HomeScreen + banner ON AIR — `home_screen.dart` (bar koneksi, banner stage, tombol Share Screen/Kamera/Mic/File/YouTube, "Minta Tampil" via `show_request`, menu "Kontrol Studio" untuk operator), `stage_banner.dart`, `connection_bar.dart`, `studio_screen.dart` (placeholder, perintah penuh di Fase 8). `flutter analyze` bersih, 31 test lulus. **Belum diuji di HP asli** (butuh Android device).

### Fase 4 — WebRTC satu HP

- [X] B4.1 rtc_sender (kamera/mic) — `rtc_sender.dart`: PC dari `config_update`,Permission via `permission_handler`, offer + ICE ke server, `stream_started`/`stream_stop`, `replaceTrack` ganti kamera, preview lokal (`local_preview.dart`)
- [X] B4.2 peer_manager server — `peer_manager.dart`: map deviceId→PC, offer→answer, tukar ICE, `onTrack` → `MediaSource` → `ContentRegistry`; `live_view.dart` + `PooledLiveView`; halaman Stage menampilkan stream live (verifikasi)
- [X] B4.3 stop / ganti sumber — `stream_stop` membersihkan sumber & PC; ganti kamera via `replaceTrack` (tanpa renegosiasi). **Uji 20x start/stop belum dilakukan** (butuh HP asli)
- [X] B4.4 (tambahan) default ICE server STUN eksternal dihapus → LAN-only; STUN/TURN ditambahkan lewat halaman Jaringan (B10.1, selesai)

### Fase 5 — Screen share & multi-HP

- [X] B5.1 screen capture Android — `screen_capture_service.dart` (MethodChannel `nsvc/screen` → foreground service), `RtcSender.startScreen()` (service dulu, lalu `getDisplayMedia`), service dimatikan saat stop
- [X] B5.2 multi-HP — negosiasi di-serialize per perangkat, error terisolasi per perangkat, cleanup saat perangkat putus (PC ditutup, sumber & renderer dilepas), batas `maxStreams` → error `LIMIT_REACHED`, log per perangkat
- [X] B5.3 renderer pool — `renderer_pool.dart` (satu renderer per `viewKey`, batas dari `maxRenderers`, `release` saat widget dibuang)

### Fase 6 — Konten

- [X] B6.1 content registry — `content_registry.dart`: `SharedContent` (live/file/gambar/YouTube), addLive/addFile/addYoutube/markLost/remove, `liveContentProvider`
- [X] B6.2 halaman Konten — `content_page.dart`: filter Semua/Live/File/YouTube, grid kartu, ≤6 preview live (renderer pool), badge ON AIR dari status perangkat. Aksi Program/Preview/Hentikan sudah terhubung ke `StageController` (`stage_actions.dart`)

### Fase 7 — Stage

- [X] B7.1 layout model + StageController + unit test — `layout.dart` (7 layout bawaan, rect relatif 0..1), `stage_state.dart` (Slot/StageBus/StageState, JSON), `stage_controller.dart` (setLayout, assign/clear/swap, fit/mute/label, take, showSingleNow, sendToPreview, autoFill, grace sumber hilang, tick, remapSource). `test/stage_controller_test.dart` (14 test)
- [X] B7.2 StageCanvas — `ui/widgets/stage/stage_canvas.dart`: Stack + Positioned dari rect relatif, urut z, `SlotView` (live → `PooledLiveView`, file/YouTube → placeholder sementara), label chip, DragTarget sourceId, aspect 16:9
- [X] B7.3 halaman Stage — `ui/pages/stage_page.dart`: daftar sumber (draggable) di kiri, kanvas Preview & Program di tengah, tombol TAKE besar, Cut/Fade, pemilih layout per bus, panel kontrol slot (fit/bisukan/kosongkan/tukar), fade 300 ms saat transisi fade
- [X] B7.4 output fullscreen — `features/output/output_manager.dart` + `ui/widgets/stage/output_view.dart`: pindahkan jendela yang sama ke monitor tujuan (`screen_retriever` + `window_manager`), mode output tanpa chrome, tombol keluar + Esc. **Catatan:** `desktop_multi_window` dipakai? **Tidak** — `MediaStream`/renderer WebRTC tidak bisa dipindah antar-engine, jadi output memakai jendela yang sama (lihat catatan)
- [X] B7.5 sinkron stage_state ke HP — `stage_sync.dart`: hitung status on_air/preview/standby per perangkat (fungsi murni `computeDeviceStage`, 6 test), kirim `stage_state` hanya ke perangkat yang status/slot berubah, badge di halaman Perangkat, `stage_persistence.dart` (`stage.json`, debounce 500 ms, dipulihkan saat start)

### Fase 8 — Scene, mixer, show_request

- [X] B8.1 scene preset — `features/stage/scene.dart` (`Scene`, `SceneSlot`, `SceneRegistry`, `SceneStore` `scenes.json` debounce 500 ms), `StageController.recallScene(scene, bus, resolver)` resuelve `deviceId` → `sourceId` supaya aman saat HP reconnect, tombol Hotkey 1–9 di `stage_page.dart` (dialog simpan scene + kolom hotkey), `stage_commands.dart` savory `recallScene`/`saveScene` dari HP operator
- [X] B8.2 audio mixer — `features/audio/audio_mixer.dart` (`AudioMode` main_slot/mix, master, volume + mute per sumber, `effectiveVolume`), diterapkan ke renderer WebRTC lewat `RendererPool.setSourceVolume`; panel `ui/widgets/stage/audio_mixer_panel.dart`
- [X] B8.3 show_request — `features/stage/stage_commands.dart` (`ShowRequest`, `ShowRequestRegistry`, auto-approve kalau `autoApproveShowRequest`, timeout 60 s → tolak, `approve`/`reject` + `showResponse`), baris antrean di `stage_page.dart`
- [X] B8.4 kontrol studio dari HP operator — remote `features/stage/studio_snapshot.dart` + `studio_control.dart` (`stage_command`, `stage_snapshot`), `ui/screens/studio_screen.dart` (TAKE/Cut/Fade, layout, sumber, scene, master volume), snapshot dikirim server tiap perubahan stage (`StageSync.broadcast` → `StageCommandService.broadcastSnapshot`, hanya role operator)

### Fase 9 — File, player, YouTube, wallpaper

- [X] B9.1 upload server — `features/upload/file_store.dart` (whitelist mp4/mkv/mov/jpg/jpeg/png/webp/mp3, maks 2 GB, sanitasi nama: buang path & karakter khusus, nama di disk = uuid+ekstensi, folder `uploads/`), `features/upload/upload_service.dart` (`POST /api/upload` multipart Bearer, `GET /api/files`, `GET /api/files/:id`, `DELETE /api/files/:id` operator → 403 non-operator, 401 tanpa token, 415 ekstensi, 413 terlalu besar, broadcast `file_uploaded`, daftar ke `ContentRegistry` sebagai `file:<id>`). `test/upload_service_test.dart` (14 test, HTTP sungguhan). dev-dep `http` ditambahkan untuk test.
- [X] B9.2 upload remote — remote `features/upload/upload_service.dart` (dio multipart + progress, `UploadQueue`, `RemoteFiles` dari `file_uploaded`), `ui/screens/upload_screen.dart` (file_picker: tombol "Video / foto dari galeri" `FileType.media` + "Pilih berkas lain" ekstensi whitelist), tombol "Kirim File" di Home aktif
- [X] B9.3 player media_kit di slot — `features/player/slot_player.dart` (`SlotPlayerPool`, 1 Player per viewKey, maks 4, release saat widget dibuang), `ui/widgets/stage/file_slot_view.dart` (video → `Video(controller)`, gambar → `Image.file`), dipasang di `StageCanvas`; `MediaKit.ensureInitialized()` di `main.dart`
- [X] B9.4 YouTube embed — `features/youtube/youtube_service.dart` (handler `youtube_open`/`youtube_close`, maks 2 aktif → `LIMIT_REACHED`, validasi videoId), `features/youtube/youtube_player_pool.dart` (webview_windows + HTML IFrame Player API resmi, autoplay mute, satu webview per video — tidak dirender dua kali), `ui/widgets/stage/youtube_slot_view.dart`; remote `features/youtube/youtube_url.dart` (parse watch/youtu.be/shorts/embed, 2 test) + `ui/screens/youtube_screen.dart`, tombol "YouTube" di Home aktif. `webview_windows ^0.4.0` ditambahkan ke pubspec server
- [X] B9.5 wallpaper — `features/wallpaper/wallpaper_service.dart`: handler `wallpaper_set` (operator), Windows `SystemParametersInfoW(SPI_SETDESKWALLPAPER)` via `dart:ffi` (`ffi` jadi dependensi langsung), non-Windows hanya log "[simulasi]". `test/youtube_wallpaper_test.dart` (6 test)
- [X] **B9.6 (permintaan user 10 Nov 2026): semua jenis sumber dari HP bisa diminta tampil, bukan hanya YouTube.** Share screen, kamera, mikrofon (live), video/foto galeri (upload), YouTube.

  - [X] `show_request` diberi field opsional `sourceId` (`file:<id>` / `yt:<videoId>`, maks 80 karakter) — `protocol.dart` (identik di kedua app), `docs/03-protocol.md`, server `stage_commands.dart` (sumber tak dikenal → `show_response {approved:false, reason:"not_found"}`; sumber live tetap disusun dari koneksi pengirim, HP tidak bisa meminta stream HP lain), baris antrean di Stage menampilkan "· berkas: …" / "· YouTube: …"
  - [X] Remote: `ShowRequestNotifier.send({streamId, sourceId})`; tombol "Minta tampil" per file di layar Kirim File dan per video di layar YouTube. **Bug lama diperbaiki:** tombol "Minta Tampil" di Home dulu tidak mengirim `streamId`, sehingga persetujuan operator tidak memasang apa pun ke slot
  - [X] Penanda audio di slot untuk mp3 (`file_slot_view.dart`: ikon + nama, player tetap jalan di belakang)
  - [ ] Uji ujung-ke-ujung di HP Android asli untuk tiap jenis sumber (masuk B11.3)

  - Test baru: `stage_commands_test.dart` (+2: berkas disetujui ke Preview, sumber tak dikenal ditolak), `protocol_test.dart` (+1, kedua app)

### Fase 10 — Kualitas & transport

- [X] B10.1 halaman Jaringan — `features/network/network_settings.dart` (`NetworkDraft`: validasi URL ICE, TURN wajib username/password, budget 5–100 Mbps, stream 1–16, peringatan TCP/Relay tanpa TURN; `NetworkSettingsService.save` + `applyToDevices` → `config_update` dengan `iceRestart: true`), `features/network/ice_server_probe.dart` (tombol **Tes**: STUN Binding Request via UDP murni Dart, TCP connect untuk `?transport=tcp`/`turns`; kredensial TURN tidak diuji), `ui/pages/network_page.dart` (Expander Transport / ICE server / Kualitas, Simpan, Terapkan ke perangkat aktif, Batalkan). Test: `network_settings_test.dart` (10, termasuk server STUN palsu lokal), `network_page_test.dart` (2 widget test)
- [X] B10.2 getStats transport & statistik — `features/webrtc/rtc_stats.dart` (**identik** di server & remote: pasangan candidate terpilih via `transport.selectedCandidatePairId` → `selected` → `nominated+succeeded` byte terbanyak; label `UDP host`/`TCP relay`; bitrate & loss dari delta 2 sampel; counter mundur diabaikan). Server: `PeerManager` membaca getStats tiap 2 s → `DeviceRegistry.onStats`. Remote: `RtcSender` kirim `stats` tiap 2 s + tampilkan "Transport: …" di Home. Test `rtc_stats_test.dart` (7, di kedua app)
- [X] B10.3 quality_manager — server `features/webrtc/quality_planner.dart` (murni: posisi main/small/preview/hidden, profil awal, budget turun dari hidden→preview→small→main, `pauseHidden` 1 fps 100 kbps, hysteresis naik ditahan 5 s), `features/webrtc/quality_manager.dart` (evaluasi saat stage/sumber berubah + tiap 10 s, adaptasi jaringan: loss > 5% × 3 sampel turun satu tingkat, loss < 1% & RTT < 100 ms × 10 sampel pulih). Remote `features/webrtc/quality_applier.dart` + `RtcSender._onQualityRequest` → `setParameters` (maxBitrate, maxFramerate, scaleResolutionDownBy; layar tetap resolusi penuh, `degradationPreference` maintain-resolution/balanced). Test: `quality_planner_test.dart` (10), remote `quality_applier_test.dart` (3)
- [X] B10.4 reconnect & ICE restart — remote `features/webrtc/reconnect_policy.dart` (mesin status murni: `disconnected` tunggu 3 s → ICE restart, `failed` → ICE restart langsung, maks 3× lalu PC dibuat ulang dengan streamId sama, maks 3× lalu pesan error yang bisa dipahami), `RtcSender` dipecah jadi `_openPeer` / `_sendOffer(iceRestart)` / `_recreatePeer` (track kamera/layar tetap jalan), WS tersambung lagi → PC baru + `stream_started` ulang, `config_update.iceRestart` → `setConfiguration` + ICE restart. Server: `features/webrtc/sdp_utils.dart` (fingerprint DTLS & ice-ufrag, **identik** di kedua app) → PC server dibuat ulang hanya bila fingerprint berubah; PC `failed` ditahan 20 s menunggu ICE restart; offer ulang stream lama tidak terkena batas `maxStreams`. Test: `reconnect_policy_test.dart` (5), `sdp_utils_test.dart` (3, kedua app). `docs/06` bagian Reconnect diperbarui
- [X] B10.5 coturn infra (opsional) — `infra/coturn/turnserver.conf`, `docker-compose.yml` (coturn 4.6.3, port 3478, relay 49160–49200, user/password dari env, tanpa TLS untuk LAN), `README.md`; `docs/05-platform-config.md` diberi bagian TURN. Belum dijalankan (Docker tidak diuji di mesin ini)

### Fase 11 — Log & testing

- [X] B11.1 halaman Log + logger — `ui/pages/log_page.dart` (monospace, warna per level, filter level/sumber/HP, cari teks/ID HP, auto-scroll, Salin, Ekspor `.txt` ke `logs/export-<waktu>.txt`, Bersihkan), `core/logger/log_filter.dart`, `core/logger/log_redactor.dart` (**identik** di kedua app: PIN, Bearer token, sessionToken/token/credential/password, `turn:user:pass@` disamarkan `***` sebelum masuk log/file). Test `logger_test.dart` (6), `log_page_test.dart` (1), remote `log_redactor_test.dart` (1)
- [X] B11.2 unit & widget test — celah dari `docs/10-testing.md` ditutup: `widgets_test.dart` (layout 0..1, grid3x3 9 slot, z-order PIP, PingBadge 50/150, OnAirBadge 3 varian, TransportChip, StageCanvas grid2x2 posisi rect, **Spasi = TAKE** — fitur ini belum ada, ditambahkan di `stage_page.dart`), remote `backoff_test.dart` (backoff 1/2/5/10, `SignalingClient.backoffFor`), `stage_banner_test.dart` (STANDBY/PREVIEW/ON AIR, slot HP lain tidak terhitung). Server 148 test, remote 58 test, semua lulus. Belum: widget test `DevicesPage` dan `DiscoveryScreen`
- [X] B11.3 skrip uji manual — `docs/12-manual-test-checklist.md` (I1–I4 langkah demi langkah + tabel hasil, F1–F12 + F13–F15 baru, tabel performa, aturan menetapkan batas `maxStreams`), `tools/perf_snapshot.ps1` (Windows: CPU/RAM/GPU proses → CSV), `tools/perf_snapshot.sh` (macOS: CPU/RAM; dicoba dengan `PID=$$`, jalan). **Uji manualnya sendiri belum dijalankan** — butuh PC Windows + HP fisik

### Fase 12 — Rilis

Dikerjakan paralel oleh 5 subagent (10 Nov 2026), lalu diperiksa ulang.

- [X] B12.1 build Android (signing) — `media_remote/android/app/build.gradle.kts` membaca `android/key.properties` (4 kunci wajib terisi; bila file tidak ada → release ditandatangani debug key + peringatan Gradle), `proguard-rules.pro` (keep `org.webrtc.**`, `com.cloudwebrtc.webrtc.**`), `key.properties.example`, `res/xml/network_security_config.xml` (cleartext HTTP/WS ke IP LAN), `tools/create_android_keystore.sh` (belum dijalankan). **Build berhasil (10 Nov 2026 07:05):** `app-debug.apk` dan `app-release.apk` (106,6 MB, `apksigner`: `CN=Android Debug` — sesuai, `key.properties` belum ada). Dua masalah yang diperbaiki di jalan: (1) error JAXB `extractReleaseAnnotations` ternyata **cache Gradle 9.3.1 rusak** (disk pernah penuh) → `~/.gradle/caches/9.3.1/transforms` dihapus, bukan masalah JDK/kode; (2) `permission_handler_android` 14.x mewajibkan compile SDK 37 → `compileSdk = maxOf(flutter.compileSdkVersion, 37)` (targetSdk/minSdk tetap default Flutter). **Dicoba di emulator (10 Nov 2026 07:32):** AVD `media_remote_test` (API 37, arm64, Pixel 6); `app-release.apk` dipasang & dibuka via `am start` → tanpa crash (Impeller OpenGLES). Discovery screen tampil benar ("Terputus", input IP manual, catatan mDNS). Server dijalankan headless (`ServerService.start(8080)` lewat file test sementara, PIN 1234, lalu dihapus); dari emulator diisi `10.0.2.2:8080` → dialog "Pairing dengan Server" → PIN 1234 → **pairing sukses**: HP masuk state "Terhubung" peran SOURCE (STANDBY, tombol Share Screen/Kamera/Mikrofon/Kirim File/YouTube), server mencatat `Google sdk_gphone64_arm64 online=true`. Belum: uji di HP fisik (kamera/screen-capture/mDNS asli), uji WebRTC stream nyata, signing dengan keystore asli
- [X] **Dua bug runtime ditemukan & diperbaiki lewat uji emulator (10 Nov 2026 07:35–07:52)** — ditemukan karena user melaporkan Share Screen force close:

  1. **Share Screen force close** (`SecurityException: Starting FGS with type microphone … requires FOREGROUND_SERVICE_MICROPHONE + RECORD_AUDIO`). Sebab: `ScreenCaptureService.onStartCommand` selalu `startForeground` dengan tipe `mediaProjection|camera|microphone` sekaligus, padahal Android 14+ mewajibkan izin runtime untuk tipe `microphone`/`camera` saat itu juga — untuk share layar polos belum di-grant. Perbaikan: tipe dihitung dari aksi (`EXTRA_WITH_MIC`) → `mediaProjection` saja, `+microphone` hanya bila mic ikut; `startForeground` dibungkus try/catch + `stopSelf()` agar penolakan OS tidak meng-crash aplikasi; izin mic diminta **sebelum** service start, dan bila ditolak share layar lanjut tanpa audio. File: `android/.../ScreenCaptureService.kt`, `android/.../MainActivity.kt`, `lib/features/screen/screen_capture_service.dart`, `lib/features/webrtc/rtc_sender.dart`. **Terverifikasi:** `dumpsys` menunjukkan `isForeground=true types=0x00000020` (= MEDIA_PROJECTION saja), dialog izin Android muncul, capture aktif (indikator rekam layar).
  2. **Preview lokal gagal render** — banner merah "Call initialize before setting the stream" tiap share kamera/mikrofon. Sebab: `RTCVideoRenderer.initialize()` async tapi `srcObject` diisi di baris berikutnya tanpa `await`. Perbaikan: `_init()` async (await initialize → set srcObject → setState), placeholder spinner sampai siap, `didUpdateWidget` untuk ganti stream, dispose aman via flag `_disposed`. File: `lib/ui/widgets/local_preview.dart`. **Terverifikasi:** preview kamera tampil, "Ganti Kamera" & "Stop Kirim" jalan.
- [X] **Smoke test seluruh tombol di emulator (API 37)** — Minta Tampil → "Menunggu persetujuan operator"; Share Kamera → preview + ganti/stop; Mikrofon → OK; Kirim File → layar galeri/berkas (mp4/mkv/mov/jpg/png/webp/mp3, maks 2 GB); YouTube → link ter-parse jadi ID & terdaftar di server ("Dikirim dari HP ini" + Minta tampil/Tutup); Share Screen → dialog izin Android + capture aktif. Tidak ada yang force close. Reconnect terlihat bekerja saat server dimatikan ("Menyambung ulang…"). Server dijalankan headless (`ServerService` lewat file test sementara, dihapus setelah dipakai) karena **server GUI desktop belum bisa jalan: Xcode belum terpasang**. Karena itu **video belum pernah benar-benar sampai & dirender di stage server** — butuh server macOS (Xcode) atau PC Windows
- [X] B12.2 GitHub Actions — `.github/workflows/build.yml`: `test` (matrix 2 app: pub get, analyze, test), `windows` (build, zip `NSVC-Server-windows-x64.zip`, Inno Setup via ISCC/choco, versi dari tag atau pubspec), `android` (Temurin 17, signing dari secrets `ANDROID_KEYSTORE_BASE64/…PASSWORD/KEY_PASSWORD/KEY_ALIAS` bila ada, APK), `release` (tag `v*`, lampirkan zip+setup+APK). YAML valid (PyYAML); **belum pernah jalan** — repo belum punya remote GitHub
- [X] B12.3 Inno Setup — `installer/media_server.iss` (`media_server.exe`, x64, admin, `/DAppVersion`, output `installer/Output/NSVC-Server-Setup-<ver>.exe`, aturan firewall `NSVC Server HTTP/WebSocket` TCP 8080, `NSVC Server mDNS` UDP 5353, `NSVC Server WebRTC` program rule UDP+TCP — profil private+domain, dihapus saat uninstall; vc_redist opsional dari `installer/redist/`; data `%APPDATA%` tidak dihapus), `installer/README.md`. `.gitignore`: `installer/Output/`, `installer/redist/`. **Belum dikompilasi** (tidak ada ISCC di Mac)
- [X] B12.4 README.md — root `README.md` (fitur, quick start, jaringan & troubleshooting, developer, rilis, keamanan, status)
- [X] Widget test sisa `docs/10`: `devices_page_test.dart` (3), remote `discovery_screen_test.dart` (3)
- [X] **Backlog QR pairing** (CLAUDE.md) — `features/pairing/pairing_qr.dart` (**identik** di kedua app: `nsvc://pair?host=&port=&pin=&name=`, validasi host/port/PIN 4 digit), server tombol "Tampilkan QR" di kartu PIN sidebar (`qr_flutter`), remote `ui/screens/qr_scan_screen.dart` (`mobile_scanner`, hanya QR) + tombol "Pindai QR dari server" di Discovery → langsung connect tanpa dialog PIN. Test `pairing_qr_test.dart` (2, kedua app). Belum dicoba dengan kamera asli

## Rencana berikutnya (urutan)

1. **Fase 9** — upload server → upload remote → player media_kit di slot → YouTube embed (IFrame API resmi saja) → wallpaper (FFI Windows, simulasi macOS).
2. **Fase 10** — halaman Jaringan (STUN/TURN UI) → getStats transport & statistik → `quality_manager` → reconnect & ICE restart → infra coturn opsional (tidak boleh jadi syarat).
3. **Fase 11** — halaman Log + logger → perluasan unit & widget test → skrip uji manual/performa.
4. **Fase 12** — signing Android → GitHub Actions build Windows → installer Inno Setup (aturan firewall 8080 & UDP 5353) → README.md.
5. ~~Backlog QR~~ — selesai (lihat Fase 12).
6. **Sisa:** ~~build APK release~~ (selesai); pasang & coba APK di HP asli; jalankan CI di GitHub; kompilasi installer di Windows; uji manual `docs/12-manual-test-checklist.md` di perangkat asli.

## Catatan / Masalah

- **[!] Xcode belum terpasang lengkap** (dicek ulang 10 Nov 2026 06:25: `xcode-select -p` = CommandLineTools, tidak ada Xcode.app; CocoaPods 1.17.0 ada; entitlements network server/client & `MACOSX_DEPLOYMENT_TARGET` 12.0 sudah benar). `flutter run -d macos` / `flutter build macos` tidak bisa di mesin ini. Verifikasi dibatasi ke `flutter analyze` + `flutter test`. Untuk uji macOS: pasang Xcode penuh, lalu `sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer && sudo xcodebuild -runFirstLaunch`.
- Lingkungan: Flutter 3.47.6 stable, Dart 3.13.5, Android SDK 37.
- **Token per pesan — selesai (10 Nov 2026), mengikuti `CLAUDE.md`.** Amplop `{v,type,id,payload}` punya field opsional `token`; setelah `hello_ack` setiap pesan HP→server (termasuk `pong`, `stats`) wajib membawa token koneksi itu, dibandingkan constant-time (`constantTimeEquals` di `signaling_hub.dart`). Token hilang/salah → `error NOT_AUTHENTICATED`, pesan tidak diproses; 3× berturut-turut → koneksi ditutup 4003. Pesan server→HP tanpa token. Remote: `SignalingClient.send` menempelkan token ke semua pesan kecuali `hello`, pesan sebelum `hello_ack` dibuang. `docs/03-protocol.md` (bagian "Token per pesan") dan `docs/02-architecture.md` diperbarui. **Konsekuensi:** APK lama (sebelum perubahan ini) akan diputus server — kedua app harus diperbarui bersamaan.
- `CLAUDE.md` juga meminta fallback scan QR (IP+port+PIN) dan aturan firewall UDP 5353 di installer — keduanya **selesai** di Fase 12 (QR pairing, `installer/media_server.iss`).
- Test server memakai `test/helpers.dart` (override `appDirProvider` ke temp dir); `Override` tidak diekspor flutter_riverpod sehingga parameter bertipe `List<dynamic>`.
- Remote: `shared_preferences` versi 2.5.6 memisahkan `SharedPreferencesAsync` dari store platform yang di-mock `setMockInitialValues`, jadi `SessionStore` memakai abstraksi `SessionBackend` (produksi: `PrefsSessionBackend`, test: `MemorySessionBackend`).
- Protocol: `hello_ack` mewajibkan `sessionToken` minimal 8 karakter — token server memenuhi, tapi test wajib memakai token panjang.
- Nama perangkat dipotong 40 karakter di sisi remote karena validasi `hello` server membatasi `name` 1–40 karakter.

- [X] Backlog: fallback scan QR (IP+port+PIN) untuk kasus mDNS gagal — selesai (Fase 12) (diminta `CLAUDE.md`, belum ada di BUILD.md).

- **B7.4 menyimpang dari BUILD.md:** output fullscreen memakai jendela yang sama yang dipindah ke monitor kedua (`window_manager.setBounds` + `setFullScreen`), bukan jendela baru `desktop_multi_window`. Alasan: `MediaStream` dan `RTCVideoRenderer` hanya hidup di isolate asal; engine kedua tidak bisa merender stream yang sama, dan tidak ada kanal lintas-isolate di flutter_webrtc. Konsekuensi: saat mode output aktif, operator memakai tombol keluar / tombol Esc (bukan jendela terpisah). `desktop_multi_window` **sudah dihapus** dari `pubspec.yaml` (registrant macOS/Windows ikut terbarui).
- `docs/08-stage-design.md` sudah diperbarui: bagian "Output Fullscreen (B7.4)" menjelaskan jendela-sama + alasan `desktop_multi_window` tidak dipakai.
- Server: 163 test lulus (`flutter test`), `flutter analyze` bersih. Remote: 68 test lulus, analyze bersih.
- Widget test `test/stage_page_test.dart` (2 test) memverifikasi kanvas + TAKE. Slot live di widget test tidak dirender karena `flutter_webrtc` butuh plugin native.
- B8.4 (kontrol studio dari HP) diverifikasi lewat integration test WebSocket (`test/stage_commands_test.dart`), **belum** diuji di HP Android asli.
- **YouTube butuh internet di PC** (embed resmi memuat `youtube.com/iframe_api`). Satu-satunya fitur yang bergantung internet, sesuai FR-54. **Disetujui user 10 Nov 2026.** Fitur lain tetap jalan di LAN tanpa internet. Tidak ada unduh/ekstraksi stream.
- webview_windows hanya Windows → di macOS slot YouTube menampilkan keterangan, tidak bisa diuji di mesin ini. Wallpaper FFI juga belum diuji di Windows asli (hanya jalur simulasi yang di-test).
- Test server yang memakai HTTP/WS dulu memilih port `18000 + ms % 1000`; dua file bisa bentrok (bind `shared: true`) dan test kadang gagal. Sekarang `start(0)` + `ServerService.boundPort`; 3× `flutter test` berturut-turut lulus.
- File yang wajib identik di kedua app: `protocol.dart`, `ice_filter.dart` (tadinya beda urutan import, sudah disamakan), `rtc_stats.dart`, `sdp_utils.dart`, `log_redactor.dart`, `pairing_qr.dart`.
- `pgrep`/`ps -ax` tidak melihat proses lain di sandbox mesin ini, jadi `perf_snapshot.sh` hanya dicoba lewat `PID=`.
- B10.4: alur ICE restart / PC ulang / WS reconnect hanya diuji lewat mesin status murni; perlu uji putus-sambung Wi-Fi asli di B11.3 (skenario F-series di `docs/10-testing.md`).
- B10.1–B10.3 hanya diuji dengan unit/widget test. `getStats` dan `setParameters` sungguhan belum pernah dijalankan (butuh PC + HP). Field getStats berbeda antar versi libwebrtc → parser sudah punya beberapa jalur cadangan, tapi perlu dicek di B11.3.
- Remote juga memakai `remote-inbound-rtp` untuk loss; server memakai `inbound-rtp`. Keduanya menulis ke `DeviceRegistry.onStats` (nilai null tidak menimpa).
- Pemutar berkas (media_kit) dan webview YouTube belum pernah dijalankan karena aplikasi macOS tidak bisa di-build di sini (Xcode).

## Keputusan (10 Nov 2026)

User menempelkan daftar keputusan tanpa jawaban; diterapkan opsi yang mengikuti `docs/` (sumber kebenaran menurut `CLAUDE.md`) atau yang paling aman. Semua bisa dibalik.

1. [X] `.gitignore` baris `docs` **dihapus** → `docs/` ikut commit.
2. [X] Hotkey scene **ikut docs**: 1–9 → Preview, Shift+1–9 → Program (tombol fisik, termasuk numpad). Juga Ctrl/Cmd+S simpan isi Preview sebagai scene (docs/09). Test di `widgets_test.dart`.
3. [X] **F11** = toggle output fullscreen di halaman Stage (Esc tetap keluar).
4. [X] `minSdk` **dipertahankan 24** (default Flutter); `docs/01`, `docs/05`, README diperbarui.
5. [X] Firewall installer **tetap Private+Domain** (membuka port di profil Public = server terbuka di Wi-Fi publik). README installer menjelaskan cara mengubah profil jaringan ke Private.
6. [X] Kolom STAGE di halaman Perangkat dilebarkan 90 → 104 px; trik skala teks di `devices_page_test.dart` dihapus.

- **[!] Disk Mac nyaris penuh** (228 GB, ±189 GB terpakai). Build Android sempat gagal ENOSPC. Dibersihkan 10 Nov 2026: scratch eksperimen agent, `~/.gradle/caches/{8.4,8.7,8.14,9.2.0,9.8.1,9.3.1/transforms}`, distribusi Gradle lama di `~/.gradle/wrapper/dists` (sisa `gradle-9.3.1-all`), `media_server/build`. Semua bisa diunduh/dibuat ulang. Build APK release butuh ±6 GB ruang kosong.
- Peringatan Gradle (tidak memblokir): `flutter_webrtc` dan `nsd_android` masih memakai Kotlin Gradle Plugin lama (perlu migrasi "Built-in Kotlin" dari pembuat plugin).

## Port custom (10 Nov 2026 08:15)

- [X] **Port default 8080 → 45678** (`kDefaultPort` di `media_server/lib/core/config/app_config.dart`, dicerminkan di `media_remote/lib/features/discovery/discovered_server.dart`). Alasan: 8080 terlalu umum (Tomcat, dev server, proxy) sehingga rawan bentrok di PC user. 45678 dipilih di rentang 32768–49151 — **di bawah** rentang ephemeral Windows/macOS (49152–65535) jadi tidak pernah direbut OS untuk koneksi keluar, di luar rentang relay TURN (49160–49200) dan mDNS (5353), serta mudah diketik di HP saat input alamat manual.
- [X] **Fallback port otomatis** — `ServerService.start()` mencoba port pilihan lalu port berikutnya (maks `kPortProbeLimit` = 20) bila terpakai. Penting karena akan ada >2 PC dan bisa ada aplikasi lain/instance kedua di PC yang sama. `shelf_io.serve` diubah dari `shared: true` → default (`false`): dengan `shared: true` dua bind ke port sama sama-sama berhasil (SO_REUSEPORT) sehingga port terpakai tidak terdeteksi dan trafik terbelah diam-diam.
- [X] **Port aktif yang diumumkan, bukan port config** — `server_runtime.dart` (mDNS + activity feed) dan sidebar/QR di `app_shell.dart` kini memakai `boundPort`/`serverStatusProvider.port`. Kalau tidak, HP akan diberi port yang salah saat fallback terjadi.
- [X] **Field Port di Pengaturan** (`settings_page.dart`) — validasi 1024–65535, plus keterangan default & perilaku fallback. Sebelumnya port hanya bisa diubah dengan mengedit file JSON.
- [X] **Firewall rentang** — installer Inno (`installer/media_server.iss`) dan `docs/05-platform-config.md` membuka TCP **45678-45697** (default + fallback), bukan satu port.
- [X] **Test baru** `media_server/test/server_port_test.dart` — default bukan port umum & di luar rentang ephemeral; port terpakai → server pindah ke port berikutnya dan status melaporkan port yang benar.
- [X] Docs diselaraskan: `CLAUDE.md` (+ aturan port), `README.md`, `docs/01,02,03,04,05,09,12`.
- [X] **Verifikasi ulang di emulator dengan port 45678** — input alamat **tanpa port** (`10.0.2.2`) otomatis jadi `10.0.2.2:45678`; pairing PIN sukses; Minta Tampil, Share Kamera (+preview, ganti, stop), Mikrofon, Kirim File, YouTube, Share Screen (`types=0x00000020`, capture aktif) semua jalan tanpa force close. Test: server 165, remote 68 lulus; analyze bersih.

---

# NSVC v2 — multi-PC, UI baru, kontrol penuh dari HP

Permintaan user 10 Nov 2026 (12 poin). Rencana lengkap: `/Users/dandiramdani/.claude/plans/pasted-content-id-c4d2-plan-md-jolly-rivest.md`. Estimasi total: 9–12 sesi.

## Keputusan v2 (disepakati sebelum eksekusi)

| Topik                     | Keputusan                                                             |
| ------------------------- | --------------------------------------------------------------------- |
| Poin 1 — multi-PC        | **Serentak**, 1 HP → 8+ PC                                     |
| Beban encoder             | Semua PC terima kualitas sama                                         |
| Poin 2 — model desktop   | HP bisa minimize/restore jendela server; sending dijeda saat minimize |
| Poin 5 — platform server | Fokus Windows dulu, macOS ditunda                                     |
| Poin 6 — UI Android      | Preview besar + action bar bawah (gaya Zoom)                          |
| Poin 9 — operator        | Approval dihapus, Studio bisa dipakai HP mana saja                    |
| Poin 12 — audio 2 arah   | Tombol khusus, default OFF                                            |
| Poin 12 — back button    | Diblokir + info "Tekan Stop dulu"                                     |
| Poin 3/4 — PC tersimpan  | Tidak auto-connect; tampil tanpa PIN ulang, sambung saat diketuk      |
| Poin 11 — resolusi       | Auto + 480p/720p/1080p                                                |
| Cara kerja                | Bertahap per kelompok; tiap tahap bisa dijalankan & diuji             |

## Risiko utama

1. **8 encoder paralel di HP** — batas fisik libwebrtc; resolusi diturunkan adaptif, batas asli diukur di B11.3.
2. **Belum ada PC Windows/Xcode** — tiap tahap diverifikasi dengan test + emulator; verifikasi video sungguhan menunggu PC.
3. **Protokol v2 memutus kompatibilitas** — APK & server lama tidak bisa saling bicara setelah ini; harus di-update bersamaan.

## Tahap v2

### Tahap 0 — Fondasi: shared protocol & SQLite (1 sesi) ✅

- [X] **0A** paket `shared/` (`nsvc_shared`) — `protocol.dart`, `ice_filter.dart`, `rtc_stats.dart`, `sdp_utils.dart`, `log_redactor.dart`, `pairing_qr.dart` jadi satu sumber kebenaran. File lama di kedua app jadi re-export shim.
- [X] **0B** SQLite `nsvc.db` di `media_remote` + tabel `saved_servers` + `ServerDao` (upsert/list/delete/markConnected/clearToken). Test: 5 lulus dengan `sqflite_common_ffi` in-memory.
- [X] **0C** Tipe pesan baru: `server_info`, `window_command`, `window_state`, `resolution_request`, `talkback_offer/answer/ice` + enum `WindowCommand`/`WindowState`/`ResolutionPreset`. `docs/03-protocol.md` + `CLAUDE.md` diperbarui.
- [X] Verifikasi: analyze bersih di 3 paket (shared/server/remote); server 165 test, remote 73 test (68 lama + 5 DAO baru).

- Commit `f84e042`.

### Tahap 1 — Fondasi Multi-PC di Android (2–3 sesi)

- [x] **1A** `ConnectionManager` menggantikan `SignalingClient` — `Map<serverId, ServerConnection>`, tiap koneksi punya `_channel`/`_token`/handler sendiri.
- [x] **1B** `PeerSession` menggantikan singleton `RtcSender` — satu `RTCPeerConnection` per server, satu `MediaStream` di-`addTrack` ke semua PC. Resolusi adaptif dari jumlah PC.
- [x] **1C** Daftar PC tersimpan di SQLite — DiscoveryScreen tampilkan "Tersimpan" (dari DB) + "Ditemukan" (mDNS), sambung tanpa PIN bila token masih valid.
- [x] **1D** `session_store` dibungkus baca dari SQLite (backward compat). Migration satu arah di startup.

- Verifikasi: test unit 82 lulus (termasuk `connection_manager_test.dart`). Uji emulator dilakukan di akhir.

### Tahap 2 — UI Android Baru (2 sesi)

- [x] **2A** Layout baru 3 layar: `DiscoveryScreen` (full-screen, saved + mDNS), `DashboardScreen` (menggantikan `HomeScreen` — idle besar/sharing preview), `ServerListSheet` (bottom sheet daftar PC).
- [x] **2B** `PopScope` + lifecycle — back diblokir saat share dengan snackbar "Tekan Stop dulu".
- [x] **2C** `wakelock_plus` — layar tetap nyala saat share. **`MediaForegroundService` untuk SEMUA mode (layar/kamera/mic)**: `ScreenCaptureService.kt` digeneralisasi dengan `foregroundServiceType` per mode; dinyalakan di `startCamera`/`startMic`/`startScreen`, dimatikan di `stop()`. App tetap hidup di background untuk semua mode share; lifecycle `detached` tidak memutus saat sedang share.
- [x] **2D** `AppConfig.autoApproveShowRequest` dipaksa `true`, UI toggle dihapus (poin 9).

- Verifikasi: unit test 121 lulus. Uji emulator dilakukan di akhir (Tahap 5A).

### Tahap 3 — UI Server Windows + QR (1–2 sesi)

- [x] **3A** Layar utama server: latar gelap, QR besar di tengah (≥300×300), teks IP:port + PIN besar di bawah, daftar HP.
- [x] **3B** `server_info` saat `hello_ack` (OS, name, MAC via `getmac`/`ifconfig`/sysfs, best-effort; MAC dibaca sekali saat server start).
- [x] **3C** Handler `window_command` di server (minimize/restore via `window_manager`), tombol di `ServerListSheet` HP.
- [x] **3D** Port unik per PC — sudah ada (45678 + fallback +20); QR di Beranda & sidebar memakai `server.port` (port aktual), bukan `cfg.port`.

- Verifikasi: `flutter analyze` bersih; test server 173 lulus.

### Tahap 4 — Resolusi, Audio 2 Arah & Lifecycle (2 sesi)

- [x] **4A** Kontrol resolusi di `DashboardScreen` — Auto/480p/720p/1080p. Hardcode 1280×720 di 3 tempat diganti `adaptiveWidth`/`adaptiveHeight`. `resolution_request` (R→S) dikirim ke server → server membatasi profil kualitas per perangkat.
- [x] **4B** Audio 2 arah (talkback) — HP: `talkback_receiver.dart` (`onTrack` + `Helper.setSpeakerphoneOn`); server: `talkback_sender.dart` (capture mic + `talkback_offer`). Tombol talkback di sidebar server, default OFF.
- [x] **4C** Layar mati tetap jalan — `WidgetsBindingObserver`: `paused`→jangan stop, `detached`→disconnect; wakelock aktif saat share.
- [x] **4D** Volume HP silent saat share video (`Helper.setSpeakerphoneOn(false)`), server tetap putar audio.

- Verifikasi: unit test 121 (remote) + 173 (server) lulus.

### Tahap 5 — Polish & Integrasi (1 sesi)

- [x] **5A** Test end-to-end multi-PC: emulator → 2 headless server → stream ke keduanya; reconnect per server.
- [x] **5B** Update `docs/01-requirements.md` (FR-120…FR-131, hapus "multi-server di luar scope"), `docs/03-protocol.md`, `docs/04-code-structure.md`, `docs/09-ui-design.md`, `docs/11-roadmap.md`, `CLAUDE.md`.
- [x] **5C** Test baru: `connection_manager_test`, `peer_session_test`, `resolution_test`, `talkback_test` (remote), `resolution_requests_test` (server); test lama yang pakai `signalingClientProvider` tetap lulus lewat wrapper backward-compat.

## Dependensi v2 yang ditambahkan

| Paket                  | Tujuan                | App          | Status     |
| ---------------------- | --------------------- | ------------ | ---------- |
| `sqflite` + `path` | Database PC tersimpan | remote       | ✅ Tahap 0 |
| `sqflite_common_ffi` | Test in-memory        | remote (dev) | ✅ Tahap 0 |
| `wakelock_plus`      | Layar tetap nyala     | remote       | ✅ Tahap 2 |

**Tidak ada dependensi internet atau cloud.** Semua tetap di LAN.

## Catatan v2

- Server GUI desktop masih belum bisa dijalankan di mesin ini (Xcode belum terpasang). Verifikasi end-to-end video menunggu PC Windows atau Xcode penuh.
- Flakiness pre-existing di `server_port_test.dart` saat `flutter test` paralel — lulus 100% dengan `-j 1`. Bukan regresi dari Tahap 0.
- Setelah Tahap 1 selesai, protokol tidak backward compatible. APK & server harus di-update bersamaan.



## Audit kesiapan Windows (11 Nov 2026)

Permintaan user: pastikan semua fitur `media_server` jalan di Windows. Mesin
dev ini macOS tanpa Xcode (GUI belum pernah benar-benar dijalankan sama
sekali, bukan cuma "belum di Windows"), jadi tidak mungkin uji langsung di
sesi ini — dilakukan audit statis + perbaikan dokumen basi sebagai gantinya.

- [X] `flutter analyze` + `flutter test` di `media_server` dijalankan ulang:
  **212 lulus, 0 gagal, analyze bersih.** `AGENTS.md`/`CLAUDE.md` masih
  mencatat "198 pass, 4 fail" dengan 2 bug (overflow `_OutputToggle`,
  `ref.read` setelah dispose di `OutputManager`) — kedua bug itu **sudah
  diperbaiki** sejak sesi "11 Nov 2026" sebelumnya tapi dokumen belum
  diperbarui. Diperbaiki di sesi ini.
- [X] Audit kode jalur Windows-spesifik yang belum pernah tereksekusi sama
  sekali (tidak ada PC Windows/Xcode) — **tidak ditemukan bug baru**, semua
  sudah benar:
  - Wallpaper FFI (`wallpaper_service.dart`) — signature `SystemParametersInfoW`,
    konstanta flag, alokasi/pembebasan memori native sudah benar.
  - YouTube webview pool (`youtube_player_pool.dart`) — siklus hidup
    `WebviewController` (acquire/release/dispose), batas satu webview per
    sumber sudah benar.
  - Talkback sender (`talkback_sender.dart`) — guard `Platform.isWindows`,
    cleanup mic/PC saat stop sudah benar.
  - Identitas server/MAC (`server_identity.dart`) — parsing `getmac` sudah
    menangani pemisah `:` maupun `-` lewat regex `[:-]`.
  - Efek jendela (`main.dart`) — fallback mica→acrylic→solid per efek
    dengan try/catch sudah benar (hasil "Fase E — Windows hardening"
    sebelumnya).
  - Output fullscreen multi-monitor (`output_manager.dart`) — fix
    `late final _logger` sudah menutup seluruh pemanggilan setelah dispose
    di jalur yang relevan.
  - Installer Inno Setup & CI Windows job (`.github/workflows/build.yml`) —
    rentang port firewall, penamaan artifact, langkah build→zip→ISCC
    konsisten satu sama lain.
  - Skip test wallpaper di Windows (`youtube_wallpaper_test.dart:87`) —
    logika `skip: Platform.isWindows ? ... : false` tidak kebalik (yang
    di-skip justru di Windows, agar wallpaper asli tidak ikut berubah saat CI).
- **Masih menunggu PC Windows fisik** (tidak bisa diverifikasi dari sini):
  render GUI nyata, wallpaper benar-benar berubah, iframe YouTube benar-benar
  main, `flutter build windows --release` + instalasi Inno Setup benar-benar
  jalan, multi-monitor nyata. Lihat `docs/12-manual-test-checklist.md`
  (bagian W) untuk daftar langkah saat PC Windows tersedia. `flutter build
  windows` tidak bisa dijalankan dari macOS sama sekali (MSVC toolchain
  hanya jalan di Windows, tidak ada cross-compile) — coba lewat GitHub
  Actions (`gh` di mesin ini cuma izin READ ke repo) atau PC Windows asli.

## Build rilis (11 Nov 2026)

- [X] **Xcode penuh kini terpasang** (26.6) — catatan lama "Xcode belum
  terpasang" di atas sudah tidak berlaku. `flutter doctor` bersih untuk
  Xcode/macOS.
- [X] **APK Android rilis** — keystore baru dibuat (`~/.nsvc/nsvc-release.jks`,
  alias `nsvc-release`), `media_remote/android/key.properties` diisi,
  `flutter build apk --release` sukses. `apksigner --print-certs`
  mengonfirmasi ditandatangani keystore asli (bukan debug key). Disalin ke
  `releases/NSVC-Remote-android-release.apk` (103 MB).
  - `media_remote/android/key.properties.example` hilang dari disk entah
    kenapa saat proses `cp` manual oleh user — perlu dipulihkan dari git
    kapan-kapan (`git checkout HEAD -- media_remote/android/key.properties.example`),
    tidak memengaruhi build.
- [X] **`media_server` build macOS release (BARU, pertama kali berhasil)** —
  `flutter build macos --release` sukses (133.5 MB `.app`), di-zip ke
  `releases/NSVC-Server-macos-arm64.zip` (50.4 MB). **Smoke test visual
  berhasil**: dijalankan langsung dari binary (bukan lewat `open`, yang
  sempat menghasilkan 0 window — kemungkinan isu LaunchServices/timing,
  belum didiagnosis lebih jauh karena tidak blocking), screenshot
  mengonfirmasi halaman Beranda render sempurna: QR pairing, stat card (HP
  online, stream aktif, ping, transport, ON AIR), grafik bandwidth, panel
  "Sambungkan HP"/"HP Terhubung"/"Program sekarang". Ini verifikasi GUI
  pertama yang pernah berhasil di proyek ini (sebelumnya selalu terhalang
  Xcode belum terpasang).
- [!] **`media_server` build Windows — tidak bisa dari mesin ini.**
  `flutter build windows --release` wajib MSVC toolchain yang hanya jalan di
  Windows; tidak ada cross-compile. Opsi: PC Windows fisik, atau GitHub
  Actions (workflow `build.yml` job `windows` sudah ada, tapi akun `gh` di
  mesin ini cuma izin READ ke `aktualin/network-sharing-video-center` —
  butuh akun dengan izin write/admin untuk trigger `workflow_dispatch` atau
  push).

TODO NOW 10 NOV 09:13

(base) dandiramdani@Dandis-MacBook-Air ~ % cat /Users/dandiramdani/.claude/plans/pasted-content-id-c4d2-plan-md-jolly-rivest.md

# Rencana: NSVC v2 — multi-PC, UI baru, dan kontrol penuh dari HP

> Final — siap dieksekusi bertahap.

## Context

Aplikasi NSVC v1 sudah selesai dibangun (server 165 test, remote 68 test lulus, APK jalan di emulator). Tapi v1 dirancang dengan asumsi **banyak HP → satu PC**, dan asumsi itu tertanam dalam di kode:

- `media_remote/lib/features/signaling/signaling_client.dart` menyimpan **satu** `_channel` dengan field skalar `_host/_port/_pin/_token`, dan `connect()` selalu diawali `_teardown()` — koneksi kedua membunuh yang pertama.
- Peta handler pesannya `Map<MessageType, Function>` — **hanya satu handler per tipe pesan**, jadi peer kedua tidak bisa punya handler `answer`/`ice` sendiri.
- `media_remote/lib/features/webrtc/rtc_sender.dart` punya **satu** `_pc`, satu `_localStream`, dan `_senders` yang dikunci per jenis track.
- `session_store.dart` hanya menyimpan **satu** server (`last_host`, `last_port`, `last_pin`).
- `docs/01-requirements.md:117` dan `docs/11-roadmap.md:32` menyatakan multi-server **di luar scope v1**.

Pengguna meminta 12 perubahan yang intinya membalik asumsi itu: satu HP mengirim ke **8+ PC sekaligus**, plus perombakan UI kedua aplikasi, penyimpanan daftar PC, dan kontrol siklus hidup di Android.

## Keputusan yang sudah disepakati

| Topik                     | Keputusan                                                                                                                   |
| ------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| Poin 1 — multi-PC        | **Serentak**: HP terhubung & mengirim stream ke 8+ PC pada waktu bersamaan — **v3: di-supersede** oleh model hub/relay (lihat "NSVC v3" di bawah; 100 PC lewat 1 encoder) |
| Beban encoder             | **Semua PC terima kualitas sama** (satu setelan resolusi dipakai untuk semua)                                         |
| Poin 2 — "model desktop" | **Kontrol jendela server dari HP**: HP bisa minimize/restore jendela server; yang sedang dikirim dijeda saat minimize |
| Poin 5 — platform server | **Fokus Windows dulu**; macOS dijadwalkan terpisah (Xcode belum terpasang, disk 18 GB)                                |
| Poin 6 — layout Android  | **Preview besar + bar aksi di bawah** (idle: status besar di tengah; share: preview + tombol STOP)                    |
| Poin 9 — operator        | **Approval dihapus**, dan layar Studio bisa dipakai HP mana saja (tidak perlu ditetapkan operator)                    |
| Poin 12 — audio 2 arah   | **Tombol khusus, default mati**                                                                                       |
| Poin 12 — kunci back     | **Back diblokir + info** "Tekan Stop dulu"                                                                            |
| Poin 3/4 — PC tersimpan  | **Tidak auto-connect.** Daftar PC tersimpan tampil lengkap tanpa perlu PIN lagi; menyambung hanya saat diketuk        |
| Poin 11 — resolusi       | **Auto + 480p / 720p / 1080p** (sejajar profil `low`/`medium`/`high` yang sudah ada di server)                  |
| Cara kerja                | **Bertahap per kelompok**, tiap tahap bisa dijalankan & diuji                                                         |

## Risiko utama yang harus disepakati di muka

1. **8 encoder paralel di HP.** Tiap `RTCPeerConnection` punya encoder sendiri di libwebrtc; 8 PC = 8 encode. Ini batas fisik, bukan soal kode. Rencana ini menurunkan resolusi default saat jumlah PC bertambah dan **mengukur batas nyatanya**, bukan menjanjikan 8 × 1080p. — **v3: di-supersede.** Pada v3 HP hanya menjalankan 1 encoder (ke hub); lihat bagian "NSVC v3" di bawah.
2. **Belum ada PC Windows/Xcode untuk verifikasi.** Video tetap belum pernah sampai ke stage. Tahap-tahap di bawah diverifikasi lewat test + emulator; verifikasi video sungguhan menunggu PC Windows.
3. **Perubahan protokol memutus kompatibilitas.** APK & server lama tidak bisa saling bicara setelah ini. Keduanya harus diperbarui bersamaan.

## Temuan kode yang menentukan bentuk rencana

**Yang menghalangi multi-PC (semuanya di `media_remote`):**

| Berkas                                       | Hambatan                                                                                                                                                                                  |
| -------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `features/signaling/signaling_client.dart` | satu `_channel`; `connect()` diawali `_teardown()`; `_handlers` hanya memuat **satu handler per tipe pesan**                                                                |
| `features/webrtc/rtc_sender.dart`          | satu `_pc`, satu `_localStream`, `_senders` dikunci per jenis track; resolusi 1280×720 ditulis keras di **tiga** tempat (`startCamera`, `startScreen`, `switchCamera`) |
| `core/config/session_store.dart`           | hanya menyimpan **satu** server; tak ada basis data                                                                                                                                 |

**Yang sudah ada dan bisa dipakai ulang (bukan bikin baru):**

- `media_server/lib/features/pairing/pin_controller.dart` — `lanAddressProvider` sudah memilih IPv4 LAN terbaik (skor `192.168.*` > `10.*` > `172.*`). Pola yang sama dipakai untuk menampilkan **IP HP** (poin 10).
- `AppConfig.autoApproveShowRequest` sudah ada → poin 9 tinggal dipaksa aktif, bukan fitur baru.
- `window_manager` 0.6 mendukung Windows **dan** macOS → minimize/restore jarak jauh (poin 2) layak tanpa dependensi baru.
- `features/webrtc/quality_planner.dart` + `quality_applier.dart` sudah menangani penurunan kualitas; tinggal direkonsiliasi antar banyak PC.
- `pairing_qr.dart` sudah punya format `nsvc://pair?host=&port=&pin=&name=` + validasi → tinggal diperbesar jadi layar penuh (poin 5) dan disimpan ke SQLite (poin 4).

**Yang benar-benar belum ada:**

- Tidak ada jalur terima media sama sekali di HP (nol kecocokan untuk `onTrack`/`addTransceiver`) → audio 2 arah (poin 12) adalah kode baru di kedua sisi.
- Tidak ada `PopScope`/`WidgetsBindingObserver`/wakelock sama sekali → poin 12 kode baru.
- Foreground service hanya untuk **share layar**; kamera & mic tidak punya service, jadi mati saat aplikasi di-background → harus ditambah agar "layar mati tetap jalan".
- Tidak ada MAC address di mana pun; `NetworkInterface` Dart tidak menyediakannya → perlu perintah OS (`getmac` di Windows) dan diperlakukan *best-effort*.
- `protocol.dart` **diduplikasi byte-identik** di dua app (begitu juga `ice_filter`, `rtc_stats`, `sdp_utils`, `log_redactor`, `pairing_qr`) — tiap perubahan protokol harus disalin ke dua tempat.

## Kelayakan yang sudah diverifikasi langsung di paket

- `flutter_webrtc` 1.6.3 punya `onTrack` + `RTCTrackEvent` (`lib/src/native/rtc_peerconnection_impl.dart:254`) → HP bisa **menerima** audio dari PC (poin 12).
- `Helper.setSpeakerphoneOn`, `selectAudioOutput`, `ensureAudioSession` tersedia (`lib/src/helper.dart:128-147`) → pengaturan rute & pembisuan audio di HP bisa dilakukan tanpa paket baru.

---

## Tahap 0: Persiapan — shared protocol & SQLite (1 sesi)

**Tujuan:** Menyiapkan fondasi yang dipakai semua tahap berikutnya.

### 0A. Paket shared `nsvc_protocol`

File-file yang **byte-identik** di kedua app (`protocol.dart`, `ice_filter.dart`, `rtc_stats.dart`, `sdp_utils.dart`, `log_redactor.dart`, `pairing_qr.dart`) dipindahkan ke **satu folder shared** yang di-symlink atau di-path-dependency oleh kedua app. Ini menghilangkan risiko perubahan protokol di satu sisi saja.

**Pendekatan:** Buat folder `shared/lib/` di root proyek. Pindahkan file duplikat ke sana. Kedua `pubspec.yaml` menambah:

```yaml
dependencies:
  nsvc_shared:
    path: ../shared
```

### 0B. Tambah `sqflite` ke `media_remote`

Buat database `nsvc.db` dengan tabel `saved_servers`:

```sql
CREATE TABLE saved_servers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  host TEXT NOT NULL,
  port INTEGER NOT NULL,
  name TEXT,
  pin TEXT,           -- disimpan terenkripsi atau di-hash; NULL kalau belum pair
  session_token TEXT, -- token terakhir; NULL kalau expired
  os TEXT,            -- 'windows'/'macos'/NULL
  mac_address TEXT,   -- best-effort, bisa NULL
  last_connected_at INTEGER,
  created_at INTEGER NOT NULL,
  UNIQUE(host, port)
);
```

File: `media_remote/lib/core/database/app_database.dart` (baru), `media_remote/lib/core/database/server_dao.dart` (baru).

### 0C. Perbarui `protocol.dart`

Tambah tipe pesan baru yang diperlukan tahap selanjutnya:

- `server_info` — server mengirim OS, nama, MAC address saat `hello_ack`
- `window_command` — HP mengirim `minimize`/`restore`/`query` ke server
- `window_state` — server mengirim state jendela ke HP
- `resolution_request` — HP meminta resolusi tertentu (auto/480p/720p/1080p)
- `talkback_offer`/`talkback_answer`/`talkback_ice` — audio 2 arah dari server ke HP
- Perbarui `docs/03-protocol.md` bersamaan

**Verifikasi:** `flutter analyze` bersih di ketiga package, semua test lulus, `protocol.dart` hanya ada di satu tempat.

---

## Tahap 1: Fondasi Multi-PC di Android (2–3 sesi)

**Tujuan:** Satu HP bisa terhubung ke banyak PC sekaligus dan mengirim stream ke semuanya.

### 1A. `ConnectionManager` — pengganti `SignalingClient`

`signaling_client.dart` saat ini menyimpan satu `_channel`. Ganti dengan arsitektur berlapis:

```
ConnectionManager (Riverpod Notifier)
  ├── ServerConnection #1 (host, port, channel, token, state)
  │     └── PeerSession (RTCPeerConnection, senders)
  ├── ServerConnection #2
  │     └── PeerSession
  └── ...
```

**Kelas baru:**

- `ServerConnection` — satu WebSocket ke satu server. Masing-masing punya `_channel`, `_token`, handler sendiri. State: `connecting`/`paired`/`streaming`/`disconnected`.
- `ConnectionManager` (Notifier) — `Map<String, ServerConnection>` dikunci per `serverId` (`host:port`). Method: `connect(server)`, `disconnect(serverId)`, `disconnectAll()`, `broadcastStream(stream)`.
- `PeerSession` — satu `RTCPeerConnection` per server. Menggantikan `rtc_sender.dart` yang sekarang singleton.

**Handler pesan:** Tiap `ServerConnection` punya handler masing-masing. Tidak ada lagi `Map<MessageType, Function>` global — setiap koneksi memproses pesannya sendiri.

**File yang diubah:**

- `media_remote/lib/features/signaling/signaling_client.dart` → dihapus, diganti `connection_manager.dart` + `server_connection.dart`
- `media_remote/lib/features/webrtc/rtc_sender.dart` → dihapus, diganti `peer_session.dart`
- `media_remote/lib/features/signaling/` — tambah `connection_manager.dart`, `server_connection.dart`
- `media_remote/lib/features/webrtc/` — tambah `peer_session.dart`
- Semua UI yang memakai `signalingClientProvider` diperbarui ke `connectionManagerProvider`

### 1B. Stream sharing antar banyak PC

Satu `MediaStream` (dari kamera/layar) harus dikirim ke semua `PeerSession` tanpa encode ulang di sisi Dart. Setiap `PeerSession` memanggil `pc.addTrack(track, stream)` dengan **track yang sama** — libwebrtc menangani encode per-PC di native layer.

**Resolusi adaptif berdasarkan jumlah PC:**

```dart
int adaptiveWidth(int pcCount, ResolutionPreset preset) {
  if (preset != ResolutionPreset.auto) return preset.width;
  if (pcCount <= 2) return 1280; // 720p
  if (pcCount <= 4) return 960;  // ~540p
  return 640;                     // 480p (5+ PC)
}
```

### 1C. Daftar PC tersimpan (SQLite)

- Saat pairing berhasil, simpan server ke `saved_servers` (host, port, name, pin, os, mac).
- `DiscoveryScreen` menampilkan: (1) bagian "PC Tersimpan" dari SQLite, (2) bagian "Ditemukan di Jaringan" dari mDNS.
- PC tersimpan bisa dihubungi tanpa PIN ulang (pakai token yang disimpan; kalau expired, pakai PIN yang disimpan).
- Bisa dihapus dengan swipe.

### 1D. Session store migrasi

`session_store.dart` tetap ada untuk backward compat tapi dibungkus agar membaca dari SQLite. `MemorySessionBackend` di test tetap bekerja.

**Verifikasi:** Test unit: `ConnectionManager` bisa punya 3 koneksi aktif, `PeerSession` bisa addTrack dari stream yang sama, `saved_servers` CRUD. Manual: emulator terhubung ke headless server, putuskan, sambung lagi tanpa PIN.

---

## Tahap 2: UI Android Baru (2 sesi)

**Tujuan:** Layout Android minimalis seperti Zoom, full-screen, back diblokir.

### 2A. Layout baru — 3 layar utama

**1. `DiscoveryScreen` (diperbarui)**

- Daftar PC tersimpan (dari SQLite) + hasil mDNS scan
- Tiap item: nama PC, IP:port, OS icon, status (online/offline)
- Tombol scan QR + input manual
- **Full-screen** (tanpa AppBar besar; status bar transparan)

**2. `DashboardScreen` (baru, menggantikan `HomeScreen`)**

- **Idle state:** Teks besar di tengah menampilkan IP HP (dari `lanAddressProvider`) + jumlah PC terhubung (bisa diklik → daftar PC dengan detail OS, MAC, dll)
- **Sharing state:** Preview besar (kamera/layar) + bar aksi di bawah (STOP, mute, switch camera, resolusi)
- Tombol share: Camera, Screen, Audio, Video File, YouTube
- Status koneksi per PC ditampilkan sebagai chip di atas

**3. `ServerListSheet` (bottom sheet baru)**

- Dipanggil dari dashboard saat klik jumlah PC
- Tiap server: nama, IP:port, OS, MAC address (best-effort), status koneksi, latensi
- Tombol disconnect per server, tombol "Tambah PC" di bawah

### 2B. Kunci navigasi (`PopScope` + lifecycle)

```dart
// Di DashboardScreen saat sedang share:
PopScope(
  canPop: false,
  onPopInvokedWithResult: (didPop, _) {
    if (!didPop) _showStopFirstSnackbar();
  },
  child: ...
)
```

- `WidgetsBindingObserver` di `DashboardScreen`:
  - `paused` → jangan putus koneksi; wakelock sudah aktif
  - `resumed` → refresh state
- **Back button:** saat sharing → tampilkan snackbar "Tekan Stop dulu untuk kembali". Saat idle → kembali ke discovery.

### 2C. Wakelock & foreground service generik

- Tambah `wakelock_plus` (atau `wakelock`) ke `pubspec.yaml` — layar tetap nyala saat share
- Foreground service yang sudah ada (`ScreenCaptureService`) diperluas jadi `MediaForegroundService`:
  - Type `mediaProjection` untuk screen share
  - Type `camera` + `microphone` untuk kamera/mic
  - Notifikasi persisten "NSVC sedang berbagi [kamera/layar/audio]"
  - Saat layar HP mati, service tetap jalan → video tetap dikirim

### 2D. Hapus approval operator (poin 9)

- `AppConfig.autoApproveShowRequest` dipaksa `true` dan UI toggle dihapus
- Semua HP bisa langsung mengoperasikan stage tanpa menunggu persetujuan
- Hapus `show_request`/`show_response` dari flow (tandai deprecated di protocol)

**Verifikasi:** Jalankan di emulator. Back button terblokir saat share. Swipe discovery → dashboard → share screen → STOP → back ke discovery. IP HP tampil di dashboard.

---

## Tahap 3: UI Server Windows + QR (1–2 sesi)

**Tujuan:** Tampilan server keren ala Windows 10, QR besar di tengah layar, info IP/port.

### 3A. Layar utama server — idle state

- **Latar belakang gelap** (`#202020`) dengan QR code **besar** di tengah (≥300×300 piksel)
- QR berisi `nsvc://pair?host=<ip>&port=<port>&pin=<pin>&name=<serverName>`
- Di bawah QR: teks IP:port, nama server, PIN (ditampilkan besar & jelas)
- Di bawah lagi: daftar HP yang terhubung (avatar + nama + status)
- Sidebar akrilik/mica tetap ada untuk navigasi

**File yang diubah:**

- `media_server/lib/ui/shell/app_shell.dart` — QR dari dialog kecil → widget besar di body
- `media_server/lib/ui/pages/` — `home_page.dart` diperbarui, dialog QR dihapus

### 3B. Info perangkat di server

Server mengirim `server_info` saat `hello_ack`:

```dart
SignalMessage.serverInfo(
  os: Platform.operatingSystem,        // 'windows'/'macos'
  name: config.serverName,
  macAddress: await _getMacAddress(),   // best-effort
  version: appVersion,
)
```

MAC address di Windows: `getmac /fo csv /nh` via `Process.run`, ambil baris pertama. Di macOS: `ifconfig en0 | grep ether`. Keduanya best-effort, bisa null.

### 3C. Kontrol jendela dari HP (poin 2)

Pesan `window_command` dari HP → server memproses:

```dart
// Di server, handler window_command:
final wm = WindowManager.instance;
switch (command) {
  case 'minimize': await wm.minimize(); break;
  case 'restore':  await wm.restore(); await wm.focus(); break;
  case 'query':    // kirim state saat ini
}
// Kirim window_state ke HP setelah perubahan
```

Di HP, tombol minimize/restore muncul di `ServerListSheet` per server.

### 3D. Tiap PC unik — port berbeda otomatis

Sudah diimplementasikan di v1 (`kDefaultPort` 45678, fallback +20 port). Yang perlu ditambahkan:

- Server menampilkan port **yang benar-benar dipakai** (bukan config) — sudah dilakukan
- QR berisi port aktual — sudah dilakukan
- Jika user punya 3 PC, masing-masing bisa jalan di 45678, 45679, dst. otomatis

**Verifikasi:** Build & jalankan `media_server` di macOS (dev). QR besar tampil. Emulator scan QR → pair berhasil. Minimize/restore dari emulator. `flutter analyze` bersih.

---

## Tahap 4: Resolusi, Audio 2 Arah & Lifecycle (2 sesi)

**Tujuan:** Kontrol resolusi dari HP, audio 2 arah, dan layar mati tetap jalan.

### 4A. Pemilihan resolusi (poin 11)

UI di `DashboardScreen` — dropdown/chip di bar aksi bawah:

- **Auto** (default) — adaptif berdasarkan jumlah PC
- **480p** — 640×480
- **720p** — 1280×720
- **1080p** — 1920×1080

Implementasi: `resolution_request` dikirim ke semua server yang terhubung. Di HP, `MediaStreamTrack.applyConstraints()` mengubah resolusi capture. Resolusi hardcoded di 3 tempat (`startCamera:132-140`, `startScreen:198-205`, `switchCamera:482-489`) diganti variabel dari state.

### 4B. Audio 2 arah (poin 12)

**Alur:**

1. HP: tombol "Talkback" (default OFF) di bar aksi
2. HP mengaktifkan → kirim `talkback_offer` ke server yang dipilih
3. Server: terima offer → buat answer → kirim `talkback_answer`
4. Server menambah audio track dari mic-nya (atau audio output) ke PC yang sudah ada
5. HP: `onTrack` menerima audio dari server → route ke speaker (bukan earpiece)
6. Volume HP di-silent-kan secara default saat share (audio hanya keluar di server), tapi tombol talkback mengaktifkan komunikasi 2 arah

**File baru:**

- `media_remote/lib/features/webrtc/talkback_receiver.dart` — handle `onTrack`, route audio
- `media_server/lib/features/webrtc/talkback_sender.dart` — capture mic server, kirim ke HP
- Perubahan di `peer_manager.dart` (server) dan `peer_session.dart` (remote)

**Audio routing di HP:**

```dart
// Saat share aktif, volume HP silent:
await Helper.setSpeakerphoneOn(false); // earpiece, tapi suara hanya di server
// Saat talkback ON:
await Helper.setSpeakerphoneOn(true);  // speaker, bisa dengar audio dari server
```

### 4C. Layar mati tetap jalan (poin 12)

- `MediaForegroundService` (dari Tahap 2C) menjaga proses tetap hidup
- `WakeLock.enable()` saat share dimulai — bisa dikonfigurasi user
- `WidgetsBindingObserver.didChangeAppLifecycleState`:
  - `inactive`/`paused` → **jangan** stop stream, hanya log
  - `detached` → stop semua stream, disconnect
- Notifikasi foreground service tetap tampil saat layar mati

### 4D. Volume & audio routing

- Saat share video file: audio dikirim lewat WebRTC, HP di-mute (volume media → 0 via platform channel)
- Server memutar audio dari track WebRTC → keluar di speaker/monitor PC
- Tombol di HP untuk toggle "Audio di HP juga" (default OFF)

**Verifikasi:** Share screen dari emulator → ubah resolusi → verifikasi constraint berubah. Talkback: test unit untuk flow offer/answer. Layar mati: `adb shell input keyevent KEYCODE_POWER` → cek stream tetap jalan via logcat.

---

## Tahap 5: Polish & Integrasi (1 sesi)

**Tujuan:** Integrasi semua tahap, bug fixing, update docs.

### 5A. Integrasi end-to-end

- Test multi-PC: emulator → 2 headless server → verifikasi stream dikirim ke keduanya
- Test reconnect: putuskan satu server, HP otomatis coba sambung ulang, PC tersimpan tetap ada
- Test lifecycle: share → layar mati → nyala lagi → masih share

### 5B. Update dokumentasi

- `docs/01-requirements.md` — tambah requirement multi-PC, hapus "di luar scope"
- `docs/03-protocol.md` — tambah semua pesan baru
- `docs/11-roadmap.md` — perbarui status
- `CLAUDE.md` — tambah `sqflite`, `wakelock_plus` ke stack
- `TODO.md` — perbarui progress

### 5C. Test suite baru

- `connection_manager_test.dart` — 3 koneksi simultan, disconnect satu, broadcast stream
- `saved_servers_test.dart` — CRUD SQLite, migrasi dari `session_store`
- `peer_session_test.dart` — addTrack ke banyak PC dari satu stream
- `resolution_test.dart` — constraint berubah sesuai preset
- `talkback_test.dart` — flow offer/answer/ice audio 2 arah
- Semua test yang ada diperbarui (port, provider name, dll)

---

## Ringkasan dependensi baru

| Paket                | Tujuan                       | App    |
| -------------------- | ---------------------------- | ------ |
| `sqflite`          | Database PC tersimpan        | remote |
| `path` (sudah ada) | Path database                | remote |
| `wakelock_plus`    | Layar tetap nyala saat share | remote |

**Tidak ada dependensi ke internet atau cloud.** Semua berjalan di LAN.

## Urutan eksekusi

```
Tahap 0 ──→ Tahap 1 ──→ Tahap 2 ──→ Tahap 3 ──→ Tahap 4 ──→ Tahap 5
(shared)    (multi-PC)  (UI HP)     (UI server)  (resolusi)   (polish)
 1 sesi      2-3 sesi   2 sesi      1-2 sesi     2 sesi       1 sesi
```

Tiap tahap menghasilkan app yang bisa dijalankan dan diuji. Total estimasi: **9–12 sesi kerja**.

---

## Sesi 11 Nov 2026 — Windows, audio banyak PC, navigasi HP

Lima fase dikerjakan berurutan. Semua diverifikasi dengan `flutter analyze` +
`flutter test` per paket.

### Fase A — Layar hitam server (selesai)

Akar masalah dan perbaikan:

| Akar masalah | Perbaikan |
|---|---|
| `StageSync.onSourceAdded` memanggil `OutputManager.enable()` pada **setiap** sumber; dengan satu monitor jendela dipindah ke layar itu sendiri → dashboard hilang, terlihat hitam | `OutputManager.autoEnable()` hanya membuka output bila ada **≥2 monitor**; satu monitor tetap menampilkan dashboard |
| `enable()` membuka fullscreen walau Program kosong | `programHasContent` guard + log "Output ditolak: Program masih kosong" |
| `OutputManager._log` memanggil `ref.read` setelah provider dibuang → `UnmountedRefException` (penyebab 2 test `youtube_wallpaper_test` gagal) | logger di-cache saat `build()`, `ref.mounted` dicek setelah setiap `await` |
| `OutputView` hanya kanvas hitam saat Program kosong | placeholder "Program kosong / Belum ada sumber di layar ini" |
| `main.dart:_setupWindow()` tanpa penanganan error | try/catch per langkah; kegagalan acrylic/window_manager tidak lagi memblokir `runApp` |
| Restore dari HP tidak keluar dari mode output | `WindowCommandHandler` menonaktifkan output lebih dulu saat `restore` |
| `_OutputToggle` RenderFlex overflow (2 test gagal) | command bar memakai `SingleChildScrollView` horizontal + `maxWidth` |

### Fase B — Share mikrofon berdiri sendiri dihapus (selesai)

- `shared/lib/src/protocol.dart`: `StreamKind.mic` dan `ContentType.mic` dihapus. **Perubahan protokol** — `docs/03-protocol.md` dan kedua `test/protocol_test.dart` (server + remote, tetap identik) diperbarui pada perubahan yang sama. Test baru: `stream_started` dengan `kind: "mic"` ditolak, `StreamKind.values == [screen, camera]`.
- Remote: tombol **Mikrofon** dihapus, `startMic()` dihapus dari `PeerSessionManager` dan `RtcSender`, `MediaShareMode.mic` dihapus, mode `mic` di `ScreenCaptureService.kt` dihapus, `capabilities.mic` tidak dikirim lagi.
- Server: `contentTypeOf`, `stage_actions`, `ConnectedDevice`, `DevicesPage`, `QualityManager` tidak lagi menangani mic.
- **Yang tetap ada:** audio mikrofon sebagai track tambahan pada share layar/kamera (`withMic`), foreground service tipe `microphone` untuk kasus itu, dan talkback server→HP.

### Fase C — Suara berkas di setiap PC (selesai)

- Upload dari HP memang sudah dikirim ke **semua** PC, tetapi berkas tidak pernah ditampilkan → tidak ada suara. Sekarang `UploadService` di server memanggil `_autoShow` (pola yang sama dengan YouTube/Web): berkas langsung masuk Program + output, sehingga tiap PC memutar salinannya sendiri.
- `RemoteFile` menyimpan `serverId`; tombol **Minta tampil** memakai `ShowRequestNotifier.sendTo(serverId, ...)` karena setiap PC memberi `fileId` berbeda.
- Mixer audio server kini juga mengatur berkas (`SlotPlayerPool.activeSourceIds` + `setSourceVolume`), bukan hanya renderer WebRTC.

### Fase D — Bottom navigation HP (selesai)

- `MainNavScreen` baru: 5 tab — **Daftar PC, Bagikan, Kontrol Studio, Media, Pengaturan**. Tab awal Bagikan.
- `DashboardScreen` dipecah: isinya menjadi `ShareScreen` (tab Bagikan); kerangka (ConnectionBar, nav, PopScope, wakelock, lifecycle) pindah ke `MainNavScreen`.
- Tab **Daftar PC** (`ServersScreen`) memindahkan isi `ServerListSheet` menjadi layar penuh.
- Tab **Media** (`MediaScreen`) menggabungkan sub-tab File dan YouTube & Web (`UploadScreen`/`LinkScreen` dapat mode `embedded`).
- Tab **Pengaturan** (`SettingsScreen`): resolusi, skala output, mikrofon saat berbagi, putuskan semua PC, info versi.
- Bottom nav **tetap tampil saat berbagi**; tombol Stop ada di tab Bagikan. Back: snackbar saat berbagi, kembali ke tab Bagikan dari tab lain.

### Fase E — Windows hardening (selesai)

- `_applyWindowsEffect()` memakai rantai fallback **mica → acrylic → solid** dengan try/catch per efek. Mica hanya dicoba pada build ≥ 22000; efek yang gagal tidak lagi meninggalkan jendela transparan/hitam.
- `_setupWindow()` tidak lagi melempar bila `waitUntilReadyToShow` gagal (jendela tetap di-`show`).
- Verifikasi build Windows tetap lewat CI (`build windows`); checklist manual baru ada di `docs/12` bagian **W/A/S/N**.

### Status test

| Paket | Sebelum | Sesudah |
|---|---|---|
| `media_remote` | 160 lulus | **163 lulus, 0 gagal** (+`main_nav_test.dart`) |
| `media_server` | 198 lulus, 4 gagal | **209 lulus, 0 gagal** (+`output_manager_test.dart`, +auto-show upload) |

Dokumen diperbarui: `docs/01` (aktor & FR-20, batasan mic), `docs/03` (enum, `hello`, catatan v2),
`docs/09` (MainNav 5 tab), `docs/10` (test & checklist rilis), `docs/12` (checklist Windows/audio/black screen/nav).

---

## Sesi berikutnya — sisa gap dari review (selesai)

Yang dikerjakan setelah daftar "yang belum" disepakati:

### 1. Kontrol playback berkas antar-PC (sinkronisasi)

- Handler `control` akhirnya diimplementasikan: `media_server/lib/features/player/media_control_service.dart`
  (pesan `control` memang sudah ada di protokol & docs, tapi tidak pernah ada handlernya).
  Aksi: `play`, `pause`, `stop`, `seek`, `volume`, `mute`, `loop`, **`playAt`**.
- `playAt` = playback **serempak**: pengirim memberi waktu absolut (detik Unix) saat posisi 0
  harus tampil; tiap server menghitung selisih terhadap jam lokalnya lalu seek — PC yang menerima
  pesan lebih telat tetap menampilkan bingkai yang sama. Dinyatakan di `docs/03-protocol.md`.
- `SlotPlayerPool` ditambah `play/pause/stop/seek/setSourceMuted/setSourceLoop` (loop = `PlaylistMode.single`).
- Remote: `media_remote/lib/features/media/media_sync_service.dart` — `RemoteFileGroups`
  (mengelompokkan berkas per **nama+ukuran+pengirim**; satu berkas di N PC = satu kelompok dengan
  `fileId` per server) + `MediaSyncService.sendToGroup/playAtGroup`.
- UI tab Media → File: tile **dikelompokkan** (`_RemoteFileGroupTile`) — sebelumnya satu berkas
  tampil N kali (satu per PC). Tombol: "Minta tampil" (semua PC), "Putar serempak", Jeda, Ulang.

### 2. Auto-show tidak lagi menendang tayang live

- `StageController.showAdditive(sourceId)` baru: sumber baru masuk slot pertama, sumber lama
  tetap tampil, layout menyesuaikan (1→single, 2→side_by_side, dst). Idempoten untuk sumber sama.
- `ContentStageActions.showAdditive` dipakai auto-show **upload, YouTube, dan Web** — operator yang
  sedang menyiarkan kamera HP tidak kehilangan tayangnya karena ada berkas/link baru masuk.
- Auto-show live stream (FR-132, `autoShowSources`) tetap mengganti penuh — perlu keputusan produk
  bila ingin diubah juga.

### 3. Pengaturan persisten + wiring mikrofon (bug nyata ditemukan)

- Baru: `media_remote/lib/features/settings/` — `settings_model.dart` (`RemoteSettings`),
  `remote_settings.dart` (`SettingsStore` via `SessionStore`, `SettingsController`).
- Tab Pengaturan dan selector resolusi/skala di tab Bagikan kini keduanya membaca/menulis
  `settingsControllerProvider` (sebelumnya selector Bagikan menulis state runtime saja — hilang saat app ditutup).
- **Bug yang ditemukan & diperbaiki:** `startScreen({withMic = false})` dan `startCamera({withMic = true})`
  hardcode — switch "Mikrofon saat berbagi" tidak pernah berpengaruh. Sekarang default `withMic`
  diambil dari state (`state.micEnabled`), dan `setMicEnabled` **selalu** mencatat maksud user
  (sebelumnya early-return tanpa track aktif, jadi pilihan tidak tersimpan untuk share berikutnya).
  Preset resolusi juga mengirim `resolution_request` ke server via `setResolution`.
- `SessionStore` dapat API umum `getString/setString/getBool/setBool` untuk keperluan pengaturan.

### 4. Dedupe Daftar PC vs ServerListSheet

- Widget bersama baru: `media_remote/lib/ui/widgets/connected_servers_list.dart` (`ConnectedServersList`)
  — tile PC (status, transport, ping, badge OPERATOR, minimize/restore window, putus) + state kosong.
- `ServersScreen` (tab) dan `ServerListSheet` (sheet) sekarang hanya kerangka; isi daftar satu sumber,
  jadi tidak bisa beda tingkah laku. Sheet punya tile minimize/restore yang sebelumnya hilang di tab.
- Tombol "X PC Terhubung" yang redundan di `_SharingView` dihapus (kartu "N PC" di idle view +
  tab Daftar PC sudah cukup).

### 5. Test baru

| File | Isi |
|---|---|
| `media_server/test/stage_controller_test.dart` (+3) | `showAdditive` tanpa menendang, layout auto, idempoten |
| `media_remote/test/media_sync_test.dart` (baru, 4) | grouping berkas: satu kelompok multi-PC, nama sama ukuran beda terpisah, pengirim beda terpisah, kosong |
| `media_remote/test/servers_settings_test.dart` (baru, 8) | tile PC + aksi per server; ServerListSheet identik dengan tab; pengaturan tersimpan/dimuat/diterapkan (resolusi, skala 50%, mic) |
| `media_remote/test/peer_session_test.dart` (1 diubah) | `setMicEnabled` tanpa stream **tetap mencatat** maksud user (perilaku baru) |

### Status test

| Paket | Sebelum sesi | Sesudah sesi |
|---|---|---|
| `media_remote` | 163 lulus | **175 lulus, 0 gagal** |
| `media_server` | 209 lulus | **212 lulus, 0 gagal** |
| `flutter analyze` (shared/server/remote) | bersih | **bersih** |

Dokumen diperbarui: `docs/01` (FR-134..137), `docs/03` (`playAt`), `docs/04` (file baru remote+server),
`docs/09` (Media grouped + kontrol sinkron, Pengaturan persisten), `docs/10` (test matrix),
`docs/12` (A6–A9, N7–N9).

### Sisa (perlu keputusan/verifikasi, tidak bisa dari macOS ini)

- Verifikasi manual `docs/12` W/A/S/N di Windows + HP asli; CI Windows/Android butuh push.
- Sync playback presisi: selisih jam antar PC bisa detik-an bila NTP tidak jalan; `playAt` tidak mengkompensasi
  latency jaringan (±puluhan ms di LAN — cukup untuk audio/video non-kritikal).
- `control` dari HP role `source` ditolak server (forbidden) — tile tetap tampil untuk semua HP;
  bila mengganggu, sembunyikan tombol playback untuk non-operator.
- `ServersScreen`/`SettingsScreen` belum punya test layout overflow lanjutan (sudah ada smoke test).

---

# NSVC v3 — Skala 100 PC (LAN only)

Branch: `feat/scale-100-pc`. Rencana lengkap: `.claude/plans/scale-100-pc.md`.
Dokumen desain: [`docs/13-scale-100-design.md`](docs/13-scale-100-design.md).
Hasil load/chaos test: `docs/14-scale-load-test-results.md` (Stage 7).

## Keputusan

| Topik | Keputusan |
|---|---|
| Opsi A — hub/relay PC, re-encode app-level (Flutter/Dart) | **Dipakai** |
| Opsi B — SFU native (LiveKit/mediasoup/ion-sfu) | **Ditunda** — revisit setelah Stage 7 |
| Opsi C — RTP multicast LAN (IGMP) | **Ditolak** sebagai jalur utama |
| Fan-out default | 20 anak per node (rentang 16–25) |
| Kedalaman maks 100 PC | 3 lapis node (1 hub + 5 sub-relay + 94–100 leaf) |
| Pemilihan hub (Stage 2) | Manual via toggle UI server; backup hub di-pin manual (Stage 4). Election dinamis berbasis beban **ditunda** |
| Paddle bottleneck (Stage 8) | Fan-out **chunked** per batch + batas encoder per link (`maxBitrate` + `scaleResolutionDownBy`). Opsi B (SFU native / zero-copy) tetap **ditunda** |

**Koreksi penting:** `flutter_webrtc ^1.6.3` tidak punya primitive forwarding
RTP — tidak ada Insertable Streams / `RTCRtpScriptTransform` / akses
`RtpSender` level paket. `addTrack(remoteTrack)` ke PC kedua **selalu** lewat
encoder lagi. Jadi hub **tetap re-encode**; yang tercapai adalah HP encode 1×,
bukan zero-copy. Opsi B tetap layak sebagai stage lanjutan (ganti mesin
forwarding), bukan ditolak selamanya.

## Status stage

- [x] Stage 0 — Dokumen desain + perbandingan ✅ (2026-11-11)
- [x] Stage 1 — Protokol v2 (`protocolVersion` 1 → 2, `RelayRole`, pesan relay/topology) ✅ (2026-11-11)
- [x] Stage 2 — Hub tunggal, 1 HP → 8 PC (`RelayManager` + `hub_selector`) — implementasi ✅ (2026-11-11), **penerimaan fisik TIDAK TERUJI**
- [x] Stage 3 — Tree bertingkat 1 → 100 (`topology_builder`) — implementasi ✅ (2026-11-11), **tree fisik TIDAK TERUJI**
- [x] Stage 4 — Failover hub < 3 s (`hub_election`, `hub_failover`) — implementasi ✅ (2026-11-11), **failover fisik TIDAK TERUJI**
- [x] Stage 5 — Upload berantai (checksum + `Range` + pull token) — implementasi ✅ (2026-11-11), uji beban lokal 2–9 proses ✅ (lihat `tool/scale_probe.dart`), **DoD fisik (500 MB → 100 PC, resume, wall-clock LAN) TIDAK TERUJI**
- [x] Stage 6 — UI 100 PC + rate limiting + observability (`BroadcastLimiter` + `BroadcastDispatcher`, ping bergilir, batch connect, halaman Topologi) — implementasi ✅ (2026-11-11), **beban 100 PC nyata TIDAK TERUJI**
- [x] Stage 7 — Load test & chaos test (`tool/load_test_runner.dart` + `tools/load_test.sh` + `tools/verify.sh`) — signalling & chaos dijalankan di satu mesin ✅ (2026-11-12), **syarat media/100 PC fisik TIDAK TERUJI** → `docs/14-scale-load-test-results.md`
- [x] Stage 8 — Fan-out chunked + audio HP masuk ke server (`relay_fanout.dart` + `_ensureMicTrack` + `rebindSource`) — implementasi ✅ (2026-11-12), **performa & audio nyata TIDAK TERUJI** → `docs/13-scale-100-design.md` §17

### Stage 1 — Protokol v2 (selesai 2026-11-11)

- `protocolVersion` **1 → 2**. APK & server lama tidak bisa saling bicara —
  keduanya harus diperbarui bersamaan (risiko #5 di bawah sekarang berlaku).
- `MessageType` v3: `topology_update`, `relay_offer`, `relay_answer`,
  `relay_ice`, `hub_failover`, `hub_elect`, `hub_heartbeat` (dua terakhir
  direservasi sekarang supaya Stage 4 tidak perlu bump versi lagi).
- Enum `RelayRole { none, hub, subRelay('sub_relay'), leaf }` + `fromWire`.
- `ErrorCode`: `HUB_UNREACHABLE`, `TOPOLOGY_CONFLICT`.
- Validasi payload untuk ketujuh type baru + factory di
  `shared/lib/src/protocol.dart`.
- Server (`signaling_hub.dart`): klien v1 dibalas `UNSUPPORTED_VERSION`
  **memakai amplop v1** (`_peekVersion`) supaya APK lama tetap bisa membaca
  pesannya, lalu koneksi ditutup.
- Remote (`server_connection.dart`): `versionRejected` + pesan
  "Versi tidak cocok — perbarui APK dan server."; **tidak** retry otomatis
  (baik saat server mengirim `error UNSUPPORTED_VERSION` maupun saat decode
  amplop versi lain gagal).
- `docs/03-protocol.md`: amplop `v: 2`, tabel enum/pesan baru, bagian
  **Hub/Relay Topology** (mermaid handshake + payload per pesan + error baru),
  dan "satu `RTCPeerConnection` per **link**" (bukan per device).
- Test: `media_server` **229 lulus**, `media_remote` **193 lulus**
  (+17 / +18 dari baseline 212 / 175). `flutter analyze` bersih di
  `shared`, `media_server`, `media_remote`.

### Stage 2 — Hub tunggal, 1 HP → 8 PC (implementasi 2026-11-11)

Status: **kode selesai + uji unit hijau; penerimaan fisik TIDAK TERUJI**
(tidak ada PC kedua/Windows di sesi ini, media WebRTC tidak jalan di
`flutter test`).

- Server `features/relay/relay_manager.dart`: hub memakai **satu**
  `MediaSource` hasil decode `PeerManager`, membuka `RTCPeerConnection` per
  anak, `addTrack` semua track, kirim `relay_offer` + `relay_ice`, jawab
  `relay_answer` + `relay_ice`. Batas `maxRelayLeaves` (default 8, 1–25);
  anak yang `failed` tidak dicoba ulang sampai HP melapor daftar baru.
  `_syncLinks` diserialisasi supaya dua pemanggil bersamaan tidak membuat
  link ganda.
- Server `features/relay/relay_leaf.dart`: leaf menerima `relay_offer`,
  memverifikasi `to` terhadap `ip:port` / `hostname:port` /
  `hostname.local:port`, menjawab, lalu mendaftarkan stream masuk sebagai
  sumber live (`relay-<ip>_<port>:relay:<streamId>`) → `content_registry` +
  `stage_sync.onSourceAdded` (auto-show seperti sumber HP).
- Server `features/relay/relay_identity.dart`: identitas `ip:port` memakai
  `boundPort` (bukan `cfg.port`).
- Config/UI: `relayHubEnabled` (default **mati**), `maxRelayLeaves`; toggle
  "Jadikan PC ini hub relay" + slider di halaman Jaringan, berlaku setelah
  Simpan. `maxRelayLeaves` **berbeda** dari `maxStreams`.
- Remote `features/webrtc/hub_selector.dart`: PC menerima
  `topology_update{role: hub}` (dikirim ulang setiap HP terautentikasi),
  lalu hanya membuka 1 `PeerSession` ke hub; `topology_update{role: none}`
  mengembalikan ke mesh. HP meneruskan `relay_offer`/`relay_answer`/
  `relay_ice` antar PC lewat field `to` dan menulis ulang `from`/`to`
  memakai `serverId` yang ia kenal (IP vs hostname mDNS).
- Remote `peer_session_manager.dart`: `_targets()` + `_reconcileSessions()`
  menutup sesi non-target dan membuat ulang PC saat reconnect;
  `capture_sizing.effectiveEncodeTargets()` membuat resolusi adaptif tidak
  turun karena jumlah PC saat relay aktif.
- Protokol: `relay_offer` mendapat field opsional `kind`; ketiga pesan relay
  mendapat `from`/`to` opsional. **Tidak** menaikkan `protocolVersion`
  (field opsional, klien lama mengabaikan).
- Test: `media_server` **242 lulus**, `media_remote` **210 lulus**
  (+13 / +17 dari Stage 1). `flutter analyze` bersih di 3 paket.

**Penyimpangan / deviasi Stage 2:**

1. HP menjadi relai signaling untuk pesan relay (PC tidak punya kanal ke PC
   lain). Ini tidak ada di teks rencana; didokumentasikan di
   `docs/03-protocol.md` + `docs/13` §11.
2. Daftar kandidat leaf dikirim HP lewat `topology_update{role: none,
   childIds}`, bukan diisi manual di UI server.
3. Leaf menerima otomatis selama bukan hub (belum ada opt-in per-PC).
4. Hanya **satu sumber** yang direlay (target Stage 2: 1 HP). Sumber kedua
   diabaikan dengan peringatan sampai Stage 3.
5. Test `PeerSessionManager._sessions.length == 1` dari rencana tidak bisa
   dijalankan tanpa WebRTC native; yang diuji adalah `sessionTargets()`
   (pure) + `relayTarget()`.

**Yang benar-benar terverifikasi di sesi ini (bukan bukti media):**

- `flutter analyze` bersih di 3 paket; `flutter test` 242 / 210 lulus.
- Smoke runtime macOS dari build yang berisi kode Stage 2
  (`tool/headless_server.dart`): server hidup di mode mesh
  (`relayHubEnabled=false`) **dan** mode hub (`true`), config baru
  terbaca/tertulis, tidak ada unhandled exception saat
  `RelayManager.attach()` + `start()`. Smoke ini hanya membuktikan wiring
  hidup, **bukan** video tampil.

**TIDAK TERUJI (jangan diklaim lulus):**

| Butir | Alasan |
|---|---|
| 2–3 PC nyata menampilkan video | butuh ≥ 2 mesin + media WebRTC native |
| CPU hub fan-out 8 | mesin uji kedua tidak ada; belum diukur sama sekali |
| `addTrack` track hasil `onTrack` ke PC lain | native libwebrtc; Dart hanya `invokeMethod('addTrack', {trackId, streamIds})` (flutter_webrtc 1.6.3) — tidak ada jaminan remote track diterima. Risiko #7: kalau ditolak, perlu penerusan frame |
| Jalur signaling relay saat runtime | **nol** test otomatis untuk `RelayManager._onTopology/_createLink`, `RelayLeaf._onOffer`, `HubSelector.forwardRelay` (termasuk tulis ulang `from`/`to`), dan `PeerSessionManager._reconcileSessions`. Yang diuji hanya fungsi murni + serialisasi protokol |
| Mesh default (relay mati) setelah refactor | `_reconcileSessions` mengubah jalur default; unit test hanya state/stop, media mesh belum dijalankan ulang secara fisik |
| Toggle + slider relay di UI Jaringan | belum ada widget test; yang diuji hanya validasi angka di `NetworkDraft` |

### Stage 3 — Tree bertingkat 1 → 100 (implementasi 2026-11-11)

Status: **kode selesai + uji unit hijau; tree fisik 100 PC TIDAK TERUJI**
(satu sesi, tanpa 100 proses headless/PC kedua).

- Protokol: `topology_update` mendapat `from`/`to` opsional + `childOwners`
  (anak → `deviceId` HP penerus) dengan validasi. Tidak menaikkan
  `protocolVersion`.
- Server `features/relay/topology_builder.dart` (baru, murni): laporan tiap
  HP → adjacency (`hub↔PC`; `PC↔PC` hanya bila satu HP melihat keduanya) →
  BFS deterministik dengan `fanOutMax` → `RelayTopology` + `TopologyNode`
  (`parentId`, `childIds`, `childOwners`, `tier`, `role`) + `ownerByNode`.
- Server `features/relay/relay_topology.dart` (baru): state penugasan PC ini,
  `topologyNodeFromMessage` (validasi role ↔ anak, tier, jumlah anak, HP
  penerus), controller + provider.
- Server `relay_manager.dart` (refactor): hub menyimpan laporan per HP,
  membangun tree saat laporan berubah, mengirim penugasan **beralamat** per
  node lewat HP pelapor, dan hanya fan-out ke `childIds` sendiri. Sub-relay
  memakai stream dari induk sebagai sumber fan-out. Link ditutup bila anak
  atau HP penerus berubah.
- Server `relay_leaf.dart`: validasi `from == parentId` setelah penugasan;
  link dari induk lama ditutup; stream diteruskan ke `RelayManager`.
- Remote `hub_selector.dart`: penugasan beralamat diteruskan, tidak mengubah
  hub HP; laporan tanpa peer memakai `fanOutMax: 1` (protokol menolak 0).
- Config/UI: `maxRelayLeaves` = fan-out per node, default **20** (1–25);
  status hub menampilkan PC/kedalaman/link, status node menampilkan
  role/tier/induk/anak.
- Test: `topology_builder_test.dart` (21), `relay_topology_test.dart` (14),
  protokol (2 baru × 2 app), `hub_selector_test.dart` (+2). Total
  `media_server` **279 lulus**, `media_remote` **214 lulus**; analyze bersih
  3 paket.

**Penyimpangan / deviasi Stage 3:**

1. Tree dibangun dari **laporan HP** (clique per HP), bukan daftar PC
   terhubung yang netral. PC yang tidak pernah dilihat HP yang sama dengan
   node lain bisa `unassigned` — dicatat eksplisit, bukan disembunyikan.
2. `childOwners` ditambahkan ke wire; tanpa itu sub-relay tidak tahu HP mana
   yang meneruskan sinyal ke anaknya.
3. Penugasan tetap dihitung hub dan dikirim beralamat; node tidak menghitung
   topologi sendiri.
4. Satu sumber per node masih berlaku (multi-sumber belum masuk).
5. Dua hub belum diselesaikan — PC yang menganggap dirinya hub mengabaikan
   penugasan; `TOPOLOGY_CONFLICT` masuk Stage 4.
6. Identitas `parentId`/`from` bergantung pada HP yang sama melaporkan dan
   meneruskan; alias IP vs hostname antar-HP belum diselesaikan.
7. Tidak ada pesan "keluar" untuk node yang hilang; anak mendapat induk baru
   dan menutup link lama, tetapi node lama bisa mengirim sampai link gagal.

**TIDAK TERUJI (jangan diklaim lulus):**

| Butir | Alasan |
|---|---|
| 100 `headless_server` membentuk tree, fan-out terukur ≤ 25 | butuh 100 proses/mesin; fan-out baru diuji sebagai fungsi murni |
| p95 latensi HP → leaf terdalam | butuh media WebRTC nyata; belum ada angka |
| Matikan 1 sub-relay → hanya subtree hilang, reflow | butuh tree fisik; reflow baru diuji murni |
| Video lewat hub → sub-relay → leaf (2 re-encode) | `addTrack` track hasil `onTrack` masih risiko native |
| Pengiriman penugasan hub → HP → PC | nol test runtime `_sendAssignments`, forwarding `topology_update` oleh HP, dan `_onTopology` beralamat |
| Konflik dua hub / failover | Stage 4 |
| Panel topologi UI | Stage 6 |

### Stage 4 — Failover hub < 3 s (implementasi 2026-11-11)

Status: **kode selesai + uji unit hijau; failover fisik TIDAK TERUJI**
(kill hub saat streaming tidak dijalankan; tidak ada PC kedua/Windows).

- Shared `lib/src/hub_failover.dart` (baru): satu sumber aturan untuk kedua
  sisi — `kHubHeartbeatInterval` 500 ms, `kHubHeartbeatTimeout` 1,5 s
  (`kHubMissedHeartbeats` 3), `kHubWatchdogInterval` 200 ms,
  `kHubFailoverGraceMs` 0; `HubEndpoint` (`host:port`, parse + normalize,
  IPv6 tidak didukung); `resolveHubConflict`/`hubConflict` (id terkecil
  menang); `HubHeartbeatMonitor` (waktu diinjeksi, `expired`, `start`,
  `reset`); `failoverTarget`.
- Protokol: `topology_update.backupId` opsional (`host:port`). Tidak menaikkan
  `protocolVersion`.
- Server `features/relay/hub_election.dart` (baru): re-export aturan shared +
  `isSelfHubId` (alias IP/hostname/`.local`) dan `announcedBackupId`.
- Server `relay_manager.dart`: `isHub = !suppressed && (config || forced)`;
  timer `hub_heartbeat` 500 ms (`loadPct` **0** — belum diukur); handler
  `hub_failover` → `promoteToHub()` (runtime, config tidak berubah); handler
  `error{TOPOLOGY_CONFLICT}` → `standDown()`; `backupId` diumumkan di
  broadcast role hub; flag promosi/penurunan di-reset hanya saat toggle hub
  berubah atau server berhenti; `onBecameHub` menutup link masuk di
  `RelayLeaf`.
- Server config/UI: `relayBackupHubId` + validasi `host:port`; field
  "Backup hub (failover)" muncul saat toggle hub aktif; status hub
  menampilkan promosi/penurunan konflik + `backupId`; perbandingan toggle
  memakai `isConfigHub` supaya hub hasil failover tidak dilaporkan
  "perlu Simpan".
- Remote `hub_selector.dart`: `hub_heartbeat` hanya dicatat dari hub aktif;
  watchdog 200 ms → `checkHeartbeatTimeout` → `failoverTarget` → kirim
  `hub_failover` ke backup yang terhubung; tanpa backup / backup tak
  terhubung → mesh; `backupId` disimpan; konflik dua hub → kirim
  `error{TOPOLOGY_CONFLICT, winnerHubId, loserHubId}` ke yang kalah; alias
  `backupId` dicocokkan lewat `HubEndpoint.normalize` + `serverName`.
- Test: `hub_election_test.dart` (26), `hub_selector_test.dart` (+10),
  protokol (3 baru × 2 app). Total `media_server` **308 lulus**,
  `media_remote` **227 lulus**; analyze bersih 3 paket.

**Penyimpangan / deviasi Stage 4:**

1. Re-offer memakai **sesi media baru**, bukan ICE restart seperti teks
   rencana: sesi ke hub lama tidak bisa dipakai setelah hub berganti.
2. Backup dipilih manual; election dinamis (`hub_elect`, `loadPct`) ditunda.
   `loadPct` selalu 0 supaya tidak ada angka palsu.
3. `graceDeadlineMs` selalu 0 dan belum dipakai penerima (reserved).
4. Deteksi memakai waktu dinding, bukan `seq`; `seq` hanya diagnostik.
5. Hub lama yang menyala lagi bisa merebut peran (id terkecil menang) dan
   memaksa backup `standDown` — konsisten lintas HP, tetapi menambah satu
   pergantian. Operator sebaiknya mematikan toggle hub di PC lama.
6. Alias IP vs hostname mDNS untuk `backupId`/`winnerHubId` belum tuntas;
   bila tidak cocok, HP kembali ke mesh.
7. `TOPOLOGY_CONFLICT` diterima dari HP mana pun yang terautentikasi (tanpa
   konsensus/tanda tangan); dicatat di Log dengan `deviceId`. Risiko DoS di
   LAN tepercaya, bukan bug yang disembunyikan.

**Smoke runtime (macOS, headless, 1 proses — bukan bukti media):**

- Hub dari config (`relayHubEnabled: true` + `relayBackupHubId`): klien
  menerima `topology_update{role: hub, backupId: 192.168.1.20:45678}` dan
  `hub_heartbeat{seq: 10, loadPct: 0}`; log `heartbeat hub aktif tiap 500 ms`.
- `error{TOPOLOGY_CONFLICT}` dari klien → log `konflik topologi dilaporkan
  HP; pemenang …`, `heartbeat hub berhenti`, `berhenti menjadi hub — hub
  lain menang`; klien menerima `topology_update{role: none}` (`standDown`
  terbukti di runtime).
- Config `relayHubEnabled: false`, klien mengirim `hub_failover{newHubId:
  self}` → log `hub_failover dari HP: diminta menjadi hub` + `PC ini
  dipromosikan menjadi hub`; klien menerima `topology_update{role: hub}` lalu
  `hub_heartbeat{seq: 1}`. Config di disk tidak berubah.
- Klien smoke dihapus setelah dipakai; tidak ada berkas tambahan di repo.

**TIDAK TERUJI (jangan diklaim lulus):**

| Butir | Alasan |
|---|---|
| Kill proses hub saat streaming → semua leaf tampil < 3 s | butuh 2–3 PC nyata + pengukuran wall-clock |
| Promosi backup **PC lain** (proses berbeda) | smoke hanya satu proses; yang terbukti: `hub_failover` → `promoteToHub` → broadcast di proses itu sendiri |
| Re-parent leaf/sub-relay ke hub baru | butuh tree fisik + media nyata |
| Video tetap mengalir setelah failover | `addTrack` track hasil `onTrack` masih risiko native |
| Dua hub nyata → `TOPOLOGY_CONFLICT` + `standDown` | butuh 2 PC dengan toggle hub menyala (smoke: pesan error dari klien, bukan hub kedua) |
| Deteksi 1,5 s di HP (`HubSelector`) | hanya unit test dengan waktu diinjeksi; smoke memakai klien mentah |
| `hub_heartbeat` 500 ms pada 100 PC | belum diukur; interval hanya konstanta |
| Field "Backup hub" di UI | belum dijalankan di aplikasi; analyze bersih |
| Alias mDNS vs IP untuk `backupId` | butuh dua mesin dengan nama host berbeda |

### Stage 5 — Upload berantai (implementasi 2026-11-11)

Tujuan: HP meng-upload **sekali** ke hub; node menarik dari induknya
mengikuti tree, dengan checksum + resume `Range`. Kode selesai, uji otomatis
hijau, **DoD fisik belum dijalankan** (lihat tabel TIDAK TERUJI).

**Shared**

- `crypto: ^3.0.8` (paket resmi Dart, dipakai hanya untuk SHA-256).
- `shared/lib/src/sha256_hex.dart`: `sha256Hex`, `isSha256Hex`,
  `Sha256Accumulator`, `sha256Stream`.
- `shared/lib/src/file_checksum.dart`: `sha256File` (baca bertahap).
- `protocol.dart`: `file_uploaded` + `checksum/sourceHubId/from/to/pullToken`
  (opsional), `server_info.chainUpload`, `topology_update.chainUpload`.
  `protocolVersion` tetap **2**; build lama mengabaikan field baru.
  Validasi: checksum 64 hex huruf kecil, flag wajib bool.

**Server**

- `StoredFile.checksum` + `sourceHubId`.
- `PullTokenStore`: token per berkas, TTL 1 jam, dicabut saat delete.
- `UploadService`: hash streaming saat menulis chunk; verifikasi `checksum`
  (400 `checksum_mismatch` + hapus; format salah 400 `bad_checksum`);
  `GET /api/files/:id` mendukung `Range` (206/416, `Content-Range`,
  `Accept-Ranges`, `x-nsvc-checksum`) dan auth `x-nsvc-pull-token`.
  Broadcast dipindah ke `UploadChain` (tidak dobel).
- `upload_chain.dart`: `ChainDownloader` (`.part`, resume, verifikasi,
  rename) + `UploadChain` (anak dari `childOwners`, pull token, pesan
  beralamat lewat HP, broadcast).
- `RelayManager.canChainUpload` → `topology_update.chainUpload`;
  `server_info.chainUpload: true`; `UploadChain` di-attach di
  `server_runtime`.

**Remote**

- `ServerConnection.supportsFileChain` dari `server_info.chainUpload`.
- `ConnectionManager.chainSupportByServer`; `file_uploaded` beralamat tidak
  masuk daftar berkas HP.
- `HubSelection.chainUpload`; `HubSelector.forwardFileUpload` meneruskan
  tanpa menulis ulang `from`.
- `planUploadTargets` (murni): chain hanya bila ≥ 2 PC, relay aktif, hub
  siap, hub punya anak, semua PC mendukung. Fallback mesh bila hub menolak
  atau upload ke hub gagal.
- `UploadTask.checksum/note` + `UploadStatus.hashing`; grup berkas memakai
  checksum; UI menampilkan status & catatan cara pengiriman.

**Bukti otomatis**

- `media_server` **362 test lulus** (`flutter test -j 1`), `media_remote`
  **258 test lulus**, `flutter analyze` bersih di 3 paket.
- Test baru: `file_checksum_test` (10), `pull_token_store_test` (7),
  `upload_chain_test` (18), `upload_chain_flow_test` (2, hub asli + HTTP
  nyata), `upload_service_test` server (+10), remote `upload_service_test`
  (16), `hub_selector_test` (+5), `media_sync_test` (+3), kedua
  `protocol_test.dart` (+7 masing-masing → 59).
- `upload_chain_flow_test` membuktikan: hub asli menerima satu upload,
  memverifikasi checksum, membalas `chain:true` + `childCount:2`, mengirim
  dua `file_uploaded` beralamat dengan `from` = id hub, dan pull token itu
  benar-benar dipakai `GET Range` → 206.

**Penyimpangan yang disengaja**

1. Checksum dihitung dalam lintasan baca terpisah (field multipart harus
   diketahui sebelum body); status `hashing` supaya UI tidak terlihat hang.
2. `from` **tidak** ditulis ulang saat HP meneruskan `file_uploaded`
   (berbeda dari sinyal relay) — PC tujuan mencocokkannya dengan `parentId`.
3. Auth tarik memakai token per berkas 1 jam, bukan `sessionToken` (PC tidak
   punya sesi WebSocket).
4. `chainUpload` hub tetap `true` walau tree hanya hub; syarat "punya anak"
   ditegakkan di HP.
5. `server_info.chainUpload` sebagai gerbang versi → campuran versi otomatis
   mesh.
6. `UploadService` tidak broadcast sendiri; `UploadChain` yang melakukannya.

**Uji beban lokal — `media_server/tool/scale_probe.dart` (2026-11-11)**

Skrip baru yang menyalakan 1 hub + N node headless **sungguhan** sebagai proses
di satu Mac, plus satu "HP" palsu (satu `deviceId` untuk semua server, membalas
`ping`, melapor topologi, meneruskan `topology_update{to}` dan
`file_uploaded{to}`, upload multipart, verifikasi checksum tiap node). Ini
**bukan** pengganti DoD fisik: loopback lewat IP LAN `192.168.2.1`, tanpa
Wi-Fi/LAN nyata dan tanpa HP fisik.

```bash
cd media_server
flutter build macos --release -t tool/headless_server.dart
dart run tool/scale_probe.dart --children 8 --fanout 2 --size-mb 64 \
    --mode chain --clients 100 \
    --binary build/macos/Build/Products/Release/media_server.app/Contents/MacOS/media_server
```

Opsi: `--children`, `--fanout` (batas anak tree; 200 = rata), `--size-mb`,
`--mode chain|mesh|both`, `--clients`, `--binary`, `--port-base`, `--pin`,
`--timeout-s`, `--keep`. Skrip preflight port (gagal cepat kalau proses lama
tertinggal) dan memakai port yang benar-benar terikat dari log server.

Hasil build **release** (64 MB, checksum semua node cocok):

| Uji | Upload ke hub | Sebar ke node | Total | CPU hub | CPU node | RSS hub |
|---|---|---|---|---|---|---|
| Chain 5 PC (4 anak), tree rata | 1,10 s (58 MB/s) | 1,08 s | **2,18 s** | 116% | 113% | 157→185 MB |
| Mesh berurutan 5 PC | — | — | **5,92 s** (1,08–1,29 s/PC) | 105% | 106% | 187 MB |
| Chain 9 PC (8 anak), tree rata | ±1,25 s | 2,09 s | **3,34 s** | 133% | 84% | 140→181 MB |
| Chain 9 PC, tree fan-out 2 | ±1,08 s | 2,38 s | **3,46 s** | 105% | 111% | 174→177 MB |
| Chain 5 PC, berkas **128 MB** | 2,21 s (60,9 MB/s) | 2,14 s | **4,34 s** | 112% | 108% | 222→307 MB |
| 100 klien WS idle di hub | hello 100 klien 65 ms | — | — | 28% (idle 5 s) | — | 83→104 MB |

Pembanding build debug (64 MB): chain 5 PC 3,39 s, rata 9 PC 4,87 s (hub
167%), tree fan-out 2 9 PC 6,12 s (hub 161%), RSS 147–332 MB — JIT membuat
angka ini tidak layak dipakai sebagai kapasitas.

Temuan: (1) CPU SHA-256 + tulis disk ±1 core/node adalah biaya dominan, bukan
jaringan; 128 MB tepat 2× (linear). (2) Tree rata membebani hub dengan N
salinan keluar; fan-out 2 memotong CPU hub 133% → 105% dengan tambahan 0,12 s
pada 8 node. (3) Mesh berurutan 2,7× lebih lambat dari chain (5 PC). (4)
Signaling 100 klien WS bukan bottleneck (hello 65 ms, heartbeat tetap
2/detik, hub 28% idle). (5) Tidak ada kebocoran memori.

**TIDAK TERUJI (jangan diklaim lulus):**

| Butir | Alasan |
|---|---|
| Upload 500 MB dari HP ke hub | uji lokal hanya sampai 128 MB; disk mesin uji 2,4 GB tidak cukup untuk 5 salinan 500 MB |
| Penyebaran ke 100 PC | uji lokal hanya 8 node (proses) di satu Mac; 100 PC fisik belum dijalankan |
| Resume saat jaringan putus (bukan simulasi) | `ChainDownloader` diuji dengan transport palsu; flow test hanya satu GET utuh |
| Node di **PC fisik** menarik dari induk | uji lokal memakai 4–8 proses headless di satu Mac (bukan dua mesin/Wi-Fi) |
| Wall-clock & trafik di LAN/Wi-Fi nyata | wall-clock diukur di loopback; trafik LAN nyata tidak diukur |
| Checksum mismatch antara dua PC nyata | hanya transport palsu + satu server |
| Campuran versi nyata (APK Stage 5 + server Stage 4) | hanya unit test gate |
| Dua upload bersamaan dari dua HP | belum diuji; belum ada antrean global |
| Ruang disk & pembersihan `.part` yatim | belum ada kebijakan |
| UI upload di HP (status hashing/note) | analyze bersih; belum dijalankan di perangkat |
| Pull token kedaluwarsa di tengah tarikan besar | TTL diuji sebagai konstanta |

### Stage 6 — UI 100 PC + rate limit + observability (implementasi 2026-11-11)

Tujuan: sisi HP harus bisa menangani **100 PC** (list discovery ringan, batch
connect), server harus tidak kewalahan saat menyiarkan ke 100 PC (rate limit),
dan operator harus bisa melihat topologi + kesehatan edge (observability).
Kode selesai, uji otomatis hijau, **beban 100 PC nyata TIDAK TERUJI**.

**Shared**

- `shared/lib/src/broadcast_limiter.dart` (baru): `BroadcastLimiter`
  (*token bucket*, murni tanpa I/O) + `BroadcastReport`. Dipindah ke `shared/`
  karena HP dan server butuh aturan laju yang sama.

**Server**

- `core/network/broadcast_dispatcher.dart` (baru): antrean FIFO broadcast,
  kirim per batch (≤25) sesuai token bucket, hitung berhasil/gagal/lewat,
  timeout → `skipped`. Tanpa I/O (target + fungsi kirim disuntikkan).
- `core/network/signaling_hub.dart`: `deviceIds({onlyRole})`,
  `broadcastLimited()`, `lastBroadcastReport`, `pendingBroadcasts`.
- `features/network/network_settings.dart`: `config_update` ke semua PC lewat
  antrean.
- `features/upload/upload_chain.dart`: pengumuman `file_uploaded` lewat antrean.
- `features/devices/device_registry.dart`: ping **bergilir** 500 ms × 4 slot
  (interval per PC tetap 2 s, fase disebar); `pingSlot()`/`isPingTurn()` murni.
- `features/relay/relay_link_stats.dart` (baru) + `relay_manager.dart`:
  statistik edge (bitrate/loss/RTT/fps) tiap 2 s per link keluar.
- `ui/pages/topology_page.dart` (baru) + `AppPage.topology`: halaman Topologi
  (ringkasan tree, node berindentasi + statistik edge, antrean broadcast,
  tabel perangkat).

**Remote**

- `features/signaling/remote_broadcast.dart` (baru): antrean broadcast di HP,
  hasil per server dilaporkan ke `ConnectionManagerState.lastBroadcast`.
- `features/signaling/connection_manager.dart`: `ServerTarget`,
  `BatchConnectResult`, `connectMany()` (batch connect + emit state gabungan),
  `broadcast()`/`broadcastAndReport()`.
- `features/signaling/server_connection.dart`: `backoffWithJitter()` — backoff
  1/2/5/10 s + jitter ±20 % (100 HP tidak reconnect serempak).
- `ui/screens/discovery_screen.dart`: `CustomScrollView` + `SliverList.builder`
  (100 PC dibangun lazy), kolom pencarian, multi-pilih tekan-tahan +
  "Hubungkan semua" → `connectMany`.
- `ui/screens/link_screen.dart`: ringkasan broadcast terakhir.

**Bukti otomatis**

- `media_server` **385 test lulus**, `media_remote` **278 test lulus**,
  `flutter analyze` bersih di 3 paket.
- Test baru: `broadcast_limiter_test` (8), `broadcast_dispatcher_test` (8),
  `ping_stagger_test` (7), remote `connect_many_test` (7),
  `backoff_jitter_test` (5), `remote_broadcast_test` (3),
  `discovery_100_test` (4). `discovery_screen_test` lama diperbarui
  (sekarang ada 2 TextField: pencarian + IP manual).

**Aturan rate limit**

| Parameter | Nilai |
|---|---|
| `BroadcastLimiter.maxPerSecond` | 50/detik (burst = 50) |
| `BroadcastDispatcher.batchSize` | 25 |
| Ping | 500 ms × 4 slot = tiap PC tiap 2 s (fase tersebar) |
| Statistik edge | tiap 2 s per link |
| Jitter reconnect | ±20 % |

**Penyimpangan yang disengaja**

1. Rate limit hanya untuk pesan yang menyebar ke semua PC (`config_update`,
   `file_uploaded`, perintah stage dari HP); `stage_snapshot` ke operator
   tetap langsung (latensi operator lebih terasa daripada latensi unduhan).
2. Ping tidak dihapus hanya disebar — interval per PC tetap 2 s.
3. Statistik edge diambil `getStats()` tiap 2 s per link; untuk 100 PC
   fan-out 20 berarti 20 panggilan tiap 2 s (belum diukur pada 100 node).
4. `BroadcastLimiter` dipindah ke `shared/` (semula di `media_server`).
5. Halaman Topologi dipisah dari Stage (lifecycle polling 2 s terpisah).
6. Multi-pilih pakai tekan-tahan, bukan 100 checkbox.

**TIDAK TERUJI (jangan diklaim lulus):**

| Butir | Alasan |
|---|---|
| 100 PC nyata di UI Discovery | diuji dengan 100 `DiscoveredServer` palsu, bukan 100 server mDNS |
| mDNS menemukan 100 PC | pemindaian mDNS tidak dijalankan pada skala 100 |
| Batch connect ke 100 PC nyata | `connectMany` diuji dengan manager palsu |
| Rate limit pada 100 socket nyata | `BroadcastDispatcher` diuji tanpa jaringan |
| Reconnect 100 HP setelah router restart | jitter diuji deterministik (RNG di-inject) |
| Halaman Topologi di desktop | analyze bersih; belum dijalankan/dipihat di aplikasi |
| Statistik edge pada link WebRTC nyata | `parseStats`/`deltaBetween` diuji terpisah; `getStats()` pada link relay asli belum |
| CPU server 100 PC + ping bergilir + topologi 2 s | belum ada profil pada 100 node |

### Stage 7 — Load test & chaos test (implementasi 2026-11-12)

Tujuan: menguji sistem pada skala 100 dan memastikan ia pulih dari kegagalan
tanpa restart aplikasi. Hasil lengkap ada di
`docs/14-scale-load-test-results.md`; artefak mentah di `docs/scale-load-test/`.

**Perkakas baru**

- `media_server/tool/load_test_runner.dart` (hanya `dart:io`):
  - fase `signaling` — 1 hub headless + N klien WS in-process: ramp
    koneksi, latensi signaling p50/p95/p99, fan-out `file_uploaded` (lewat
    antrean ber-rate limit Stage 6) dan `stage_snapshot`, chaos Wi-Fi
    (10 % klien memutus socket 10 detik), CPU/RSS hub;
  - fase `tree` — 1 hub + M node headless + "HP palsu" (satu deviceId untuk
    semua server, seperti remote Android): pembentukan tree, penugasan yang
    diteruskan, chaos kill sebagian node → waktu tree diperbarui;
  - fase `failover` — hub utama + backup (`relayBackupHubId`): heartbeat
    watchdog 1,5 s → `hub_failover` → backup dipromosikan; diukur dari kill
    sampai promosi;
  - preflight port (gagal cepat kalau port dipakai) + pembersihan semua
    proses server saat keluar; keluaran JSON + CSV.
- `media_server/tool/load_test_config.dart` — logika murni runner dipisah
  agar bisa diuji tanpa I/O: parser opsi (`LoadTestOptions.parse`, error →
  `FormatException`), rencana chaos (`ChaosPlan`: node yang dibunuh &
  klien yang memutus socket tersebar rata), dan percentile latensi.
- `media_server/test/load_test_config_test.dart` — 21 unit test untuk
  modul di atas.
- `tools/load_test.sh` — build headless release, jalankan fase (`--phases`
  untuk subset), bersihkan artefak lama, salin ke `docs/scale-load-test/`,
  cetak ringkasan angka + status LULUS/GAGAL/TIDAK TERUJI.
- `tools/load_test_summary.py` — baca artefak JSON per fase → tabel angka +
  status (python3 opsional; skrip tetap jalan tanpa python3).
- `tools/verify.sh` — satu perintah: `flutter analyze` (3 paket) →
  `flutter test` (2 paket) → uji beban & chaos.
- `docs/14-scale-load-test-results.md` (baru) + `docs/scale-load-test/` (JSON/CSV mentah).

**Bukti otomatis**

- `media_server` **406 test lulus** (385 lama + 21 baru `load_test_config_test`),
  `media_remote` **278 test lulus**, `flutter analyze` bersih di 3 paket.
- Logika murni runner (parser opsi, rencana chaos, percentile) dipisah ke
  `tool/load_test_config.dart` supaya bisa diuji tanpa menjalankan server.
- Seluruh verifikasi bisa diulang **tanpa menjalankan aplikasi**:
  `tools/verify.sh` (analyze + test + uji beban) atau `tools/load_test.sh`
  (uji beban saja).

**Angka (release build, macOS 8 CPU / 8 GB, loopback IP LAN)**

Run yang artefaknya ter-commit di `docs/scale-load-test/`:

| Yang diukur | 20 klien | 50 klien | 100 klien |
|---|---|---|---|
| Ramp koneksi | 84 ms | 87 ms | **124 ms** |
| Latensi signaling p50/p95/p99 | 1/3/4 ms | 2/5/13 ms | **2/7/8 ms** |
| CPU hub (puncak) | 8,1 % | 16,5 % | **12,3 %** |
| RSS hub | 89,4 MB | 90,0 MB | 96,7 MB |
| Fan-out `file_uploaded` (rate limit 50/detik) | 34 ms | 546 ms | **1 523 ms** (100/100 diterima) |

| Uji lain | Hasil |
|---|---|
| Tree 1 hub + 4 node | terbentuk 2 ms |
| Tree 1 hub + 8 node | terbentuk 3 ms |
| Kill 2 dari 4 node | tree diperbarui 321 ms |
| Kill 3 dari 8 node | tree diperbarui 322 ms |
| Kill hub utama → backup dipromosikan | 1 604 ms (target < 3 s) |
| "Wi-Fi" putus 10 s pada 10 % klien → reconnect | 6 / 14 / 40 ms (20 / 50 / 100 klien) |

Angka **varian antar run** (ramp 106–124 ms, p95 3–9 ms, CPU hub 8–16 %) —
beban mesin, bukan perubahan kode.

**Penyimpangan yang disengaja**

1. Skala 100 diuji pada sisi *klien* (100 soket WS ke satu hub). 100 proses
   server headless tidak muat di mesin 8 GB (±75–95 MB RSS per proses).
2. "Kill 10 dari 100 node" → disimulasikan "kill 3 dari 8" (proporsi sama,
   jumlah absolut tidak).
3. "Wi-Fi putus" = soket WS ditutup, bukan Wi-Fi dimatikan.
4. Latensi diukur satu arah (jam server & klien sama karena satu mesin).
5. `config_update` tidak diukur (hanya bisa dipicu dari UI server).
6. Tidak ada media yang mengalir — semua angka adalah angka *signaling*.

**TIDAK TERUJI (jangan diklaim lulus):**

| Butir | Alasan |
|---|---|
| 100 PC fisik | tidak ada perangkat; 100 soket WS in-process saja |
| Media nyata / encode / decode | headless server tidak menjalankan encoder |
| p95 latensi glass-to-glass | tidak ada jalur media yang diukur |
| CPU HP (Android) | tidak ada HP di run ini |
| CPU hub saat streaming 100 PC | hanya beban signalling yang diukur |
| Fan-out tree 100 node | hanya 4–8 node |
| Wi-Fi vs kabel | seluruh trafik loopback |
| mDNS 100 PC | klien uji memakai IP |
| Router mati (bukan proses server) | simulasi kill proses |
| Upload 500 MB ke 100 PC | lihat Stage 5 (TIDAK TERUJI) |

### Stage 8 — Fan-out chunked + audio HP masuk ke server (implementasi 2026-11-12)

Status: **logika selesai + unit test hijau; performa & media nyata TIDAK
TERUJI**. Detail: `docs/13-scale-100-design.md` §17.

Permintaan: "cara kerja zoom yang pakai chunking agar tidak ada bottleneck" +
"pastikan suara dari source HP masuk ke server".

**Batasan yang tetap berlaku.** Opsi B (SFU native / zero-copy) **ditunda** —
`flutter_webrtc ^1.6.3` tidak punya primitive forwarding RTP, jadi tiap link
relay ke anak me-*encode* ulang. Yang bisa dilakukan di level aplikasi:

1. **Chunking fan-out** — anak dilayani per batch (`chunkSize`, default 4)
   dengan jeda (`chunkInterval`, default 500 ms). CPU/uplink hub naik
   bertahap; beban SDP/ICE ke HP tidak menumpuk dalam satu hembusan.
2. **Batas encoder per link** — `maxBitrate` + `scaleResolutionDownBy` lewat
   `RTCRtpSender.setParameters`, supaya biaya encode tiap anak terkendali.

**Yang diubah**

| Area | Perubahan |
|---|---|
| Server — baru | `media_server/lib/features/relay/relay_fanout.dart` (`RelayFanoutPolicy`, `planRelayChunks`, `RelayFanout`, `RelayFanoutState`) — modul murni, tanpa WebRTC native, jadi unit-testable |
| Server — baru | `RelayChunkPump` di modul yang sama: **pemompa chunk yang dipakai produksi** (`RelayManager`) sekaligus diuji unit — pacing (ukuran chunk, jeda, urutan, kegagalan) terverifikasi deterministik lewat `fakeAsync` |
| Server — relay | `relay_manager.dart`: `_syncLinksNow` dirombak jadi admission per chunk (`_handleChunk`), `RelayChunkPump` (pemompa + `desiredProvider`/`onChunk`), `_applyChildEncodingLimits(pc)`, `fanoutPolicy`/`fanoutState` getter, `sourceSettleDelay` 400 ms |
| Server — config | `app_config.dart`: `relayChunkSize` (4), `relayChunkIntervalMs` (500), `relayChildBitrateKbps` (2000), `relayChildScaleDown` (1.0) + JSON `to/fromJson`/`copyWith` |
| Server — audio | `media_source.dart` (`hasAudio` jujur dari track), `renderer_pool.dart` (`rebindSource`), `peer_manager.dart` (onTrack → rebind), `relay_leaf.dart` (snapshot di-update tiap track baru) |
| Remote — audio | `peer_session_manager.dart`: `_ensureMicTrack()` — mikrofon dicapture terpisah via `getUserMedia` lalu digabung ke stream layar (`getDisplayMedia` di Android selalu tanpa audio); **keputusan** capture dipisah ke modul murni `mic_capture.dart` (`planMicCapture`) supaya bisa diuji tanpa perangkat |
| Server — audio (status) | `peer_manager.dart`: `stream_started.hasAudio` **akhirnya dicatat** di `DeviceRegistry` (`ActiveStream.hasAudio`; sebelumnya payload ada di protokol tapi diabaikan server) + `onTrack` menandai stream punya audio saat track audio benar-benar tiba (`DeviceRegistry.setStreamHasAudio`) |
| Test | `media_server/test/relay_fanout_test.dart` (21 test), `media_server/test/relay_fanout_pacing_test.dart` (8 test pacing deterministik via `fakeAsync`), `media_server/test/webrtc_fakes.dart` (`FakeMediaStreamTrack` + `FakeMediaStream` yang bisa menerima track), `media_server/test/audio_pipeline_test.dart` (7 test jalur audio), `media_remote/test/mic_capture_test.dart` (7 test rencana capture mic) |
| Perkakas | `media_server/tool/fanout_sim.dart` — simulasi timeline fan-out chunked (Dart murni, tanpa aplikasi); `tools/audio_check.sh` — uji jalur audio tanpa perangkat; keduanya sudah jadi langkah `tools/verify.sh` |
| Dependensi | `fake_async` (dev_dependency `media_server`) — sudah ada sebagai transitif `flutter_test`, ditulis eksplisit supaya boleh diimpor untuk uji pacing |

**Kenapa audio tidak pernah masuk ke server (2 sebab, keduanya diperbaiki)**

1. Android `getDisplayMedia` **tidak pernah** mengembalikan track audio
   (`GetUserMediaImpl.getDisplayMedia` selalu mengisi array `audioTracks`
   kosong) → flag `'audio': true` diabaikan. Fix: capture mikrofon terpisah
   lalu `stream.addTrack`.
2. Snapshot `MediaStream` di server dibuat per event `onTrack`; track audio
   tiba setelah video → snapshot pertama video-only. Fix: `rebindSource` +
   jeda pemantapan sumber 400 ms di relay.

**Status verifikasi**

| Butir | Status |
|---|---|
| Logika chunking + antrean fan-out | **LULUS** (21 test) |
| Pacing chunk (ukuran, jeda 500 ms, urutan, gagal tidak diulang) | **LULUS** — `relay_fanout_pacing_test.dart` (8 test, `fakeAsync`, deterministik) |
| Simulasi timeline 20 anak → 5 chunk, ramp ~2,0 s | **LULUS** — `dart run tool/fanout_sim.dart` |
| `MediaSource.hasAudio` jujur | **LULUS** |
| Rencana capture mic di remote (mic terpisah → digabung) | **LULUS** — `media_remote/test/mic_capture_test.dart` (7 test) |
| Server menerima `stream_started.hasAudio` → registry mencatatnya | **LULUS** — `media_server/test/audio_pipeline_test.dart` (klien WS sungguhan) |
| Track audio yang tiba menandai stream punya audio | **LULUS** — `DeviceRegistry.setStreamHasAudio` |
| `flutter analyze` server + remote | **LULUS** (bersih) |
| `flutter test` server / remote | **LULUS** — 442 / 285 |
| Audio HP terdengar di server | **TIDAK TERUJI** (butuh 2 perangkat nyata) |
| Latensi audio (glass-to-glass) & mutu encoding | **TIDAK TERUJI** |
| CPU hub turun saat fan-out besar | **TIDAK TERUJI** |
| Ramp chunking pada 20 anak | **TIDAK TERUJI** |

**TIDAK diubah:** protokol (`protocolVersion` tetap 2) — tidak ada pesan/field
baru, jadi `shared/lib/src/protocol.dart`, `docs/03-protocol.md`, dan kedua
`protocol_test.dart` tidak perlu disinkronkan pada tahap ini.

### CI multi-runner (2026-11-12)

Permintaan lama: tambah runner GitHub Actions untuk server + mobile.

**File**

| File | Isi |
|---|---|
| `.github/workflows/ci.yml` (baru) | Workflow `ci`: `verify` (matrix `ubuntu-latest` / `macos-latest` / `windows-latest` × `shared` / `media_server` / `media_remote` → `flutter analyze` + `flutter test`; `flutter test` dilewati untuk `shared` karena tidak ada folder `test/`) + job `load` (uji beban & chaos di runner macOS, artefak di-upload). Jalan pada setiap push & PR. |
| `.github/workflows/build.yml` | Ditambah job `build-macos` (`flutter build macos --release` di runner `macos-latest`, artefak `macos-release`). Job `release` **tidak** bergantung ke build macOS (belum ada distribusi signed/notarized). |

**Kenapa job uji beban harus di macOS:** `tools/load_test.sh` membangun
`headless_server` untuk platform **macOS** (`flutter build macos`), jadi runner
Linux tidak bisa menjalankan skrip itu apa adanya.

**Cakupan platform yang TIDAK bisa/job iOS**

| Target | Status | Alasan |
|---|---|---|
| Android (`media_remote`) | ✅ ada (build.yml) | target `media_remote/android` |
| Windows (`media_server`) | ✅ ada (build.yml + installer Inno Setup) | target `media_server/windows` |
| macOS (`media_server`) | ✅ ada (build.yml + ci.yml) | target `media_server/macos` |
| **iOS** | ❌ **tidak ada** | `media_remote` **tidak punya** folder platform `ios/`. Menambahnya berarti membuat platform baru + mengimplementasikan screen capture (`mediaProjection` Android) & foreground service untuk iOS — `AGENTS.md` melarang `flutter create` ulang scaffold, dan iOS tidak ada di rencana v3. |
| Linux (`media_server`) | ❌ tidak ada | tidak ada folder `linux/`; `flutter create --platforms=linux` di luar rencana |

Status: **konfigurasi CI sudah ada, belum pernah dieksekusi di GitHub** —
repo belum push / belum ada run. locally `flutter analyze` + `flutter test`
hijau di ketiga paket (427 / 278 test).

## Yang di-supersede oleh v3

| Lokasi | Isi lama | Status baru |
|---|---|---|
| `TODO.md` "Poin 1 — multi-PC" | 8+ PC serentak, kualitas sama | Di-supersede: 100 PC lewat hub; kualitas tetap seragam, encode di node relay |
| `TODO.md` "Risiko utama" #1 | 8 encoder paralel di HP | Di-supersede: HP 1 encoder (ke hub) |
| `TODO.md` "Risiko utama" #3 | Perubahan protokol memutus kompatibilitas | Berlaku — Stage 1 bump versi, APK & server update bersamaan |
| `docs/03-protocol.md` | "Satu RTCPeerConnection per device" | Berubah jadi "per **link** (HP→hub, hub→child)" |
| `docs/11-roadmap.md` Roadmap v2 | v2 multi-PC 8+ | Ditambah "Roadmap v3 — Skala 100" |

Batas `maxStreams` (9, sumber stream yang masuk ke satu server) **tetap
berlaku** dan berbeda resource dari `maxRelayLeaves` (fan-out anak per node,
default **20** sejak Stage 3; 8 di Stage 2).

## Risiko terbuka (jangan disembunyikan)

1. Hub tetap re-encode — bukan zero-copy.
2. Hub = titik kontensi CPU; failover hanya memindahkan titik kontensi.
3. Fan-out 16–25 diasumsikan PC kabel; Wi-Fi mungkin perlu tree lebih dalam.
4. mDNS Android dengan 100 server belum terbukti.
5. Bump protokol memutus semua APK/server lama sekaligus.
6. Election dinamis ditunda — backup hub manual bukan solusi final.
7. `addTrack` per child di hub mungkin tetap encoder per child di libwebrtc.
   Kalau terbukti, fan-out turun & kedalaman naik — Stage 2 mengimplementasikan
   jalur ini tetapi **belum diverifikasi** (butuh 2+ mesin nyata).

## Target (angka, diverifikasi di Stage 7 — jangan turunkan diam-diam)

Target **tidak** diturunkan. Angka hasil uji beban ada di
`docs/14-scale-load-test-results.md`.

| Metrik | Target | Angka terukur (Stage 7) | Status |
|---|---|---|---|
| 100 PC semua tampil | < 10 s | ramp 100 klien 124 ms (signaling saja) | teruji sebagian |
| p95 latensi glass-to-glass | < 500 ms | tidak ada jalur media yang diukur (p95 signaling 7 ms) | **belum terukur** |
| CPU HP sustained | < 60 % | tidak ada HP Android dalam run | **belum terukur** |
| CPU hub | laporkan angka nyata | 12,3 % (100 klien, signaling saja) | teruji sebagian |
| Failover hub | < 3 s | 1 604 ms (kill proses lokal → promosi backup) | teruji sebagian |
| Audio HP masuk ke server | terdengar di output | logika LULUS (unit test) — audio nyata belum diuji | **belum terukur** |
| Ramp fan-out chunked (20 anak) | < 10 s | belum diukur (butuh ≥2 PC) | **belum terukur** |
| CPU hub saat fan-out 20 anak | laporkan angka nyata | belum diukur (butuh encode nyata) | **belum terukur** |


## Sesi 12 Nov 2026 — Re-layout UI responsif + ikon Lucide

Tujuan sesi: membuat UI **server** dan **remote** rapi di semua ukuran layar
(800×600 → 4K, HP 360 px → monitor), modern, minimal, dengan ikon gaya Lucide.
Tahap ini **tidak mengubah protokol** (`protocolVersion` tetap 2) — jadi tidak
ada sinkron 4 file protokol.

### Yang dikerjakan

| Area | File | Isi |
|---|---|---|
| Ikon | `media_server/pubspec.yaml`, `media_remote/pubspec.yaml` | Dependensi baru `lucide_icons_flutter: ^4.0.3` (alasan: ikon outline modern & konsisten; menggantikan `FluentIcons.*` / `Icons.*` yang terlihat berat) |
| Ikon | server 36 varian, remote 42 varian | `FluentIcons.*` → `LucideIcons.*`, `Icons.*` → `LucideIcons.*` |
| Helper | `media_server/lib/ui/theme/responsive.dart` | `statColumns`, `contentColumns`, `cardWidth`, `pagePadding`, `ofWidth`, `tableCompactMax` 1180, `detailPanelMax` 1320, `stageStackMax` 1100, enum `Breakpoint` |
| Helper | `media_remote/lib/ui/theme/responsive.dart` | `ofWidth`/`of`, `actionColumns`, `pagePadding`, `constrain`, `ResponsiveBody`, extension `ResponsiveContext` |
| Shell server | `app_shell.dart`, `title_bar.dart` | `NavigationView` + `PaneDisplayMode.auto` (≤640 minimal / 641–1007 compact / ≥1008 expanded), tombol ☰ → `NavigationViewState.togglePane()`, `leadingInset` 48 px |
| Beranda | `home_page.dart` | Grid statistik responsif + area 1/2/3 kolom (`_qrCard`, `_devicesCard`, `_programCard`) |
| Perangkat | `devices_page.dart` | Dua set kolom tabel (penuh 11 / ringkas 6) + panel detail menggantikan tabel saat sempit (`_DetailPanel.onClose`) |
| Stage | `stage_page.dart` | Susunan vertikal di bawah 1100 px; kolom TAKE dibungkus `SingleChildScrollView` (regresi overflow diperbaiki) |
| Halaman lain | `log_page.dart`, `content_page.dart`, `network_page.dart` | Baris kontrol → `Wrap` |
| Remote | `main_nav_screen.dart` | `NavigationRail` di layar ≥ 1200 px, `NavigationBar` di HP; daftar tab diekstrak ke `_destinations` |
| Remote | `dashboard_screen.dart` | Grid aksi ikut `Responsive.actionColumns`; selector resolusi/skala → `Wrap` |
| Remote | `settings_screen.dart`, `upload_screen.dart`, `studio_screen.dart`, `servers_screen.dart`, `link_screen.dart`, `discovery_screen.dart` | Padding responsif + `Responsive.constrain` / `ResponsiveBody` |
| Tema | kedua `app_theme.dart` | Token radius konsisten (`chip`/`control`/`card`/`panel`), garis tipis, tema navigasi (bar + rail) remote |

### Bug nyata yang ditemukan & diperbaiki

1. **Chip badge overflow** (`media_server/lib/ui/widgets/badges.dart`) — chip
   `Row` meluber 1–2 px di kolom STAGE/ROLE yang sempit. Label chip kini
   memakai `Flexible` + `TextOverflow.ellipsis` (dilewati bila lebarnya tak
   terbatas, mis. di dalam `Wrap`), sehingga tidak pernah overflow.
2. **`MdnsBroadcaster` mengubah `state` saat dispose**
   (`media_server/lib/features/discovery/mdns_broadcaster.dart`) — Riverpod
   melempar `Cannot use Ref or modify other providers inside life-cycles`
   saat provider dibuang (terlihat di widget test). `onDispose` kini hanya
   melepas registrasi (`_unregister`) tanpa menyentuh `state`.

### Status verifikasi

| Item | Status |
|---|---|
| `flutter analyze` `media_server` | LULUS (No issues found) |
| `flutter analyze` `media_remote` | LULUS (No issues found) |
| `flutter test` `media_server` | LULUS — 453 test (442 lama + 11 baru responsif); **452 pass / 1 fail** saat suite penuh: `multi_pc_e2e_test.dart` (flaky paralel) — **lolos** bila dijalankan sendiri (`flutter test test/multi_pc_e2e_test.dart` → 5/5) |
| `flutter test` `media_remote` | LULUS — 290 test (285 lama + 5 baru responsif), 0 fail |
| Tampilan nyata di layar 4K / HP | **TIDAK TERUJI** — hanya widget test pada 360–1920 px |
| Tampilan di perangkat Android sungguhan | **TIDAK TERUJI** |
| Job CI GitHub | **TIDAK TERUJI** — repo belum pernah ada run |

## Sesi 13 Nov 2026 — Fix installer Windows: MSVCP140.dll hilang

Laporan user: install di Windows gagal dengan `The code execution cannot
proceed because MSVCP140.dll was not found`.

### Akar masalah (terverifikasi)

- Artefak engine Flutter Windows (`windows-x64-flutter.zip`, dicek langsung isi
  zip-nya) hanya memuat `flutter_windows.dll` — tanpa DLL CRT; aturan install
  di `media_server/windows/CMakeLists.txt` juga tidak menyalinnya.
- `installer/media_server.iss` punya logika bundling `vc_redist.x64.exe`
  (guard `BundleVCRedist` + check `VCRedistNeeded`), tetapi file-nya opsional
  dan CI tidak pernah menyediakannya → installer rilis tanpa runtime VC++.

### Perbaikan (dua lapis, di `.github/workflows/build.yml` job build-windows)

1. Langkah "Salin DLL CRT ke Release (app-local)": salin `msvcp140.dll`,
   `vcruntime140.dll`, `vcruntime140_1.dll` (wajib, hard-fail bila tidak ada)
   + `msvcp140_1/2.dll`, `concrt140.dll`, `vccorlib140.dll` (opsional) dari
   `...\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT` runner ke folder `Release\`,
   sebelum artifact zip di-upload → zip portable & installer sama-sama membawa DLL CRT.
2. Langkah "Unduh vc_redist.x64.exe": unduh dari `https://aka.ms/vs/17/release/vc_redist.x64.exe`
   ke `installer\redist\` (3x retry, validasi ukuran ≥ 10 MB, hard-fail) →
   guard `BundleVCRedist` di .iss aktif, installer memasang runtime
   sistem-wide secara diam-diam bila PC tujuan belum punya.

Dokumen ikut diperbarui: `installer/README.md` (bagian VC++ Runtime ditulis
ulang, klaim lama "flutter menyalin DLL runtime" salah), `AGENTS.md` (bagian
CI), `docs/01-requirements.md` (FR-104), `docs/12-manual-test-checklist.md`
(W5: install di PC bersih).

### Status verifikasi

| Item | Status |
|---|---|
| YAML `build.yml` valid | dicek lokal (parser) |
| Build Windows + isi Release\ memuat DLL CRT | **TIDAK TERUJI** — hanya bisa diverifikasi lewat run CI windows-latest |
| Install di PC Windows bersih (W5) | **TIDAK TERUJI** — menunggu installer baru dari CI |

## Sesi 7 Des 2026 — Nama alias server (sinkron PC ↔ semua HP)

Permintaan: server bisa diberi nama (bukan hafal IP:port). Default = username
PC, bisa diubah di PC **atau** dari HP mana pun, dan nama selalu sama di PC +
semua HP (tetap ditampilkan bersama IP:port).

### Keputusan

- **Satu nama, disimpan di PC** (`config.json` → `serverName`). HP tidak punya
  alias lokal sendiri — kalau punya, nama bisa berbeda-beda antar HP.
- Protokol: `server_info` + field opsional `serverName` (alias); `name` tetap
  **hostname** (dipakai `HubSelector._resolveServerId`, jadi alias tidak boleh
  menimpanya). Pesan baru `server_rename` (R→S, source/operator). Aditif →
  `protocolVersion` tetap 2.
- `sanitizeServerName` di `nsvc_shared` (buang kontrol, rapikan spasi, ≤ 40
  tanpa memecah emoji) dipakai server dan HP → hasil identik.
- `SignalingHub.renameServer` = satu jalur untuk Settings PC dan
  `server_rename`; mengirim `server_info` ke **semua** HP.
- `ServerRuntime`: ganti nama **tidak lagi** me-restart server (dulu
  `closeAll()` → semua HP ditendang); cukup mDNS diumumkan ulang. Port tetap
  me-restart server.
- Default nama: `USERNAME` → `USER` → `LOGNAME` → `COMPUTERNAME` → hostname.
  Config lama berisi default otomatis `MediaServer-<host>` dimigrasi sekali;
  nama pilihan user tidak disentuh.
- HP hanya bisa mengganti nama PC yang **sedang terhubung** (nama ada di PC);
  `ConnectionManager.renameServer` menunggu konfirmasi `server_info` (5 s).
- UI: Settings PC → `ServerNameField` (tombol Simpan, ikut berubah bila diganti
  dari HP). HP → ikon pensil di daftar PC tersimpan & daftar PC terhubung,
  dialog `RenameServerDialog`. Tile PC terhubung kini menampilkan IP:port dan,
  di layar < 520 px, tombol aksi pindah ke baris bawah (sebelumnya nama hanya
  dapat ±12 px di 360 px karena badge OPERATOR + 3 tombol).

### Perbaikan ikutan

- `ConnectionManager._saveServer` memakai `ref` setelah `await` → crash bila
  provider dibuang saat I/O DB; kini cek `ref.mounted`.
- `ServerRuntime.stop()` idempoten (dipanggil lagi dari `onDispose` →
  `ref.read` di lifecycle).
- Hostname > 40 karakter dipotong di `server_info` (sebelumnya membuat seluruh
  `server_info` ditolak HP).

### Status verifikasi

| Item | Status |
|---|---|
| analyze shared / media_server / media_remote | bersih |
| Unit + widget + e2e (server asli via `ServerRuntime` + 2 HP asli) | lulus — lihat `server_rename_e2e_test.dart` |
| E2E menangkap bug lama (rename me-restart server) | dicek: mengembalikan perilaku lama → 5 test gagal |
| mDNS di jaringan nyata menampilkan nama baru | **TIDAK TERUJI** — plugin `nsd` tidak ada di test host |
| Uji manual PC Windows + HP Android fisik | **TIDAK TERUJI** |

## Rilis CI (8 Des 2026)

- `.github/workflows/build.yml` job `release` sudah menerbitkan halaman
  Releases persis seperti yang diinginkan: `main`/`workflow_dispatch` dari
  `main` → rilis bergulir **`latest`** ("Build terbaru (main)", `prerelease`),
  tag `v*` → rilis bernomor. Aset: `NSVC-Remote-android.apk`,
  `NSVC-Remote-android.aab`, `NSVC-Server-Setup.exe`,
  `NSVC-Server-windows-x64.zip`.
- Perbaikan: `softprops/action-gh-release` dinaikkan `v2` → `v3` (v2.6.2
  memakai Node 20 yang sudah deprecated di runner GitHub sejak Sep 2025).
- Job `release` diberi `if: github.ref_type == 'tag' || github.ref_name == 'main'`
  supaya `workflow_dispatch` dari branch fitur tidak menimpa rilis `latest`.
- Ditambah `concurrency: publish-release-<tag>` dengan `cancel-in-progress:
  false` — satu penulis per rilis, upload aset tidak terpotong.
- `git tag -f latest` kini menetapkan identitas bot sebelum push tag.
- Notifikasi Telegram menghitung `release: skipped` sebagai bukan kegagalan.
- **Perbaikan error build CI `assembleRelease` exit 143 + "The operation was
  canceled." (8 Des 2026):** workflow-level `concurrency` di
  `.github/workflows/build.yml` diubah dari
  `cancel-in-progress: ${{ github.ref_type != 'tag' }}` → `false`. Akar: run
  sebelumnya di-cancel (SIGTERM ke proses `flutter build`/gradle) oleh run baru
  yang memakai group yang sama (`${{ github.workflow }}-${{ github.ref }}`) —
  konsisten dengan akar penyebab issue `actions/runner-images#13263` (bukan OOM,
  bukan timeout). Workflow `build` tidak punya trigger `pull_request`, jadi
  auto-cancel tidak punya fungsi sah di sini; job `release` tetap dilindungi
  group concurrency sendiri (`publish-release-<tag>`, `cancel-in-progress:
  false`).
