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

## Urutan Kritis

M0 → M1 → M2 → M3 → M5 → M6 → M8 → M9. M4 dan M7 dapat disisipkan paralel setelah M3.

## Checkpoint Go/No-Go

- Setelah **M2**: latensi 1 HP < 300 ms di LAN. Jika tidak → tinjau codec/profil sebelum lanjut multi-HP.
- Setelah **M3**: 4 HP di PC uji CPU < 50 %. Jika tidak → turunkan profil default ke `low` untuk slot kecil atau batasi maxStreams.
- Setelah **M5**: Take fade tanpa kedip pada stream yang sama di Preview & Program. Jika kedip → perbaiki RendererPool sebelum M6.

## Di Luar v1 (backlog)

Rekam Program, RTMP out, audio sistem Android, klien iOS/web, multi-server, akun pengguna.
