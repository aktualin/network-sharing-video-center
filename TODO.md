# TODO.md — Progres Network Sharing Video Center

Catatan progres eksekusi `.claude/plans/PLAN.md` (P1–P11) dan `.claude/plans/BUILD.md` (B0–B12).
Diperbarui setiap tahap selesai/gagal. Jika sesi terputus, lanjutkan dari item `[ ]` pertama.

Legenda: `[x]` selesai · `[~]` sebagian · `[ ]` belum · `[!]` gagal/diblokir (lihat catatan)

## Keputusan

- Org/bundle id **dipertahankan**: `org.mediaremote.media_remote` (Android) dan `org.mediaserver.mediaServer` (macOS). Tidak ada `flutter create` ulang; B0.1 hanya menambah dependency + struktur folder.
- Target uji utama di sesi ini: macOS (`flutter run -d macos`). Windows hanya bisa dicek lewat CI.
- Dokumen docs/ ditulis ringkas-praktis (bukan prosa panjang) agar cukup sebagai spesifikasi build.

## Fase Docs (PLAN.md P1–P11)

- [x] P1 `docs/01-requirements.md`
- [x] P2 `docs/02-architecture.md`
- [x] P3 `docs/03-protocol.md`
- [x] P4 `docs/04-code-structure.md`
- [x] P5 `docs/05-platform-config.md`
- [x] P6 `docs/06-streaming-quality.md`
- [x] P7 `docs/07-transport-modes.md`
- [x] P8 `docs/08-stage-design.md`
- [x] P9 `docs/09-ui-design.md`
- [x] P10 `docs/10-testing.md`
- [x] P11 `docs/11-roadmap.md`

## Fase Build (BUILD.md)

### Fase 0 — Setup
- [x] B0.1 dependency kedua app (struktur `lib/` dibuat bertahap per fitur)
- [x] B0.2 konfigurasi native (AndroidManifest, minSdk 23, MainActivity MethodChannel `nsvc/screen`, `ScreenCaptureService.kt`, entitlements, Info.plist). Podfile macOS belum ada (dibuat saat build pertama).
- [x] B0.3 `protocol.dart` identik di kedua app + `test/protocol_test.dart` (20 test lulus)

### Fase 1 — Server UI shell
- [x] B1.1 FluentApp + NavigationView + acrylic/mica/solid + title bar (`window_manager/legacy.dart`), ConfigStore JSON, halaman Pengaturan (aksen, nama, opsi Stage). `flutter analyze` bersih. **Belum diuji visual** (Xcode).
- [x] B1.2 widget reusable: StatCard, HoverCard, PingBadge, TransportChip, OnAirBadge, LiveBadge, RoleBadge, DeviceAvatar, SectionHeader, EmptyState, VuMeter, Sparkline + halaman Demo

### Fase 2 — Server jaringan & perangkat
- [x] B2.1 HTTP+WS server (`ServerService` shelf, `/health`, `/ws`, `routeInstallers` untuk fitur lain), `AppLogger` (ring 2000 + file harian), `ServerRuntime` bootstrap
- [x] B2.2 mDNS broadcaster (`nsd`, `_mediaserver._tcp`, TXT ver/name) — status di Beranda
- [x] B2.3 pairing PIN & role: `SignalingHub` (hello→hello_ack, lockout 5×/5 menit per IP, blokir, rememberPairing 24 jam, operatorOnly types → FORBIDDEN, ganti koneksi duplikat). Test integrasi WS nyata: `test/signaling_hub_test.dart` (11 test)
- [x] B2.4 `DeviceRegistry` ping 2 s, moving avg 5, riwayat 30 sampel, offline 3 ping, kick/block/rename/setRole. `test/device_registry_test.dart` (9 test)
- [x] B2.5 halaman Perangkat (tabel `select` per baris + panel detail sparkline + aksi). Tombol Program/Preview menunggu `deviceStageActionsProvider` (Fase 7)
- [x] B2.6 halaman Beranda (StatCard, kartu server + PIN besar + regenerate, mini Program placeholder, aktivitas 5 terakhir)

### Fase 3 — Remote
- [x] B3.1 mDNS scanner + DiscoveryScreen — `mdns_scanner.dart` (`nsd`, `_mediaserver._tcp`, IP lookup v4), `discovered_server.dart` (parse TXT + input manual `IP:port`), `discovery_screen.dart` (daftar server, refresh, input IP manual, auto-connect bila 1 server & pernah pairing). `test/discovery_test.dart` (6 test)
- [x] B3.2 signaling client & pairing — `signaling_client.dart` (WS `ws://IP:8080/ws`, `hello` + `device_info_plus`, simpan token, reconnect backoff 1/2/5/10 s, balas `ping`→`pong` seketika, tangani `kick`/`config_update`/`quality_request`/`stage_state`/`show_response`), `connection_state.dart` (status), `ping_probe.dart` (RTT via `/health`), `session_store.dart` (deviceId/nama/server terakhir/PIN, backend in-memory untuk test). `test/signaling_client_test.dart` (5 test dengan server WS palsu dart:io)
- [x] B3.3 HomeScreen + banner ON AIR — `home_screen.dart` (bar koneksi, banner stage, tombol Share Screen/Kamera/Mic/File/YouTube, "Minta Tampil" via `show_request`, menu "Kontrol Studio" untuk operator), `stage_banner.dart`, `connection_bar.dart`, `studio_screen.dart` (placeholder, perintah penuh di Fase 8). `flutter analyze` bersih, 31 test lulus. **Belum diuji di HP asli** (butuh Android device).

### Fase 4 — WebRTC satu HP
- [x] B4.1 rtc_sender (kamera/mic) — `rtc_sender.dart`: PC dari `config_update`,Permission via `permission_handler`, offer + ICE ke server, `stream_started`/`stream_stop`, `replaceTrack` ganti kamera, preview lokal (`local_preview.dart`)
- [x] B4.2 peer_manager server — `peer_manager.dart`: map deviceId→PC, offer→answer, tukar ICE, `onTrack` → `MediaSource` → `ContentRegistry`; `live_view.dart` + `PooledLiveView`; halaman Stage menampilkan stream live (verifikasi)
- [x] B4.3 stop / ganti sumber — `stream_stop` membersihkan sumber & PC; ganti kamera via `replaceTrack` (tanpa renegosiasi). **Uji 20x start/stop belum dilakukan** (butuh HP asli)
- [x] B4.4 (tambahan) default ICE server STUN eksternal dihapus → LAN-only; STUN/TURN ditambahkan lewat halaman Jaringan (B10.1, selesai)

### Fase 5 — Screen share & multi-HP
- [x] B5.1 screen capture Android — `screen_capture_service.dart` (MethodChannel `nsvc/screen` → foreground service), `RtcSender.startScreen()` (service dulu, lalu `getDisplayMedia`), service dimatikan saat stop
- [x] B5.2 multi-HP — negosiasi di-serialize per perangkat, error terisolasi per perangkat, cleanup saat perangkat putus (PC ditutup, sumber & renderer dilepas), batas `maxStreams` → error `LIMIT_REACHED`, log per perangkat
- [x] B5.3 renderer pool — `renderer_pool.dart` (satu renderer per `viewKey`, batas dari `maxRenderers`, `release` saat widget dibuang)

### Fase 6 — Konten
- [x] B6.1 content registry — `content_registry.dart`: `SharedContent` (live/file/gambar/YouTube), addLive/addFile/addYoutube/markLost/remove, `liveContentProvider`
- [x] B6.2 halaman Konten — `content_page.dart`: filter Semua/Live/File/YouTube, grid kartu, ≤6 preview live (renderer pool), badge ON AIR dari status perangkat. Aksi Program/Preview/Hentikan sudah terhubung ke `StageController` (`stage_actions.dart`)

### Fase 7 — Stage
- [x] B7.1 layout model + StageController + unit test — `layout.dart` (7 layout bawaan, rect relatif 0..1), `stage_state.dart` (Slot/StageBus/StageState, JSON), `stage_controller.dart` (setLayout, assign/clear/swap, fit/mute/label, take, showSingleNow, sendToPreview, autoFill, grace sumber hilang, tick, remapSource). `test/stage_controller_test.dart` (14 test)
- [x] B7.2 StageCanvas — `ui/widgets/stage/stage_canvas.dart`: Stack + Positioned dari rect relatif, urut z, `SlotView` (live → `PooledLiveView`, file/YouTube → placeholder sementara), label chip, DragTarget sourceId, aspect 16:9
- [x] B7.3 halaman Stage — `ui/pages/stage_page.dart`: daftar sumber (draggable) di kiri, kanvas Preview & Program di tengah, tombol TAKE besar, Cut/Fade, pemilih layout per bus, panel kontrol slot (fit/bisukan/kosongkan/tukar), fade 300 ms saat transisi fade
- [x] B7.4 output fullscreen — `features/output/output_manager.dart` + `ui/widgets/stage/output_view.dart`: pindahkan jendela yang sama ke monitor tujuan (`screen_retriever` + `window_manager`), mode output tanpa chrome, tombol keluar + Esc. **Catatan:** `desktop_multi_window` dipakai? **Tidak** — `MediaStream`/renderer WebRTC tidak bisa dipindah antar-engine, jadi output memakai jendela yang sama (lihat catatan)
- [x] B7.5 sinkron stage_state ke HP — `stage_sync.dart`: hitung status on_air/preview/standby per perangkat (fungsi murni `computeDeviceStage`, 6 test), kirim `stage_state` hanya ke perangkat yang status/slot berubah, badge di halaman Perangkat, `stage_persistence.dart` (`stage.json`, debounce 500 ms, dipulihkan saat start)

### Fase 8 — Scene, mixer, show_request
- [x] B8.1 scene preset — `features/stage/scene.dart` (`Scene`, `SceneSlot`, `SceneRegistry`, `SceneStore` `scenes.json` debounce 500 ms), `StageController.recallScene(scene, bus, resolver)` resuelve `deviceId` → `sourceId` supaya aman saat HP reconnect, tombol Hotkey 1–9 di `stage_page.dart` (dialog simpan scene + kolom hotkey), `stage_commands.dart` savory `recallScene`/`saveScene` dari HP operator
- [x] B8.2 audio mixer — `features/audio/audio_mixer.dart` (`AudioMode` main_slot/mix, master, volume + mute per sumber, `effectiveVolume`), diterapkan ke renderer WebRTC lewat `RendererPool.setSourceVolume`; panel `ui/widgets/stage/audio_mixer_panel.dart`
- [x] B8.3 show_request — `features/stage/stage_commands.dart` (`ShowRequest`, `ShowRequestRegistry`, auto-approve kalau `autoApproveShowRequest`, timeout 60 s → tolak, `approve`/`reject` + `showResponse`), baris antrean di `stage_page.dart`
- [x] B8.4 kontrol studio dari HP operator — remote `features/stage/studio_snapshot.dart` + `studio_control.dart` (`stage_command`, `stage_snapshot`), `ui/screens/studio_screen.dart` (TAKE/Cut/Fade, layout, sumber, scene, master volume), snapshot dikirim server tiap perubahan stage (`StageSync.broadcast` → `StageCommandService.broadcastSnapshot`, hanya role operator)

### Fase 9 — File, player, YouTube, wallpaper
- [x] B9.1 upload server — `features/upload/file_store.dart` (whitelist mp4/mkv/mov/jpg/jpeg/png/webp/mp3, maks 2 GB, sanitasi nama: buang path & karakter khusus, nama di disk = uuid+ekstensi, folder `uploads/`), `features/upload/upload_service.dart` (`POST /api/upload` multipart Bearer, `GET /api/files`, `GET /api/files/:id`, `DELETE /api/files/:id` operator → 403 non-operator, 401 tanpa token, 415 ekstensi, 413 terlalu besar, broadcast `file_uploaded`, daftar ke `ContentRegistry` sebagai `file:<id>`). `test/upload_service_test.dart` (14 test, HTTP sungguhan). dev-dep `http` ditambahkan untuk test.
- [x] B9.2 upload remote — remote `features/upload/upload_service.dart` (dio multipart + progress, `UploadQueue`, `RemoteFiles` dari `file_uploaded`), `ui/screens/upload_screen.dart` (file_picker: tombol "Video / foto dari galeri" `FileType.media` + "Pilih berkas lain" ekstensi whitelist), tombol "Kirim File" di Home aktif
- [x] B9.3 player media_kit di slot — `features/player/slot_player.dart` (`SlotPlayerPool`, 1 Player per viewKey, maks 4, release saat widget dibuang), `ui/widgets/stage/file_slot_view.dart` (video → `Video(controller)`, gambar → `Image.file`), dipasang di `StageCanvas`; `MediaKit.ensureInitialized()` di `main.dart`
- [x] B9.4 YouTube embed — `features/youtube/youtube_service.dart` (handler `youtube_open`/`youtube_close`, maks 2 aktif → `LIMIT_REACHED`, validasi videoId), `features/youtube/youtube_player_pool.dart` (webview_windows + HTML IFrame Player API resmi, autoplay mute, satu webview per video — tidak dirender dua kali), `ui/widgets/stage/youtube_slot_view.dart`; remote `features/youtube/youtube_url.dart` (parse watch/youtu.be/shorts/embed, 2 test) + `ui/screens/youtube_screen.dart`, tombol "YouTube" di Home aktif. `webview_windows ^0.4.0` ditambahkan ke pubspec server
- [x] B9.5 wallpaper — `features/wallpaper/wallpaper_service.dart`: handler `wallpaper_set` (operator), Windows `SystemParametersInfoW(SPI_SETDESKWALLPAPER)` via `dart:ffi` (`ffi` jadi dependensi langsung), non-Windows hanya log "[simulasi]". `test/youtube_wallpaper_test.dart` (6 test)
- [x] **B9.6 (permintaan user 10 Nov 2026): semua jenis sumber dari HP bisa diminta tampil, bukan hanya YouTube.** Share screen, kamera, mikrofon (live), video/foto galeri (upload), YouTube.
  - [x] `show_request` diberi field opsional `sourceId` (`file:<id>` / `yt:<videoId>`, maks 80 karakter) — `protocol.dart` (identik di kedua app), `docs/03-protocol.md`, server `stage_commands.dart` (sumber tak dikenal → `show_response {approved:false, reason:"not_found"}`; sumber live tetap disusun dari koneksi pengirim, HP tidak bisa meminta stream HP lain), baris antrean di Stage menampilkan "· berkas: …" / "· YouTube: …"
  - [x] Remote: `ShowRequestNotifier.send({streamId, sourceId})`; tombol "Minta tampil" per file di layar Kirim File dan per video di layar YouTube. **Bug lama diperbaiki:** tombol "Minta Tampil" di Home dulu tidak mengirim `streamId`, sehingga persetujuan operator tidak memasang apa pun ke slot
  - [x] Penanda audio di slot untuk mp3 (`file_slot_view.dart`: ikon + nama, player tetap jalan di belakang)
  - [ ] Uji ujung-ke-ujung di HP Android asli untuk tiap jenis sumber (masuk B11.3)
  - Test baru: `stage_commands_test.dart` (+2: berkas disetujui ke Preview, sumber tak dikenal ditolak), `protocol_test.dart` (+1, kedua app)

### Fase 10 — Kualitas & transport
- [x] B10.1 halaman Jaringan — `features/network/network_settings.dart` (`NetworkDraft`: validasi URL ICE, TURN wajib username/password, budget 5–100 Mbps, stream 1–16, peringatan TCP/Relay tanpa TURN; `NetworkSettingsService.save` + `applyToDevices` → `config_update` dengan `iceRestart: true`), `features/network/ice_server_probe.dart` (tombol **Tes**: STUN Binding Request via UDP murni Dart, TCP connect untuk `?transport=tcp`/`turns`; kredensial TURN tidak diuji), `ui/pages/network_page.dart` (Expander Transport / ICE server / Kualitas, Simpan, Terapkan ke perangkat aktif, Batalkan). Test: `network_settings_test.dart` (10, termasuk server STUN palsu lokal), `network_page_test.dart` (2 widget test)
- [x] B10.2 getStats transport & statistik — `features/webrtc/rtc_stats.dart` (**identik** di server & remote: pasangan candidate terpilih via `transport.selectedCandidatePairId` → `selected` → `nominated+succeeded` byte terbanyak; label `UDP host`/`TCP relay`; bitrate & loss dari delta 2 sampel; counter mundur diabaikan). Server: `PeerManager` membaca getStats tiap 2 s → `DeviceRegistry.onStats`. Remote: `RtcSender` kirim `stats` tiap 2 s + tampilkan "Transport: …" di Home. Test `rtc_stats_test.dart` (7, di kedua app)
- [x] B10.3 quality_manager — server `features/webrtc/quality_planner.dart` (murni: posisi main/small/preview/hidden, profil awal, budget turun dari hidden→preview→small→main, `pauseHidden` 1 fps 100 kbps, hysteresis naik ditahan 5 s), `features/webrtc/quality_manager.dart` (evaluasi saat stage/sumber berubah + tiap 10 s, adaptasi jaringan: loss > 5% × 3 sampel turun satu tingkat, loss < 1% & RTT < 100 ms × 10 sampel pulih). Remote `features/webrtc/quality_applier.dart` + `RtcSender._onQualityRequest` → `setParameters` (maxBitrate, maxFramerate, scaleResolutionDownBy; layar tetap resolusi penuh, `degradationPreference` maintain-resolution/balanced). Test: `quality_planner_test.dart` (10), remote `quality_applier_test.dart` (3)
- [x] B10.4 reconnect & ICE restart — remote `features/webrtc/reconnect_policy.dart` (mesin status murni: `disconnected` tunggu 3 s → ICE restart, `failed` → ICE restart langsung, maks 3× lalu PC dibuat ulang dengan streamId sama, maks 3× lalu pesan error yang bisa dipahami), `RtcSender` dipecah jadi `_openPeer` / `_sendOffer(iceRestart)` / `_recreatePeer` (track kamera/layar tetap jalan), WS tersambung lagi → PC baru + `stream_started` ulang, `config_update.iceRestart` → `setConfiguration` + ICE restart. Server: `features/webrtc/sdp_utils.dart` (fingerprint DTLS & ice-ufrag, **identik** di kedua app) → PC server dibuat ulang hanya bila fingerprint berubah; PC `failed` ditahan 20 s menunggu ICE restart; offer ulang stream lama tidak terkena batas `maxStreams`. Test: `reconnect_policy_test.dart` (5), `sdp_utils_test.dart` (3, kedua app). `docs/06` bagian Reconnect diperbarui
- [x] B10.5 coturn infra (opsional) — `infra/coturn/turnserver.conf`, `docker-compose.yml` (coturn 4.6.3, port 3478, relay 49160–49200, user/password dari env, tanpa TLS untuk LAN), `README.md`; `docs/05-platform-config.md` diberi bagian TURN. Belum dijalankan (Docker tidak diuji di mesin ini)

### Fase 11 — Log & testing
- [x] B11.1 halaman Log + logger — `ui/pages/log_page.dart` (monospace, warna per level, filter level/sumber/HP, cari teks/ID HP, auto-scroll, Salin, Ekspor `.txt` ke `logs/export-<waktu>.txt`, Bersihkan), `core/logger/log_filter.dart`, `core/logger/log_redactor.dart` (**identik** di kedua app: PIN, Bearer token, sessionToken/token/credential/password, `turn:user:pass@` disamarkan `***` sebelum masuk log/file). Test `logger_test.dart` (6), `log_page_test.dart` (1), remote `log_redactor_test.dart` (1)
- [x] B11.2 unit & widget test — celah dari `docs/10-testing.md` ditutup: `widgets_test.dart` (layout 0..1, grid3x3 9 slot, z-order PIP, PingBadge 50/150, OnAirBadge 3 varian, TransportChip, StageCanvas grid2x2 posisi rect, **Spasi = TAKE** — fitur ini belum ada, ditambahkan di `stage_page.dart`), remote `backoff_test.dart` (backoff 1/2/5/10, `SignalingClient.backoffFor`), `stage_banner_test.dart` (STANDBY/PREVIEW/ON AIR, slot HP lain tidak terhitung). Server 148 test, remote 58 test, semua lulus. Belum: widget test `DevicesPage` dan `DiscoveryScreen`
- [x] B11.3 skrip uji manual — `docs/12-manual-test-checklist.md` (I1–I4 langkah demi langkah + tabel hasil, F1–F12 + F13–F15 baru, tabel performa, aturan menetapkan batas `maxStreams`), `tools/perf_snapshot.ps1` (Windows: CPU/RAM/GPU proses → CSV), `tools/perf_snapshot.sh` (macOS: CPU/RAM; dicoba dengan `PID=$$`, jalan). **Uji manualnya sendiri belum dijalankan** — butuh PC Windows + HP fisik

### Fase 12 — Rilis
Dikerjakan paralel oleh 5 subagent (10 Nov 2026), lalu diperiksa ulang.

- [x] B12.1 build Android (signing) — `media_remote/android/app/build.gradle.kts` membaca `android/key.properties` (4 kunci wajib terisi; bila file tidak ada → release ditandatangani debug key + peringatan Gradle), `proguard-rules.pro` (keep `org.webrtc.**`, `com.cloudwebrtc.webrtc.**`), `key.properties.example`, `res/xml/network_security_config.xml` (cleartext HTTP/WS ke IP LAN), `tools/create_android_keystore.sh` (belum dijalankan). **Build berhasil (10 Nov 2026 07:05):** `app-debug.apk` dan `app-release.apk` (106,6 MB, `apksigner`: `CN=Android Debug` — sesuai, `key.properties` belum ada). Dua masalah yang diperbaiki di jalan: (1) error JAXB `extractReleaseAnnotations` ternyata **cache Gradle 9.3.1 rusak** (disk pernah penuh) → `~/.gradle/caches/9.3.1/transforms` dihapus, bukan masalah JDK/kode; (2) `permission_handler_android` 14.x mewajibkan compile SDK 37 → `compileSdk = maxOf(flutter.compileSdkVersion, 37)` (targetSdk/minSdk tetap default Flutter). **Dicoba di emulator (10 Nov 2026 07:32):** AVD `media_remote_test` (API 37, arm64, Pixel 6); `app-release.apk` dipasang & dibuka via `am start` → tanpa crash (Impeller OpenGLES). Discovery screen tampil benar ("Terputus", input IP manual, catatan mDNS). Server dijalankan headless (`ServerService.start(8080)` lewat file test sementara, PIN 1234, lalu dihapus); dari emulator diisi `10.0.2.2:8080` → dialog "Pairing dengan Server" → PIN 1234 → **pairing sukses**: HP masuk state "Terhubung" peran SOURCE (STANDBY, tombol Share Screen/Kamera/Mikrofon/Kirim File/YouTube), server mencatat `Google sdk_gphone64_arm64 online=true`. Belum: uji di HP fisik (kamera/screen-capture/mDNS asli), uji WebRTC stream nyata, signing dengan keystore asli

- [x] **Dua bug runtime ditemukan & diperbaiki lewat uji emulator (10 Nov 2026 07:35–07:52)** — ditemukan karena user melaporkan Share Screen force close:
  1. **Share Screen force close** (`SecurityException: Starting FGS with type microphone … requires FOREGROUND_SERVICE_MICROPHONE + RECORD_AUDIO`). Sebab: `ScreenCaptureService.onStartCommand` selalu `startForeground` dengan tipe `mediaProjection|camera|microphone` sekaligus, padahal Android 14+ mewajibkan izin runtime untuk tipe `microphone`/`camera` saat itu juga — untuk share layar polos belum di-grant. Perbaikan: tipe dihitung dari aksi (`EXTRA_WITH_MIC`) → `mediaProjection` saja, `+microphone` hanya bila mic ikut; `startForeground` dibungkus try/catch + `stopSelf()` agar penolakan OS tidak meng-crash aplikasi; izin mic diminta **sebelum** service start, dan bila ditolak share layar lanjut tanpa audio. File: `android/.../ScreenCaptureService.kt`, `android/.../MainActivity.kt`, `lib/features/screen/screen_capture_service.dart`, `lib/features/webrtc/rtc_sender.dart`. **Terverifikasi:** `dumpsys` menunjukkan `isForeground=true types=0x00000020` (= MEDIA_PROJECTION saja), dialog izin Android muncul, capture aktif (indikator rekam layar).
  2. **Preview lokal gagal render** — banner merah "Call initialize before setting the stream" tiap share kamera/mikrofon. Sebab: `RTCVideoRenderer.initialize()` async tapi `srcObject` diisi di baris berikutnya tanpa `await`. Perbaikan: `_init()` async (await initialize → set srcObject → setState), placeholder spinner sampai siap, `didUpdateWidget` untuk ganti stream, dispose aman via flag `_disposed`. File: `lib/ui/widgets/local_preview.dart`. **Terverifikasi:** preview kamera tampil, "Ganti Kamera" & "Stop Kirim" jalan.
- [x] **Smoke test seluruh tombol di emulator (API 37)** — Minta Tampil → "Menunggu persetujuan operator"; Share Kamera → preview + ganti/stop; Mikrofon → OK; Kirim File → layar galeri/berkas (mp4/mkv/mov/jpg/png/webp/mp3, maks 2 GB); YouTube → link ter-parse jadi ID & terdaftar di server ("Dikirim dari HP ini" + Minta tampil/Tutup); Share Screen → dialog izin Android + capture aktif. Tidak ada yang force close. Reconnect terlihat bekerja saat server dimatikan ("Menyambung ulang…"). Server dijalankan headless (`ServerService` lewat file test sementara, dihapus setelah dipakai) karena **server GUI desktop belum bisa jalan: Xcode belum terpasang**. Karena itu **video belum pernah benar-benar sampai & dirender di stage server** — butuh server macOS (Xcode) atau PC Windows
- [x] B12.2 GitHub Actions — `.github/workflows/build.yml`: `test` (matrix 2 app: pub get, analyze, test), `windows` (build, zip `NSVC-Server-windows-x64.zip`, Inno Setup via ISCC/choco, versi dari tag atau pubspec), `android` (Temurin 17, signing dari secrets `ANDROID_KEYSTORE_BASE64/…PASSWORD/KEY_PASSWORD/KEY_ALIAS` bila ada, APK), `release` (tag `v*`, lampirkan zip+setup+APK). YAML valid (PyYAML); **belum pernah jalan** — repo belum punya remote GitHub
- [x] B12.3 Inno Setup — `installer/media_server.iss` (`media_server.exe`, x64, admin, `/DAppVersion`, output `installer/Output/NSVC-Server-Setup-<ver>.exe`, aturan firewall `NSVC Server HTTP/WebSocket` TCP 8080, `NSVC Server mDNS` UDP 5353, `NSVC Server WebRTC` program rule UDP+TCP — profil private+domain, dihapus saat uninstall; vc_redist opsional dari `installer/redist/`; data `%APPDATA%` tidak dihapus), `installer/README.md`. `.gitignore`: `installer/Output/`, `installer/redist/`. **Belum dikompilasi** (tidak ada ISCC di Mac)
- [x] B12.4 README.md — root `README.md` (fitur, quick start, jaringan & troubleshooting, developer, rilis, keamanan, status)
- [x] Widget test sisa `docs/10`: `devices_page_test.dart` (3), remote `discovery_screen_test.dart` (3)
- [x] **Backlog QR pairing** (CLAUDE.md) — `features/pairing/pairing_qr.dart` (**identik** di kedua app: `nsvc://pair?host=&port=&pin=&name=`, validasi host/port/PIN 4 digit), server tombol "Tampilkan QR" di kartu PIN sidebar (`qr_flutter`), remote `ui/screens/qr_scan_screen.dart` (`mobile_scanner`, hanya QR) + tombol "Pindai QR dari server" di Discovery → langsung connect tanpa dialog PIN. Test `pairing_qr_test.dart` (2, kedua app). Belum dicoba dengan kamera asli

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
- [x] Backlog: fallback scan QR (IP+port+PIN) untuk kasus mDNS gagal — selesai (Fase 12) (diminta `CLAUDE.md`, belum ada di BUILD.md).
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

1. [x] `.gitignore` baris `docs` **dihapus** → `docs/` ikut commit.
2. [x] Hotkey scene **ikut docs**: 1–9 → Preview, Shift+1–9 → Program (tombol fisik, termasuk numpad). Juga Ctrl/Cmd+S simpan isi Preview sebagai scene (docs/09). Test di `widgets_test.dart`.
3. [x] **F11** = toggle output fullscreen di halaman Stage (Esc tetap keluar).
4. [x] `minSdk` **dipertahankan 24** (default Flutter); `docs/01`, `docs/05`, README diperbarui.
5. [x] Firewall installer **tetap Private+Domain** (membuka port di profil Public = server terbuka di Wi-Fi publik). README installer menjelaskan cara mengubah profil jaringan ke Private.
6. [x] Kolom STAGE di halaman Perangkat dilebarkan 90 → 104 px; trik skala teks di `devices_page_test.dart` dihapus.
- **[!] Disk Mac nyaris penuh** (228 GB, ±189 GB terpakai). Build Android sempat gagal ENOSPC. Dibersihkan 10 Nov 2026: scratch eksperimen agent, `~/.gradle/caches/{8.4,8.7,8.14,9.2.0,9.8.1,9.3.1/transforms}`, distribusi Gradle lama di `~/.gradle/wrapper/dists` (sisa `gradle-9.3.1-all`), `media_server/build`. Semua bisa diunduh/dibuat ulang. Build APK release butuh ±6 GB ruang kosong.
- Peringatan Gradle (tidak memblokir): `flutter_webrtc` dan `nsd_android` masih memakai Kotlin Gradle Plugin lama (perlu migrasi "Built-in Kotlin" dari pembuat plugin).

## Port custom (10 Nov 2026 08:15)

- [x] **Port default 8080 → 45678** (`kDefaultPort` di `media_server/lib/core/config/app_config.dart`, dicerminkan di `media_remote/lib/features/discovery/discovered_server.dart`). Alasan: 8080 terlalu umum (Tomcat, dev server, proxy) sehingga rawan bentrok di PC user. 45678 dipilih di rentang 32768–49151 — **di bawah** rentang ephemeral Windows/macOS (49152–65535) jadi tidak pernah direbut OS untuk koneksi keluar, di luar rentang relay TURN (49160–49200) dan mDNS (5353), serta mudah diketik di HP saat input alamat manual.
- [x] **Fallback port otomatis** — `ServerService.start()` mencoba port pilihan lalu port berikutnya (maks `kPortProbeLimit` = 20) bila terpakai. Penting karena akan ada >2 PC dan bisa ada aplikasi lain/instance kedua di PC yang sama. `shelf_io.serve` diubah dari `shared: true` → default (`false`): dengan `shared: true` dua bind ke port sama sama-sama berhasil (SO_REUSEPORT) sehingga port terpakai tidak terdeteksi dan trafik terbelah diam-diam.
- [x] **Port aktif yang diumumkan, bukan port config** — `server_runtime.dart` (mDNS + activity feed) dan sidebar/QR di `app_shell.dart` kini memakai `boundPort`/`serverStatusProvider.port`. Kalau tidak, HP akan diberi port yang salah saat fallback terjadi.
- [x] **Field Port di Pengaturan** (`settings_page.dart`) — validasi 1024–65535, plus keterangan default & perilaku fallback. Sebelumnya port hanya bisa diubah dengan mengedit file JSON.
- [x] **Firewall rentang** — installer Inno (`installer/media_server.iss`) dan `docs/05-platform-config.md` membuka TCP **45678-45697** (default + fallback), bukan satu port.
- [x] **Test baru** `media_server/test/server_port_test.dart` — default bukan port umum & di luar rentang ephemeral; port terpakai → server pindah ke port berikutnya dan status melaporkan port yang benar.
- [x] Docs diselaraskan: `CLAUDE.md` (+ aturan port), `README.md`, `docs/01,02,03,04,05,09,12`.
- [x] **Verifikasi ulang di emulator dengan port 45678** — input alamat **tanpa port** (`10.0.2.2`) otomatis jadi `10.0.2.2:45678`; pairing PIN sukses; Minta Tampil, Share Kamera (+preview, ganti, stop), Mikrofon, Kirim File, YouTube, Share Screen (`types=0x00000020`, capture aktif) semua jalan tanpa force close. Test: server 165, remote 68 lulus; analyze bersih.

---

# NSVC v2 — multi-PC, UI baru, kontrol penuh dari HP

Permintaan user 10 Nov 2026 (12 poin). Rencana lengkap: `/Users/dandiramdani/.claude/plans/pasted-content-id-c4d2-plan-md-jolly-rivest.md`. Estimasi total: 9–12 sesi.

## Keputusan v2 (disepakati sebelum eksekusi)

| Topik | Keputusan |
|---|---|
| Poin 1 — multi-PC | **Serentak**, 1 HP → 8+ PC |
| Beban encoder | Semua PC terima kualitas sama |
| Poin 2 — model desktop | HP bisa minimize/restore jendela server; sending dijeda saat minimize |
| Poin 5 — platform server | Fokus Windows dulu, macOS ditunda |
| Poin 6 — UI Android | Preview besar + action bar bawah (gaya Zoom) |
| Poin 9 — operator | Approval dihapus, Studio bisa dipakai HP mana saja |
| Poin 12 — audio 2 arah | Tombol khusus, default OFF |
| Poin 12 — back button | Diblokir + info "Tekan Stop dulu" |
| Poin 3/4 — PC tersimpan | Tidak auto-connect; tampil tanpa PIN ulang, sambung saat diketuk |
| Poin 11 — resolusi | Auto + 480p/720p/1080p |
| Cara kerja | Bertahap per kelompok; tiap tahap bisa dijalankan & diuji |

## Risiko utama

1. **8 encoder paralel di HP** — batas fisik libwebrtc; resolusi diturunkan adaptif, batas asli diukur di B11.3.
2. **Belum ada PC Windows/Xcode** — tiap tahap diverifikasi dengan test + emulator; verifikasi video sungguhan menunggu PC.
3. **Protokol v2 memutus kompatibilitas** — APK & server lama tidak bisa saling bicara setelah ini; harus di-update bersamaan.

## Tahap v2

### Tahap 0 — Fondasi: shared protocol & SQLite (1 sesi) ✅
- [x] **0A** paket `shared/` (`nsvc_shared`) — `protocol.dart`, `ice_filter.dart`, `rtc_stats.dart`, `sdp_utils.dart`, `log_redactor.dart`, `pairing_qr.dart` jadi satu sumber kebenaran. File lama di kedua app jadi re-export shim.
- [x] **0B** SQLite `nsvc.db` di `media_remote` + tabel `saved_servers` + `ServerDao` (upsert/list/delete/markConnected/clearToken). Test: 5 lulus dengan `sqflite_common_ffi` in-memory.
- [x] **0C** Tipe pesan baru: `server_info`, `window_command`, `window_state`, `resolution_request`, `talkback_offer/answer/ice` + enum `WindowCommand`/`WindowState`/`ResolutionPreset`. `docs/03-protocol.md` + `CLAUDE.md` diperbarui.
- [x] Verifikasi: analyze bersih di 3 paket (shared/server/remote); server 165 test, remote 73 test (68 lama + 5 DAO baru).
- Commit `f84e042`.

### Tahap 1 — Fondasi Multi-PC di Android (2–3 sesi)
- [ ] **1A** `ConnectionManager` menggantikan `SignalingClient` — `Map<serverId, ServerConnection>`, tiap koneksi punya `_channel`/`_token`/handler sendiri.
- [ ] **1B** `PeerSession` menggantikan singleton `RtcSender` — satu `RTCPeerConnection` per server, satu `MediaStream` di-`addTrack` ke semua PC. Resolusi adaptif dari jumlah PC.
- [ ] **1C** Daftar PC tersimpan di SQLite — DiscoveryScreen tampilkan "Tersimpan" (dari DB) + "Ditemukan" (mDNS), sambung tanpa PIN bila token masih valid.
- [ ] **1D** `session_store` dibungkus baca dari SQLite (backward compat).
- Verifikasi: test unit (3 koneksi simultan, broadcast stream), emulator (connect-disconnect-reconnect tanpa PIN).

### Tahap 2 — UI Android Baru (2 sesi)
- [ ] **2A** Layout baru 3 layar: `DiscoveryScreen` (full-screen, saved + mDNS), `DashboardScreen` (menggantikan `HomeScreen` — idle besar/sharing preview), `ServerListSheet` (bottom sheet daftar PC).
- [ ] **2B** `PopScope` + lifecycle — back diblokir saat share dengan snackbar "Tekan Stop dulu".
- [ ] **2C** `wakelock_plus` + `MediaForegroundService` (perluasan dari `ScreenCaptureService`) untuk camera/mic — layar mati tetap jalan.
- [ ] **2D** `AppConfig.autoApproveShowRequest` dipaksa `true`, UI toggle dihapus (poin 9).
- Verifikasi: emulator — swipe discovery → dashboard → share → STOP → back.

### Tahap 3 — UI Server Windows + QR (1–2 sesi)
- [ ] **3A** Layar utama server: latar gelap, QR besar di tengah (≥300×300), teks IP:port + PIN besar di bawah, daftar HP.
- [ ] **3B** `server_info` saat `hello_ack` (OS, name, MAC via `getmac`/`ifconfig`, best-effort).
- [ ] **3C** Handler `window_command` di server (minimize/restore via `window_manager`), tombol di `ServerListSheet` HP.
- [ ] **3D** Port unik per PC — sudah ada (45678 + fallback +20); tinggal pastikan QR berisi port aktual.
- Verifikasi: build server di macOS (dev; menunggu Xcode) atau Windows.

### Tahap 4 — Resolusi, Audio 2 Arah & Lifecycle (2 sesi)
- [ ] **4A** Kontrol resolusi di `DashboardScreen` — Auto/480p/720p/1080p via `resolution_request` broadcast; `MediaStreamTrack.applyConstraints` + hilangkan hardcode 1280×720 di 3 tempat (`startCamera`:132-140, `startScreen`:198-205, `switchCamera`:482-489).
- [ ] **4B** Audio 2 arah (talkback) — HP: tombol default OFF, `onTrack` + `Helper.setSpeakerphoneOn` route audio; server: capture mic + `talkback_offer`. File baru: `talkback_receiver.dart` (remote), `talkback_sender.dart` (server).
- [ ] **4C** Layar mati tetap jalan — `WidgetsBindingObserver`: `paused`→jangan stop, `detached`→disconnect; wakelock aktif saat share.
- [ ] **4D** Volume HP silent saat share video (platform channel), server putar; toggle "Audio di HP juga" opsional.
- Verifikasi: emulator — ganti resolusi, `adb shell input keyevent KEYCODE_POWER` → stream tetap jalan.

### Tahap 5 — Polish & Integrasi (1 sesi)
- [ ] **5A** Test end-to-end multi-PC: emulator → 2 headless server → stream ke keduanya; reconnect per server.
- [ ] **5B** Update `docs/01-requirements.md` (hapus "multi-server di luar scope"), `docs/11-roadmap.md`, `CLAUDE.md` (sudah sebagian).
- [ ] **5C** Test baru: `connection_manager_test`, `peer_session_test`, `resolution_test`, `talkback_test`; update test lama yang pakai `signalingClientProvider`.

## Dependensi v2 yang akan ditambahkan

| Paket | Tujuan | App | Status |
|---|---|---|---|
| `sqflite` + `path` | Database PC tersimpan | remote | ✅ Tahap 0 |
| `sqflite_common_ffi` | Test in-memory | remote (dev) | ✅ Tahap 0 |
| `wakelock_plus` | Layar tetap nyala | remote | ⏳ Tahap 2 |

**Tidak ada dependensi internet atau cloud.** Semua tetap di LAN.

## Catatan v2

- Server GUI desktop masih belum bisa dijalankan di mesin ini (Xcode belum terpasang). Verifikasi end-to-end video menunggu PC Windows atau Xcode penuh.
- Flakiness pre-existing di `server_port_test.dart` saat `flutter test` paralel — lulus 100% dengan `-j 1`. Bukan regresi dari Tahap 0.
- Setelah Tahap 1 selesai, protokol tidak backward compatible. APK & server harus di-update bersamaan.
