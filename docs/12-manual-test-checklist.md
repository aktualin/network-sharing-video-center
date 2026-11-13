# 12 — Checklist Uji Manual & Performa (B11.3)

Lembar kerja untuk uji di perangkat asli. Rencana dan alasan tiap skenario ada di
[`10-testing.md`](10-testing.md); file ini adalah langkah yang dijalankan dan
tempat mengisi hasil. Salin tabel hasil ke `TODO.md` setelah selesai.

Isi kolom **Hasil** dengan ✅ / ❌ / ⚠️ dan catatan singkat. Simpan log server
(halaman **Log → Ekspor .txt**) untuk setiap ❌.

## 0. Persiapan

- [ ] Server: build terbaru (`flutter run -d macos` atau zip Windows dari CI).
- [ ] HP: APK terbaru (`flutter build apk --release`), data seluler **mati**.
- [ ] Router: catat merek/model, Wi-Fi 2.4/5 GHz, AP isolation aktif/tidak.
- [ ] Catat IP server, port 45678, PIN dari sidebar.
- [ ] Performa: jalankan pencatat sebelum tiap konfigurasi:
  - Windows: `powershell -ExecutionPolicy Bypass -File tools\perf_snapshot.ps1 -Label I3 -Seconds 120`
  - macOS: `PID=<pid media_server> tools/perf_snapshot.sh I1 120`

## 1. Integrasi (I1–I4)

### I1 — Emulator + server macOS

1. Emulator Android API 34, buka remote → **Masukkan alamat manual** `10.0.2.2:45678`, PIN.
2. Kamera → tampil di halaman Konten & Perangkat (kolom Transport terisi, mis. `UDP host`).
3. Mikrofon → VU meter bergerak.
4. Stage: seret sumber ke Preview → **TAKE** (dan tombol Spasi) → Program.
5. Banner HP berubah STANDBY → PREVIEW → ON AIR.

| Langkah | Hasil | Catatan |
|---|---|---|
| Pairing PIN | | |
| Kamera tampil + Transport terisi | | |
| Mic + VU meter | | |
| TAKE (tombol & Spasi) | | |
| Banner HP 3 status | | |

### I2 — 1 HP/tablet fisik + server macOS

1. Remote menemukan server lewat mDNS (tanpa ketik IP).
2. **Share Screen** → notifikasi foreground service muncul (Android 14+), layar tampil di server.
3. Taruh di slot kecil (PiP) → log server `quality_request … low`; HP log `kualitas low`.
4. Pindah ke slot utama → `high` (paling cepat 5 s setelah turun — hysteresis).
5. **Minta Tampil** dari Home → antrean di Stage → Setujui → masuk Preview.
6. **Kirim File**: video dari galeri (progress bar), lalu **Minta tampil** pada file → setujui → video diputar di slot.
7. File mp3 → slot menampilkan ikon musik, audio terdengar.

| Langkah | Hasil | Catatan |
|---|---|---|
| mDNS | | |
| Share screen + foreground service | | |
| quality_request turun/naik | | |
| Minta Tampil (live) | | |
| Upload galeri + Minta tampil (file) | | |
| mp3 di slot | | |

### I3 — 4 HP + server Windows

1. Layout grid2x2 di Program, 4 HP live.
2. Simpan scene 1–3 dengan hotkey; tekan 1/2/3 di Stage.
3. Mixer: master & per sumber, mute.
4. YouTube dari HP (butuh internet di PC) → **Minta tampil** → Setujui → video main (mute di awal).
5. Wallpaper: HP operator mengirim `wallpaper_set` gambar upload → wallpaper Windows berganti.
6. Output fullscreen ke monitor 2, Esc untuk keluar.

| Langkah | Hasil | Catatan |
|---|---|---|
| grid2x2 4 HP | | |
| Scene + hotkey | | |
| Mixer | | |
| YouTube embed | | |
| Wallpaper Windows | | |
| Output monitor 2 | | |

### I4 — 9 HP + server Windows (performa)

1. grid3x3, semua live. Jalankan `perf_snapshot.ps1 -Label I4-grid3x3 -Seconds 300`.
2. Halaman Jaringan: budget 25 Mbps → cek total bitrate masuk (Beranda) ≤ budget.
3. Pindah ke spotlight-filmstrip, lalu pip-3, ulangi pencatatan.
4. Halaman Konten: maks 6 preview live; jumlah renderer (status pool) tidak terus naik.

## 2. Skenario gagal (F1–F12)

| ID | Langkah singkat | Harapan | Hasil |
|---|---|---|---|
| F1 | Tutup app HP saat ON AIR | slot "Sinyal hilang" → kosong ±10 s | |
| F2 | Matikan Wi-Fi HP 8 s, nyalakan | WS reconnect ≤ 5 s, ICE restart / PC baru, slot tetap, ON AIR kembali | |
| F3 | Restart server | HP reconnect, PIN lama diterima, stream dikirim ulang, stage.json pulih | |
| F4 | Tolak izin kamera/mic/notif | pesan jelas, tidak crash, bisa dicoba lagi | |
| F5 | Ganti mode transport saat 4 stream | **Terapkan ke perangkat aktif** → Transport berubah ≤ 4 s | |
| F6 | Ganti scene 10× dalam 5 s | renderer kembali ke baseline, UI responsif | |
| F7 | 3 HP Minta Tampil bersamaan | antrean berurutan, semua dibalas | |
| F8 | PIN salah 5× | lockout 5 menit + `retryAfterSec` | |
| F9 | Upload 2.1 GB | 413, tidak ada file sisa di `uploads/` | |
| F10 | HP ke-10 saat maxStreams=9 | `LIMIT_REACHED` | |
| F11 | Relay only, TURN dimatikan | gagal dengan pesan jelas di HP & Log | |
| F12 | Cabut monitor 2 saat output | jendela kembali ke monitor utama | |

Tambahan dari implementasi:

| ID | Langkah | Harapan | Hasil |
|---|---|---|---|
| F13 | Upload di HP lalu **Minta tampil** untuk file yang sudah dihapus operator | `show_response` ditolak `not_found`, HP menampilkan "Ditolak" | |
| F14 | Halaman Log → cari "pin" / "token" setelah semua uji | tidak ada PIN/token terbaca (tersamar `***`) | |
| F15 | Tes ICE server (STUN coturn LAN) di halaman Jaringan | "STUN menjawab (x ms)" | |

## 2b. Checklist v2 — Windows, audio multi-PC, navigasi HP

Uji di PC Windows asli (bukan hanya CI) dan HP fisik.

### W — Server Windows

| # | Langkah | Harapan | Hasil |
|---|---|---|---|
| W1 | Jalankan `flutter build windows --release`, buka EXE di Windows 10 | Jendela tampil; acrylic aktif atau fallback solid; **tidak ada layar hitam** | |
| W2 | Buka EXE di Windows 11 (build ≥ 22000) | Efek mica aktif; bila DWM dimatikan (RDP), fallback acrylic/solid dan UI tetap tampil | |
| W3 | Jalankan installer Inno Setup | Firewall rule TCP 45678 + UDP 5353 ditambahkan; app bisa dibuka dari Start Menu | |
| W4 | Matikan efek transparan Windows (Settings → Personalization → Transparency off) | Jendela tetap terbaca (tidak transparan/hitam) | |
| W5 | Install `NSVC-Server-Setup.exe` di PC Windows "bersih" (tanpa VC++ Redistributable) | Instalasi selesai tanpa error `MSVCP140.dll was not found`; app terbuka normal | |

### A — Audio berkas di setiap PC

| # | Langkah | Harapan | Hasil |
|---|---|---|---|
| A1 | Hubungkan 2 PC. Dari HP kirim satu file audio (mp3) lewat tab Media → File | Kedua PC menyimpan salinannya dan **keduanya berbunyi** | |
| A2 | Kirim video mp4 ke 2 PC | Kedua PC memutar video; suara keluar di kedua PC | |
| A3 | Tab Bagikan di HP selama file diputar | Tidak ada perubahan tak terduga; Stop share tidak menghentikan file | |
| A4 | Server 1: buka mixer audio → bisukan sumber file | Hanya PC itu yang bisu; PC lain tetap bersuara | |
| A5 | Hapus file dari PC 1 lalu "Minta tampil" dari HP | Slot PC 1 kosong; PC 2 tetap bisa menampilkan salinannya | |
| A6 | Kirim file yang sama ke 2 PC lalu lihat tab Media → File | **Satu tile** dengan penanda "2 PC", bukan dua tile duplikat | |
| A7 | Tekan "Putar serempak" di tile | Kedua PC mulai pada bingkai yang sama (selisih jam PC < ~1 s); pesan "Putar serempak di 2 PC" | |
| A8 | Tekan Jeda lalu Ulang di tile | Jeda di kedua PC; ulang kembali ke posisi 0 di kedua PC | |
| A9 | Operator sedang live (kamera HP di Program), lalu kirim file | Program berubah jadi 2 sumber (file + kamera, layout side_by_side); **kamera tidak ditendang** | |

### S — Black screen (server)

| # | Langkah | Harapan | Hasil |
|---|---|---|---|
| S1 | Server dengan **1 monitor**, HP mulai share layar | Dashboard tetap tampil (tidak auto-fullscreen), Program terlihat di panel | |
| S2 | Server dengan **2 monitor**, HP mulai share | Output fullscreen di monitor kedua; dashboard tetap di monitor utama | |
| S3 | Tekan Esc saat fullscreen | Kembali ke dashboard tanpa layar hitam | |
| S4 | Dari HP: minimize lalu restore | Restore keluar dari mode output dan menampilkan dashboard | |
| S5 | Program kosong, tekan toggle output | Output tidak dibuka (log: "Program masih kosong") | |
| S6 | Buka app saat tidak ada sumber | Dashboard tampil; placeholder "Program kosong" bila output dibuka manual | |

### N — Navigasi HP

| # | Langkah | Harapan | Hasil |
|---|---|---|---|
| N1 | Buka app setelah tersambung | Bottom nav 5 tab: Daftar PC, Bagikan, Kontrol Studio, Media, Pengaturan; tab awal Bagikan | |
| N2 | Mulai share, lalu pindah tab | Bottom nav tetap tampil; share tidak berhenti; OS notifikasi foreground tetap ada | |
| N3 | Tekan back saat berbagi | Snackbar "Tekan Stop di tab Bagikan sebelum keluar"; app tidak keluar | |
| N4 | Tekan back di tab lain saat tidak berbagi | Kembali ke tab Bagikan | |
| N5 | Tab Media → sub-tab File / YouTube & Web | Kedua sub-tab berfungsi (upload & kirim link) | |
| N6 | Cari tombol Mikrofon | Tidak ada; mikrofon hanya lewat Pengaturan → "Mikrofon saat berbagi" (ikut share layar/kamera) | |
| N7 | Pilih preset 720p / skala 50% / mikrofon off di Pengaturan, tutup app, buka lagi | Pilihan **tetap tersimpan**; chip terpilih sesuai saat dibuka ulang | |
| N8 | Matikan mikrofon di Pengaturan, lalu mulai share layar | Share **tanpa** audio mikrofon; nyalakan lagi lalu share → audio ikut | |
| N9 | Bandingkan isi tab Daftar PC dengan ServerListSheet dari kartu "N PC" | Isi daftar identik (sumber widget sama): status, transport, minimize/restore, putus | |

### R — Tree relay v3 (Stage 3–4, dijalankan di Stage 7)

Semua baris di bawah **belum dijalankan**; isi kolom Hasil apa adanya.

| # | Langkah | Harapan | Hasil |
|---|---|---|---|
| R1 | Satu hub + 2 sub-relay + 2 leaf (5 PC/VM), satu HP | `topology_update` beralamat diterima tiap node; hub menampilkan `PC / kedalaman / link` | |
| R2 | Cek log tiap node | Sub-relay mencatat induk + anak; leaf mencatat induk; tidak ada `from` ≠ `parentId` yang diterima | |
| R3 | Mainkan video di leaf terdalam | Video tampil; `addTrack` hasil `onTrack` diterima (risiko utama) | |
| R4 | 100 `headless_server` (skrip Stage 7) | Tree terbentuk; fan-out tiap node ≤ 25; kedalaman ≤ 3 | |
| R5 | Ukur latensi HP → leaf terdalam | Catat p95 angka nyata (target < 500 ms) | |
| R6 | Kill 1 sub-relay | Hanya subtree-nya hilang; hub reflow; sisa tree tetap tampil | |
| R7 | `perf_snapshot` di hub + 1 sub-relay selama 5 menit | Catat CPU/RAM/bitrate nyata (bukan estimasi) | |
| R8 | Nyalakan toggle hub di PC kedua saat hub aktif | `TOPOLOGY_CONFLICT` terdeteksi; tidak ada dua hub melayani tree (Stage 4) | |
| R9 | Kill proses hub saat streaming (Stage 4) | Ukur wall-clock sampai leaf tampil lagi; target < 3 s | |
| R10 | Isi "Backup hub" di PC B, kill hub A saat streaming | HP mengirim `hub_failover`; B menjadi hub (log `dipromosikan`), leaf re-parent, video tampil lagi; catat wall-clock | |
| R11 | Hub A menyala lagi setelah failover (id A < id B) | HP kembali ke A dan B `standDown`; tidak ada dua hub heartbeat bersamaan | |
| R12 | Backup dikosongkan, kill hub | HP kembali ke mesh; stream sampai ke semua PC yang terhubung | |
| R13 | Hub versi lama (tanpa heartbeat) + HP versi baru | HP tidak mem-failover hanya karena diam; perilaku = Stage 3 | |

### U — Upload berantai v3.5 (Stage 5, dijalankan di Stage 7)

Semua baris di bawah **belum dijalankan**; isi kolom Hasil apa adanya.

| # | Langkah | Harapan | Hasil |
|---|---|---|---|
| U1 | Hub + 2 leaf, upload 500 MB dari HP dengan rantai aktif | HP hanya mengirim **1** request (log `(rantai)`); hub menerima lalu tiap leaf menarik sendiri; ketiga PC punya berkas dengan checksum sama | |
| U2 | Sama seperti U1, putus jaringan satu leaf saat menarik (10 s) lalu sambungkan | Leaf melanjutkan dari `.part` dengan `Range: bytes=<offset>-`; checksum akhir cocok; berkas terdaftar **sekali**; catat wall-clock | |
| U3 | Ubah 1 byte berkas di hub setelah upload, biarkan leaf menarik | Checksum tidak cocok → `.part` dihapus, berkas **tidak** terdaftar, log jelas | |
| U4 | Matikan hub sebelum HP meng-upload | HP jatuh ke mesh: semua PC lain menerima upload langsung; tidak ada PC yang kehilangan berkas | |
| U5 | Satu PC masih build Stage 4 (tanpa `chainUpload`) di daftar PC | HP memilih mesh (log `PC versi lama: …`); semua PC menerima berkas | |
| U6 | 500 MB ke 100 PC dengan rantai | Catat wall-clock sampai PC terakhir punya berkas + total trafik LAN. Target belum ditetapkan — **laporkan angka nyata** | |
| U7 | Hapus berkas di hub saat leaf masih menarik | Tarikan gagal 401/404; leaf tidak mendaftarkan berkas; tidak ada entri hantu di UI | |
| U8 | Tarik berantai selesai, lalu restart leaf | Berkas tetap terdaftar (fileId sama), tidak menarik ulang | |

## 3. Tabel performa

| Stream | Layout | Profil (main/kecil) | CPU % | GPU % | RAM MB | Bitrate total | fps Program | Latensi | Hasil |
|---|---|---|---|---|---|---|---|---|---|
| 1 | single | high | | | | | | | |
| 4 | grid2x2 | low ×4 | | | | | | | |
| 4 | pip3 | high + low ×3 | | | | | | | |
| 9 | grid3x3 | low ×9 | | | | | | | |
| 9 | spotlight | high + low ×8 | | | | | | | |

Latensi glass-to-glass: stopwatch di layar HP difoto bersamaan dengan TV/monitor
output; selisih angka = latensi.

**Batas keras jumlah stream** (CLAUDE.md) ditetapkan dari tabel ini: ambil
jumlah stream terbesar dengan CPU < 70 %, fps Program ≥ 25, dan latensi < 300 ms,
lalu isi `maxStreams` default dan tulis keputusan itu di `docs/06-streaming-quality.md`.
