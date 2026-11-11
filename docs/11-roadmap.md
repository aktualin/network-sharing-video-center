# 11 — Roadmap & Milestone

Estimasi untuk 1 developer penuh waktu. Pemetaan ke langkah `BUILD.md` di kolom terakhir.

| M | Tujuan | Definition of Done | Risiko | Hari | BUILD |
|---|---|---|---|---|---|
| **M0** UI shell dark Fluent | Kerangka server berjalan dengan sidebar, tema, title bar, widget dasar | App buka di macOS/Windows; 7 halaman placeholder; acrylic/mica/solid sesuai OS; widget demo tampil | `flutter_acrylic` + `window_manager` konflik title bar; font Segoe tidak ada di macOS | 3 | B0.1–B0.3, B1.1–B1.2 |
| **M1** Discovery + Pairing + Monitor | HP menemukan server, pairing PIN, tabel perangkat dengan ping | mDNS terlihat di HP fisik; PIN salah ditolak; ping tiap 2 s; tabel update 1 s; kick/block/rename/role berfungsi | mDNS Android `CHANGE_WIFI_MULTICAST_STATE`; emulator tanpa mDNS | 4 | B2.1–B2.6, B3.1–B3.3 |
| **M2** Kamera/Mic 1 HP | Satu HP mengirim kamera & mic, tampil di server | Video tampil < 2 s setelah start; ganti kamera depan/belakang; stop bersih 20× tanpa leak | ICE gagal di jaringan dengan AP isolation; perbedaan `flutter_webrtc` desktop | 4 | B4.1–B4.3 |
| **M3** Multi-HP + Share screen | 4+ HP serentak, share layar Android 14 | 4 HP tampil bersamaan; foreground service notif; satu HP crash tidak mengganggu lainnya; renderer pool refcount benar | Android 14 foreground type; MediaProjection token kadaluarsa; CPU decode | 5 | B5.1–B5.3 |
| **M4** Galeri Konten | Semua sumber terlihat sebagai kartu dengan preview | Grid live/file/YouTube; filter; maks 6 live preview; aksi hover | Thumbnail video via media_kit lambat | 2 | B6.1–B6.2 |
| **M5** Stage: layout + Preview/Program/Take | Compositor inti | 7 layout; drag ke slot; Take cut/fade; showSingleNow; output fullscreen monitor 2; unit test StageController hijau | `desktop_multi_window` dukungan macOS/Windows; sinkron state antar jendela | 6 | B7.1–B7.5 |
| **M6** Scene + mixer + ON AIR di HP + show_request | Alur siaran lengkap | Scene hotkey 1–9; mixer volume/mute/VU; HP banner ON AIR realtime; show_request manual & auto | `setVolume` audio WebRTC di desktop; audioLevel di getStats | 4 | B8.1–B8.4 |
| **M7** File, YouTube, wallpaper | Sumber non-live | Upload 500 MB dengan progress; file di slot via media_kit; YouTube embed Windows+macOS; wallpaper Windows | webview macOS pilihan paket; autoplay YouTube butuh `mute` awal | 4 | B9.1–B9.5 |
| **M8** Kualitas adaptif + transport + TURN | 9 HP mulus | QualityManager membagi budget; `setParameters` berlaku tanpa renegosiasi; 4 mode transport dapat dipilih & terlihat di kolom Transport; coturn compose | `setCodecPreferences` tidak tersedia → SDP munging; ICE-TCP tanpa TURN | 5 | B10.1–B10.5 |
| **M9** Testing & Rilis | Siap pakai | Log page; test unit/widget hijau; I1–I4 & F1–F12 lulus; APK signed; zip Windows dari CI; installer dengan firewall; README | Windows CI gagal karena DLL hilang; Inno Setup di CI | 5 | B11.1–B12.4 |

**Total ≈ 42 hari kerja.**

## Roadmap v2 — Multi-PC dari Android (2026)

v1 menyelesaikan engine broadcast (1 server ↔ banyak HP). v2 mengubah arahnya:
**1 HP → banyak PC**. Satu HP jadi remote universal: bisa menyambung ke beberapa
PC (kantor, rumah, studio) sekaligus, dan stream yang sama dikirim ke semuanya.

| Tahap | Tujuan | Definition of Done | BUILD/TODO |
|---|---|---|---|
| **V0** Fondasi | Paket `nsvc_shared`, SQLite `saved_servers`, 7 tipe pesan baru | 3 paket analyze bersih; test protocol & DAO hijau | Tahap 0 |
| **V1** Multi-PC di Android | `ConnectionManager` & `PeerSessionManager` menggantikan singleton | Satu HP mengirim stream ke 2+ PC; reconnect per PC independen | Tahap 1 |
| **V2** UI Android baru | Discovery (tersimpan + mDNS), Dashboard, ServerListSheet, wakelock, PopScope | Back diblokir saat share; HP mati tak menghentikan stream | Tahap 2 |
| **V3** UI Server + QR | QR besar, IP:port + PIN besar, daftar HP, `server_info`, `window_command` | HP scan QR langsung terhubung; operator minimize/restore server dari HP | Tahap 3 |
| **V4** Resolusi, talkback, lifecycle | Kontrol resolusi, audio 2 arah, siklus hidup aplikasi | 4 preset resolusi; talkback server→HP; layar mati tetap jalan | Tahap 4 |
| **V5** Test & dokumentasi | Test unit baru, docs diperbarui, uji end-to-end | Remote 120 test, server 165 test hijau; analyze bersih di 3 paket | Tahap 5 |

### Perubahan perilaku penting di v2

- `autoApproveShowRequest` default `true` — semua HP bisa langsung mengoperasikan
  stage tanpa menunggu persetujuan operator. Toggle di UI Pengaturan dihapus.
- Resolusi `auto` mengikuti jumlah PC tujuan, bukan jumlah stream di server.
- Peer session — satu HP boleh menyambung ke banyak PC; daftar PC tersimpan
  dipindah dari SharedPreferences ke SQLite.

## Roadmap v3 — Skala 100 PC (2026-11)

v2 menyelesaikan "1 HP → banyak PC" dengan mesh: HP membuat satu
`RTCPeerConnection` **per PC**, jadi N encoder di HP. Untuk 100 PC itu mustahil
(encoder HP + ~150–350 Mbps uplink). v3 menyisipkan **hub/relay**: HP encode
**1×** ke hub, hub decode 1× dan fan-out ke subtree.

Desain lengkap: [`13-scale-100-design.md`](13-scale-100-design.md).
Rencana eksekusi: `.claude/plans/scale-100-pc.md` (branch `feat/scale-100-pc`).

| Tahap | Tujuan | Definition of Done | Risiko |
|---|---|---|---|
| **V3.0** | Dokumen desain | `docs/13` ada: perbandingan opsi, topologi, estimasi CPU/bandwidth/latensi, daftar yang di-supersede | Angka masih estimasi |
| **V3.1** | Protokol v2 | `protocolVersion = 2`; `RelayRole{none,hub,subRelay,leaf}`; `topology_update`, `relay_offer/answer/ice`, `hub_failover`, `hub_elect`, `hub_heartbeat`; error `HUB_UNREACHABLE`, `TOPOLOGY_CONFLICT` | Bump versi memutus APK/server lama — ship bersamaan |
| **V3.2** | Hub tunggal, 1 HP → 8 PC | `RelayManager` di server, `hub_selector` di remote; HP buka 1 `PeerSession`; config `maxRelayLeaves` (default 8); toggle "Jadikan Hub" di UI Jaringan | `addTrack` per child mungkin tetap 1 encoder/child → fan-out diturunkan |
| **V3.3** | Tree 1 → 100 | `topology_builder` (pure logic, deterministik) + unit test 1/8/20/21/50/100 PC; fan-out ≤ 25; kedalaman ≤ 3 lapis node; penugasan beralamat `topology_update` lewat HP | CPU sub-relay saat fan-out 20 |
| **V3.4** | Failover hub < 3 s | `hub_heartbeat` 500 ms; 2–3 heartbeat hilang → pilih backup; `hub_failover` + re-parent | Election dinamis ditunda (backup di-pin manual) |
| **V3.5** | Upload berantai | Upload HP 1× ke hub; SHA-256 streaming; node pull dari parent; resume `Range:`; verifikasi checksum | Total trafik LAN tetap ±200 GB, tapi tersebar & paralel |
| **V3.6** | UI 100 PC + observability | `ListView.builder` + search + multi-select "Hubungkan semua"; rate limit broadcast 50/s; panel topologi (bitrate/loss per edge) | mDNS Android 100 server belum terbukti |
| **V3.7** | Load & chaos test | `docs/14`: N = 20/50/100; latensi p95; CPU HP & hub; failover; chaos (kill hub / putus Wi-Fi 10 s / kill 10 node) | Angka gagal ditulis apa adanya, target tidak diturunkan diam-diam |

Status per 2026-11-11: **V3.0, V3.1, V3.2, V3.3, V3.4, V3.5** sudah
diimplementasikan di branch `feat/scale-100-pc`. V3.3 lolos uji unit (bentuk
tree, fan-out, kedalaman, reflow), tetapi tree fisik 100 PC dan p95 latensi
**belum dijalankan** — lihat `docs/13` §12. Fan-out default naik 8 → **20** di
V3.3. V3.4 juga baru lolos uji unit: failover fisik (kill hub saat streaming
dan ukur wall-clock < 3 s) **belum dijalankan** — lihat `docs/13` §13. V3.5
lolos uji otomatis (checksum, `Range`, resume, pull token, rantai hub asli),
tetapi target fisiknya (500 MB → 100 PC, resume saat kabel/Wi-Fi putus,
wall-clock) **TIDAK TERUJI** — lihat `docs/13` §14.

### Target v3 (angka, wajib dilaporkan apa adanya)

100 PC tampil < 10 s · p95 latensi < 500 ms · CPU HP < 60 % · failover < 3 s ·
CPU hub = laporkan angka nyata (unknown terbesar).

### Catatan penting

Hub **tetap re-encode**. `flutter_webrtc` tidak menyediakan forwarding RTP
(tanpa Insertable Streams / `RTCRtpScriptTransform` / akses `RtpSender`
level paket), jadi `addTrack(remoteTrack)` ke PC kedua selalu lewat encoder
lagi. Opsi SFU native (LiveKit/mediasoup/ion-sfu) **ditunda**, bukan
ditolak — secara struktur itu "ganti mesin forwarding" di stage lanjutan.

## Urutan Kritis

M0 → M1 → M2 → M3 → M5 → M6 → M8 → M9. M4 dan M7 dapat disisipkan paralel setelah M3.

## Checkpoint Go/No-Go

- Setelah **M2**: latensi 1 HP < 300 ms di LAN. Jika tidak → tinjau codec/profil sebelum lanjut multi-HP.
- Setelah **M3**: 4 HP di PC uji CPU < 50 %. Jika tidak → turunkan profil default ke `low` untuk slot kecil atau batasi maxStreams.
- Setelah **M5**: Take fade tanpa kedip pada stream yang sama di Preview & Program. Jika kedip → perbaiki RendererPool sebelum M6.

## Di Luar v1 (backlog)

Rekam Program, RTMP out, audio sistem Android, klien iOS/web, multi-server, akun pengguna.
