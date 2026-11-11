# 04 — Struktur Kode & State Management

Keduanya memakai **Riverpod** (`flutter_riverpod`, Notifier API tanpa codegen). Konvensi: `core/` tanpa UI dan tanpa Flutter widget; `features/<nama>/` berisi model + service + provider; `ui/` hanya widget.

## `media_server/lib/`

```text
lib/
├── main.dart                         ProviderScope + FluentApp + init window/acrylic
├── core/
│   ├── protocol/
│   │   ├── protocol.dart             SignalMessage, MessageType, enum (identik dengan remote)
│   │   └── payloads.dart             typed payload helpers
│   ├── network/
│   │   ├── server_service.dart       shelf server :45678, /health /ws /api
│   │   ├── ws_connection.dart        satu koneksi WS: send/receive/close
│   │   └── signaling_hub.dart        auth, router pesan per type, otorisasi role
│   ├── config/
│   │   ├── app_config.dart           model config (port, transport, ice, budget, maxStreams…)
│   │   └── config_store.dart         baca/tulis JSON di app support dir
│   └── logger/
│       └── app_logger.dart           ring buffer 2000 + file harian, provider stream
├── features/
│   ├── discovery/mdns_broadcaster.dart
│   ├── devices/
│   │   ├── connected_device.dart
│   │   └── device_registry.dart      ping loop, stats intake, block/rename/role
│   ├── webrtc/
│   │   ├── peer_manager.dart         deviceId → RTCPeerConnection
│   │   ├── media_source.dart         sourceId, deviceId, kind, MediaStream
│   │   ├── renderer_pool.dart
│   │   ├── quality_planner.dart      murni: posisi → profil → budget → hysteresis
│   │   ├── quality_manager.dart      kirim quality_request, adaptasi loss/RTT
│   │   ├── rtc_stats.dart            parser getStats (identik di remote)
│   │   └── ice_filter.dart           filter candidate per TransportMode
│   ├── relay/
│   │   ├── relay_manager.dart        (v3) hub/sub-relay: tree, penugasan, fan-out 1 stream → ≤ maxRelayLeaves anak
│   │   ├── topology_builder.dart     (v3) fungsi murni: laporan HP → tree BFS (fan-out, kedalaman, HP penerus)
│   │   ├── relay_topology.dart       (v3) penugasan PC ini + validasi topology_update beralamat
│   │   ├── relay_leaf.dart           (v3) penerima: relay_offer dari induk, validasi from == parentId
│   │   ├── relay_identity.dart       (v3) ip:port & hostname PC ini untuk field to
│   │   └── hub_election.dart         (v3.4) re-export aturan shared + isSelfHubId/announcedBackupId
│   ├── content/
│   │   ├── shared_content.dart
│   │   └── content_registry.dart
│   ├── stage/
│   │   ├── layout.dart               SlotRect, StageLayout, builtInLayouts
│   │   ├── stage_state.dart          Slot, StageBus (preview/program), StageState
│   │   ├── stage_controller.dart     Notifier<StageState>, aksi murni
│   │   ├── stage_sync.dart           listener → stage_state ke device, quality recompute
│   │   └── scenes.dart               Scene model + SceneStore
│   ├── network/network_settings.dart  draf & validasi halaman Jaringan, config_update
│   ├── network/ice_server_probe.dart  tombol Tes: STUN binding (UDP) / TCP connect
│   ├── audio/audio_mixer.dart
│   ├── player/slot_player.dart       media_kit Player per sourceId
│   ├── player/media_control_service.dart  handler `control` dari HP: play/pause/stop/seek/volume/mute/loop/playAt (v2)
│   ├── upload/file_store.dart        whitelist ekstensi, sanitasi nama, folder uploads/
│   ├── upload/upload_service.dart    route HTTP /api/upload, /api/files (+Range, pull token), UploadRegistry
│   ├── upload/pull_token_store.dart  (v3.5) token tarik per berkas (1 jam), dicabut saat delete
│   ├── upload/upload_chain.dart      (v3.5) ChainDownloader (node) + UploadChain (hub): .part, Range, verifikasi
│   ├── youtube/youtube_service.dart  handler youtube_open/close, batas 2 aktif
│   ├── youtube/youtube_player_pool.dart  webview_windows + HTML IFrame API, 1 webview/video
│   ├── wallpaper/wallpaper_service.dart
│   └── settings/settings_controller.dart
└── ui/
    ├── shell/
    │   ├── app_shell.dart            NavigationView + pane header/footer
    │   └── title_bar.dart
    ├── theme/app_theme.dart          warna, FluentThemeData gelap
    ├── pages/
    │   ├── home_page.dart
    │   ├── devices_page.dart
    │   ├── content_page.dart
    │   ├── stage_page.dart
    │   ├── network_page.dart
    │   ├── settings_page.dart
    │   ├── log_page.dart
    │   └── output_page.dart          jendela kedua / fullscreen
    └── widgets/
        ├── stat_card.dart  ping_badge.dart  transport_chip.dart  device_avatar.dart
        ├── on_air_badge.dart  live_badge.dart  section_header.dart  empty_state.dart
        ├── vu_meter.dart  sparkline.dart
        └── stage/
            ├── stage_canvas.dart     Stack+Positioned dari layout
            ├── slot_view.dart        RTCVideoView / Video / Image / webview / placeholder
            ├── source_list.dart      panel kiri drag source
            ├── layout_picker.dart
            ├── scene_bar.dart
            └── mixer_panel.dart
```

## `media_remote/lib/`

```text
lib/
├── main.dart
├── core/
│   ├── protocol/protocol.dart        shim: export 'package:nsvc_shared/...'
│   ├── config/session_store.dart     shared_preferences: deviceId, lastServer, pin, name
│   ├── database/
│   │   ├── server_dao.dart           SQLite: tabel saved_servers (v2)
│   │   └── session_migration.dart    migrasi v1 (SharedPreferences) → v2 (SQLite), sekali
│   └── logger/app_logger.dart
├── features/
│   ├── discovery/
│   │   ├── mdns_scanner.dart
│   │   └── discovered_server.dart
│   ├── signaling/
│   │   ├── connection_manager.dart   ORCHESTRATOR: Map<serverId, ServerConnection> (v2)
│   │   ├── server_connection.dart    satu koneksi WS: channel, token, handler
│   │   ├── signaling_client.dart     wrapper backward-compat atas ConnectionManager
│   │   ├── remote_config.dart        config per server (ICE, transport, profil)
│   │   └── connection_state.dart
│   ├── webrtc/
│   │   ├── peer_session_manager.dart ORCHESTRATOR: Map<serverId, PeerSession> (v2)
│   │   ├── peer_session.dart        satu RTCPeerConnection + offer/answer/ice
│   │   ├── hub_selector.dart        (v3) pilih hub, teruskan sinyal relay + file_uploaded bertarget (v3.5)
│   │   ├── rtc_sender.dart           wrapper backward-compat atas PeerSessionManager
│   │   ├── talkback_receiver.dart    talkback_offer/answer/ice → audio server→HP (v2)
│   │   ├── rtc_stats.dart            parser getStats (identik di server), stats tiap 2 s
│   │   ├── quality_applier.dart      quality_request → target setParameters
│   │   └── ice_filter.dart
│   ├── screen/screen_capture_service.dart   MethodChannel ke Kotlin foreground service
│   ├── settings/remote_settings.dart  pengaturan persisten (preset/skala/mic) + SettingsController (v2)
│   ├── stage/stage_status.dart       state dari stage_state
│   ├── upload/upload_service.dart    dio progress, SHA-256, planUploadTargets chain/mesh
│   ├── youtube/youtube_url.dart      parse videoId
│   └── stage/studio_control.dart     stage_command (operator)
└── ui/
    ├── theme/app_theme.dart
    ├── screens/
    │   ├── discovery_screen.dart     layar 1: PC tersimpan + mDNS + scan QR
    │   ├── pairing_dialog.dart
    │   ├── dashboard_screen.dart     tab Bagikan (dari MainNavScreen): idle / preview share
    │   ├── main_nav_screen.dart      kerangka 5 tab + ConnectionBar + PopScope (v2)
    │   ├── servers_screen.dart       tab Daftar PC (v2)
    │   ├── media_screen.dart         tab Media: sub-tab File / YouTube & Web (v2)
    │   ├── settings_screen.dart      tab Pengaturan (v2)
    │   ├── studio_screen.dart
    │   ├── upload_screen.dart        isi sub-tab File (embedded dari MediaScreen)
    │   ├── link_screen.dart          isi sub-tab YouTube & Web (embedded dari MediaScreen)
    │   └── qr_scan_screen.dart
    └── widgets/
        ├── stage_banner.dart
        ├── connection_bar.dart
        ├── local_preview.dart
        ├── connected_servers_list.dart  daftar PC bersama: dipakai tab Daftar PC & ServerListSheet (v2)
        └── server_list_sheet.dart    sheet daftar PC + disconnect + window command (v2)
```

**Perubahan v2 pada remote:**

- `signaling_client.dart` dan `rtc_sender.dart` **tidak** lagi menyimpan logika sendiri —
  keduanya wrapper tipis. Logika pindah ke `ConnectionManager` / `PeerSessionManager`.
- `ConnectionManager` dan `PeerSessionManager` saling/react: server yang baru
  terhubung langsung menerima stream yang sedang aktif.
- `peer_session_manager.dart` punya `adaptiveWidth`/`adaptiveHeight` (fungsi murni,
  bisa diuji tanpa WebRTC native) yang menurunkan resolusi saat jumlah PC tujuan bertambah.
- `setResolution()` di `PeerSessionManager` menerapkan preset secara nyata:
  kamera dibuka ulang pada ukuran baru (via `replaceTrack`, tanpa negosiasi
  ulang), dan preset/skala dipasang di encoder (`scaleResolutionDownBy`).
- `capture_sizing.dart` (remote) berisi seluruh perhitungan ukuran yang bisa
  diuji tanpa native: `adaptiveWidth`/`adaptiveHeight`, `CaptureScale`
  (100%/75%/50%), `planCapture()` (rencana per mode share),
  `serverScaleToCapture()` (terjemahan `scaleDown` server terhadap capture
  lokal), dan `videoConstraints()` (constraint yang dikirim ke capture).
- `setCaptureScale()` di `PeerSessionManager` mengatur skala output untuk
  **semua** PC tujuan (satu encoder per PeerSession).

## Provider Utama (server)

| Provider | Tipe | Isi |
|---|---|---|
| `configProvider` | `AsyncNotifier<AppConfig>` | config persisten |
| `loggerProvider` | `Provider<AppLogger>` | logger |
| `serverServiceProvider` | `Provider<ServerService>` | start/stop shelf; `keepAlive` |
| `signalingHubProvider` | `Provider<SignalingHub>` | dependensi: device registry, peer manager, stage, content |
| `deviceRegistryProvider` | `Notifier<Map<String, ConnectedDevice>>` | perangkat |
| `peerManagerProvider` | `Provider<PeerManager>` | PC per device, emit `MediaSource` |
| `rendererPoolProvider` | `Provider<RendererPool>` | renderer lazy |
| `contentRegistryProvider` | `Notifier<Map<String, SharedContent>>` | semua sumber |
| `stageControllerProvider` | `Notifier<StageState>` | preview/program/transisi |
| `sceneStoreProvider` | `Notifier<List<Scene>>` | scene persisten |
| `audioMixerProvider` | `Notifier<MixerState>` | volume/mute per source |
| `qualityManagerProvider` | `Provider<QualityManager>` | listen stage → quality_request |
| `pinProvider` | `Notifier<String>` | PIN pairing |
| `mdnsProvider` | `AsyncNotifier<MdnsStatus>` | status broadcast |

Semua provider berumur panjang dideklarasikan dengan `Ref.keepAlive()` atau dibuat di `main` lewat `ProviderContainer` agar tidak ter-dispose saat halaman berganti.

## Alur Data Stream

1. `PeerManager.onTrack(deviceId, streamId, MediaStream)` → buat `MediaSource(sourceId: "$deviceId:$streamId")` → `contentRegistry.addLive(source)`.
2. `MediaStream` **hanya dipegang** `PeerManager` (map `sourceId → MediaSource`).
3. Siapa pun yang ingin menampilkan memanggil `rendererPool.acquire(sourceId, viewKey)` → `RTCVideoRenderer` yang sudah `initialize()` dan `srcObject` diset. `release(viewKey)` saat widget dispose. Pool membatasi jumlah aktif (`maxRenderers`, default 16) dan mencatat ke log bila penuh.
4. Widget `SlotView` memakai `ConsumerStatefulWidget`: acquire di `initState`/saat `sourceId` berubah, release di `dispose`. `viewKey = "$pageName:$busName:$slotIndex"` sehingga thumbnail Konten, Preview, dan Program masing-masing punya renderer sendiri untuk stream yang sama.
5. `StageController` hanya menyimpan `sourceId`; tidak menyentuh renderer.
6. Saat `stream_stop`/device putus: `PeerManager` menandai `MediaSource.signalLost = true`, `contentRegistry.markLost(sourceId)`, `StageController.onSourceLost(sourceId)` menjalankan timer N detik lalu `clearSource(sourceId)`.

## Paket & Alasan

| Paket | App | Alasan | Platform |
|---|---|---|---|
| `flutter_riverpod` | keduanya | state terpusat, testable tanpa widget | semua |
| `flutter_webrtc` | keduanya | WebRTC resmi untuk Flutter; getDisplayMedia Android, setParameters, getStats | Android, Windows, macOS |
| `nsd` | keduanya | mDNS register (server) & discover (remote), API sederhana | Android, Windows, macOS |
| `shelf`, `shelf_router`, `shelf_web_socket`, `shelf_multipart` | server | HTTP+WS ringan, murni Dart | desktop |
| `path_provider` | server | app support dir untuk config/media | desktop |
| `media_kit`, `media_kit_video`, `media_kit_libs_video` | server | pemutar file video hardware-decoded di Windows/macOS | desktop |
| `window_manager` | server | title bar hidden, ukuran minimal, fullscreen | desktop |
| `screen_retriever` | server | enumerasi monitor | desktop |
| `fluent_ui` | server | widget Windows-style | semua |
| `flutter_acrylic` | server | acrylic/mica | Windows, macOS |
| `system_theme` | server | aksen sistem (opsional) | desktop |
| `network_info_plus` | server | IP LAN untuk ditampilkan | desktop |
| `uuid` | keduanya | id pesan/device | semua |
| `intl` | server | format waktu | semua |
| `webview_windows` | server | YouTube embed di Windows | Windows |
| `webview_flutter` / `flutter_inappwebview` | server | YouTube embed di macOS (lihat 09/B9.4) | macOS |
| `win32`, `ffi` | server | wallpaper Windows | Windows |
| `web_socket_channel` | remote | klien WS | Android |
| `dio` | remote | upload multipart dengan progress & cancel | Android |
| `file_picker` | remote | pilih file | Android |
| `shared_preferences` | remote | deviceId, server terakhir | Android |
| `permission_handler` | remote | kamera/mic/notifikasi | Android |
| `device_info_plus` | remote | model, OS | Android |
| `crypto` | shared | SHA-256 streaming untuk checksum upload berantai (Stage 5) | semua |

## Konvensi

- Semua pesan keluar lewat `SignalingHub.send(deviceId, SignalMessage)`; tidak ada akses langsung ke `WebSocketChannel` dari feature.
- Error per device dibungkus `try/catch` di hub dan dicatat ke `AppLogger` dengan `deviceId`; tidak boleh menjatuhkan loop server.
- Model immutable dengan `copyWith`; tidak memakai codegen (freezed) untuk menjaga setup sederhana.
- `protocol.dart` dites di keduanya dengan test yang sama (`test/protocol_test.dart`).
