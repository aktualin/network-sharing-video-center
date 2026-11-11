# 10 — Rencana Testing

Langkah eksekusi dan lembar hasil uji manual: [`12-manual-test-checklist.md`](12-manual-test-checklist.md). Skrip pencatat performa: `tools/perf_snapshot.ps1` (Windows), `tools/perf_snapshot.sh` (macOS).

## Unit Test (`flutter test`)

| Area | File | Kasus |
|---|---|---|
| Protokol | `test/protocol_test.dart` (kedua app) | round-trip JSON semua type; tolak versi tidak didukung; tolak field hilang; enum parse/unknown; `topology_update` beralamat + `childOwners` |
| Relay — tree (v3) | `test/topology_builder_test.dart` | BFS deterministik 1/8/20/21/50/100 PC; fan-out 16/20/25/4/1; kedalaman; tidak ada node > fan-out; HP penerus per edge; reflow; `unassigned` |
| Relay — penugasan (v3) | `test/relay_topology_test.dart` | parsing `topology_update` beralamat valid/tidak; konsistensi role ↔ anak; `childOwners` wajib; dedupe + revision; clear |
| Relay — keputusan lama (v3) | `test/relay_test.dart` | dedupe kandidat; `plannedLinks`; identitas `ip:port`/hostname; `sourceId` relay tetap terpecah `SourceId` |
| Hub failover (v3.4) | `test/hub_election_test.dart` | `HubEndpoint` parse/normalize (tolak IPv6/skema); pemenang konflik deterministik (`resolveHubConflict`/`hubConflict`); monitor heartbeat (tanpa sampel, batas 1,5 s, perpanjangan, reset); `failoverTarget`; `isSelfHubId`/`announcedBackupId`/`nodeIdsFor` |
| Hub selection (remote, v3) | `media_remote/test/hub_selector_test.dart` | target sesi mesh vs hub; penerusan `to`; penugasan beralamat tidak mengubah hub HP; heartbeat hanya dari hub aktif; hub Stage 3 tidak di-failover; 3 heartbeat hilang → backup/mesh; `backupId` disimpan |
| Signaling state machine (remote) | `test/signaling_client_test.dart` | mock WS: connect→hello→ack; PIN salah→error→closed; reconnect backoff 1/2/5/10; pong dibalas < 50 ms |
| SignalingHub (server) | `test/signaling_hub_test.dart` | pesan sebelum hello ditolak; role source kirim stage_command → FORBIDDEN; blocked device ditolak; PIN brute-force lockout |
| DeviceRegistry | `test/device_registry_test.dart` | RTT moving average 5 sampel; offline setelah 3 ping; riwayat 60 s terpotong |
| StageController | `test/stage_controller_test.dart` | setLayout mempertahankan slot; assign/clear/swap; take deep copy; showSingleNow; recallScene dengan resolver; onSourceLost→tick→kosong setelah grace; autoFill; satu source di banyak slot |
| Status device | `test/stage_sync_test.dart` | on_air > preview > standby; hanya kirim saat berubah |
| QualityManager | `test/quality_manager_test.dart` | main=high, kecil=low; budget 25 Mbps dengan 9 stream → total ≤ budget; hysteresis; loss>5% turun |
| IceFilter | `test/ice_filter_test.dart` | parse protocol dari candidate string; udp_only buang tcp; tcp_only buang udp |
| YouTube URL | `test/youtube_url_test.dart` | `watch?v=`, `youtu.be/`, `shorts/`, `embed/`, dengan query tambahan, invalid |
| Upload | `test/upload_service_test.dart` | sanitasi nama (`../`, spasi, unicode); tolak ekstensi; tolak > 2 GB; 401 tanpa token; 403 DELETE non-operator; **upload langsung auto-show di Program** |
| Layout | `test/layout_test.dart` | semua rect dalam 0–1; grid3x3 9 slot; z-order pip |
| OutputManager | `test/output_manager_test.dart` | `enable()` ditolak saat Program kosong; `autoEnable()` dilewati bila hanya 1 monitor; `programHasContent` mengikuti stage |
| StageController (aditif) | `test/stage_controller_test.dart` | `showAdditive`: sumber baru di depan tanpa menendang yang lama; idempoten; layout menyesuaikan jumlah sumber |
| MediaSync (remote) | `media_remote/test/media_sync_test.dart` | berkas sama di beberapa PC jadi satu kelompok (kunci nama+ukuran+pengirim); `fileIdByServer` per PC |
| Daftar PC & Pengaturan (remote) | `media_remote/test/servers_settings_test.dart` | tile PC (status/transport/ping/OPERATOR, tombol minimize/restore/putus); ServerListSheet identik dengan tab; pengaturan tersimpan, dimuat ulang, dan diterapkan ke PeerSessionManager |

## Widget Test

| Widget | Kasus |
|---|---|
| `StagePage` | render Preview/Program; drag sumber ke slot Preview → assign; tekan TAKE → Program sama dengan Preview; Space memicu take |
| `DevicesPage` | tabel kosong → EmptyState; 3 device → 3 baris; klik → panel detail |
| `StageCanvas` | grid2x2 → 4 Positioned dengan rect benar; placeholder "Sinyal hilang" |
| `ContentPage` | kartu live tanpa sumber live → preview "Menyiapkan video…", tombol Program/Preview/Hentikan tetap hidup (stage berubah, konten terhapus saat Hentikan); sumber live muncul belakangan → preview acquire renderer lagi |
| `PooledLiveView` | `acquire()` tidak dipanggil saat widget tree dibangun (fase scheduler bukan `persistentCallbacks`); sumber live muncul belakangan → acquire ulang dan video view tampil |
| `AppLogger` | `log()` dipanggil dari dalam `build()` → tidak melempar "Tried to modify a provider while the widget tree was building"; entri log tetap tercatat |
| `YoutubeSlotView` | ganti sumber → pool player tidak diubah saat build; widget dibuang → `dispose()` tidak memakai `ref` |
| `DiscoveryScreen` (remote) | daftar server; input IP manual; tombol connect |
| `MainNavScreen` (remote) | 5 tab tampil (Daftar PC, Bagikan, Kontrol Studio, Media, Pengaturan); tab awal Bagikan; pindah tab menampilkan layar yang sesuai; tidak ada tombol Mikrofon |
| `HomeScreen` (remote) | banner berubah warna/teks per `StageStatus` |
| Widgets | `PingBadge` warna ambang 50/150; `OnAirBadge` 3 varian; `TransportChip` |

## Integrasi Manual — Matriks

| # | Remote | Server | Fokus |
|---|---|---|---|
| I1 | Emulator API 34 (IP manual 10.0.2.2) | macOS | pairing, kamera + audio mic, stats, Take single |
| I2 | 1 tablet fisik | macOS | mDNS, share layar + foreground service, quality_request, show_request |
| I3 | 4 HP | Windows | grid2x2, scene 1–3, mixer, file upload, YouTube |
| I4 | 9 HP | Windows | grid3x3, budget bitrate, CPU/GPU, renderer pool, output fullscreen monitor 2 |

## Skenario Gagal

| ID | Skenario | Harapan |
|---|---|---|
| F1 | HP keluar app saat ON AIR | slot placeholder "Sinyal hilang" → kosong 10 s; stage_state tidak error; perangkat offline |
| F2 | Wi-Fi HP putus 8 s lalu kembali | WS reconnect ≤ 5 s setelah Wi-Fi; ICE restart; slot tetap; status ON AIR kembali |
| F3 | Server restart | HP reconnect otomatis; PIN lama diterima (rememberPairing); stream dikirim ulang; stage.json dipulihkan |
| F4 | Izin kamera/mic/notif ditolak | pesan jelas; tombol tetap bisa dicoba lagi; tidak crash |
| F5 | Ganti mode transport saat 4 stream aktif | config_update + ICE restart; semua stream kembali ≤ 4 s; kolom Transport berubah |
| F6 | Ganti scene cepat 10× dalam 5 s | tidak ada renderer leak (jumlah renderer kembali ke baseline); UI tetap responsif |
| F7 | 3 show_request bersamaan | antrean tampil berurutan; masing-masing dibalas |
| F8 | PIN salah 5× | lockout IP 5 menit; pesan `retryAfterSec` |
| F9 | Upload 2.1 GB | ditolak 413 sebelum menulis file |
| F10 | HP ke-10 connect saat maxStreams=9 | hello OK, `stream_started` → `error LIMIT_REACHED` |
| F11 | TURN mati di mode relay_only | iceConnectionState failed; UI merah; log jelas |
| F12 | Monitor kedua dicabut saat output aktif | jendela output pindah ke monitor utama / fullscreen utama |

## Pengukuran Performa (server)

Catat per konfigurasi: CPU %, GPU %, RAM MB, bitrate total masuk, fps rata-rata Program, latensi glass-to-glass (stopwatch di HP difoto bersama TV).

| Stream | Layout | Profil | CPU | GPU | RAM | Latensi |
|---|---|---|---|---|---|---|
| 1 | single | high | | | | |
| 2 | side_by_side | high+medium | | | | |
| 4 | grid2x2 | 1 high + 3 low | | | | |
| 9 | grid3x3 | 9 low | | | | |
| 9 | spotlight | 1 high + 4 low + 4 hidden | | | | |

Target: NFR-01 < 300 ms; 9 stream CPU < 70 % di i5 gen 8.

## Checklist Rilis

- [x] `flutter analyze` bersih di kedua app
- [x] `flutter test` hijau di kedua app
- [ ] I1–I4 lulus
- [ ] F1–F12 lulus
- [ ] Tabel performa terisi
- [ ] APK split-per-abi terinstal di 2 vendor berbeda
- [ ] Zip Windows berjalan di mesin bersih (WebView2 ada, DLL lengkap)
- [ ] Installer menambah/menghapus aturan firewall
- [ ] Windows 10 & 11: terbuka tanpa layar hitam (efek jendela fallback solid bila mica/acrylic gagal)
- [ ] Server 1 monitor: share dari HP tidak menutupi dashboard dengan output fullscreen
- [ ] File audio/video dari HP berbunyi di **setiap** PC yang terhubung
- [ ] Bottom nav HP 5 tab, tetap tampil saat berbagi, tanpa tombol Mikrofon
