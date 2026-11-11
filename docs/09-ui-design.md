# 09 — Desain UI Dashboard (Dark, gaya Windows 10)

## Tema

| Token | Nilai |
|---|---|
| `bg` | `#202020` |
| `card` | `#2B2B2B` |
| `cardHover` | `#323232` |
| `border` | `#3A3A3A` |
| `text` | `#FFFFFF` |
| `textSecondary` | `#A0A0A0` |
| `accent` | `#0078D4` (dapat diganti, disimpan di config) |
| `onAir` | `#D13438` |
| `preview` | `#F7630C` |
| `standby` | `#6E6E6E` |
| `ok` | `#107C10` · `warn` `#FCE100` · `err` `#D13438` |

`FluentThemeData.dark()` dengan `accentColor: AccentColor.swatch`, `scaffoldBackgroundColor: bg`, `cardColor: card`, `micaBackgroundColor: bg`, `navigationPaneTheme.backgroundColor: transparent` (agar acrylic terlihat).

Tipografi: `Segoe UI Variable` (Windows) → fallback `Segoe UI` → `SF Pro` (macOS) → `Roboto`. Ukuran: title 20, subtitle 16, body 14, caption 12.

Spacing: 4 / 8 / 12 / 16 / 24. Radius kartu 8, chip 4. Border 1 px `border`.

Animasi: hover 100 ms, page `EntrancePageTransition` 200 ms, Take fade 300 ms, badge ON AIR pulse 1.2 s (opacity .7→1).

## Shell

```text
┌──────────────────────────────────────────────────────────── ─ □ ✕ ┐  ← custom title bar (drag), WindowCaption
│ ▌◉ NSVC Server      ● online                                      │
│ ├─ ⌂ Beranda        ┌───────────────────────────────────────────┐ │
│ ├─ ▭ Perangkat      │                                           │ │
│ ├─ ▦ Konten         │             halaman aktif                 │ │
│ ├─ ▶ Stage          │                                           │ │
│ ├─ ⇄ Jaringan       │                                           │ │
│ ├─ ≡ Log            │                                           │ │
│ │                   │                                           │ │
│ ├─────────────      │                                           │ │
│ │ PIN 4821          │                                           │ │
│ │ 192.168.1.10:45678 │                                           │ │
│ └─ ⚙ Pengaturan     └───────────────────────────────────────────┘ │
└───────────────────────────────────────────────────────────────────┘
```
`NavigationView(pane: NavigationPane(displayMode: PaneDisplayMode.auto, header: …, footerItems: [PinCard, Pengaturan]))`. Lebar minimum jendela 1100×680. Acrylic: `Window.setEffect(effect: acrylic|mica|solid, color: bg.withOpacity(.6))`.

## Beranda

```text
┌ HP online ┐┌ Stream aktif ┐┌ Rata² ping ┐┌ Transport ┐┌ ON AIR ┐
│    4      ││      5       ││   23 ms    ││   UDP     ││  2 HP  │
└───────────┘└──────────────┘└────────────┘└───────────┘└────────┘
┌ Sambungkan HP ────────┐┌ HP Terhubung (4) ───┐┌ Program sekarang ───────┐
│ ┌───────────────────┐ ││ ▣ Tablet Budi  23 ms ││ [ mini StageCanvas 16:9 ]│
│ │                   │ ││   Layar · ON AIR      ││ grid2x2 · 3 sumber       │
│ │    QR pairing     │ ││ ▣ HP Sari      — ms   ││ [Buka Stage][Fullscreen] │
│ │    300 × 300 px   │ ││   Kamera · 1450k      ││                          │
│ │                   │ ││ ▣ HP Andi      — ms   ││                          │
│ └───────────────────┘ ││   Idle                ││                          │
│ 192.168.1.10:45678     ││ ▣ HP Rina      — ms   ││                          │
│ PIN  4 8 2 1   [↻]    ││   Layar · PREVIEW     ││                          │
│ HTTP/WS ●  mDNS ●     │└────────────────────────┘└──────────────────────────┘
└────────────────────────┘
┌ Aktivitas terbaru ─────────────────────────────────────────────┐
│ 10:21 Tablet Budi mulai share layar                             │
│ 10:20 Take → grid2x2                                            │
└─────────────────────────────────────────────────────────────────┘
```

Kolom kiri (lebar 360 px) berisi QR pairing ≥ 300 × 300 px, teks `IP:port`
di bawahnya, lalu PIN besar (48 px) dengan tombol regenerate. QR **wajib**
memakai port yang benar-benar dipakai server, bukan `cfg.port`.
Tiga kolom: pairing (360 px) · daftar HP (flex) · program (flex).

## Perangkat

```text
┌ Perangkat (4) ──────────────────────────────────┐┌ Detail ──────────────┐
│ ▣ Tablet Budi  192.168.1.21  10:02  ●23ms  25ms │ │ Tablet Budi          │
│   SM-T510      0.3%  1450k  29fps  UDP  ON AIR  │ │ ▁▂▃▂▁▂▃▅▃▂ ping 60s  │
│ ▣ HP Sari      …                        PREVIEW │ │ Stream: layar 720p30 │
│ ▣ HP Andi      …                        STANDBY │ │ [Tampilkan di Program]│
│                                                 │ │ [Kirim ke Preview]   │
│                                                 │ │ Putus · Blokir       │
│                                                 │ │ Ganti nama · Operator│
└─────────────────────────────────────────────────┘└──────────────────────┘
```
Tabel: `ListView` baris kustom (bukan `DataTable`) untuk update 1 s tanpa rebuild total — tiap sel `Consumer` pada `select`. Panel detail 320 px.

## Konten

```text
[Semua] [Live] [File] [YouTube] [▾ HP]                     ⌕ cari
┌────────────┐┌────────────┐┌────────────┐┌────────────┐
│ ▶ live     ││ ▶ live     ││ 🖼          ││ ▶ YT       │
│ ● LIVE     ││ ● LIVE     ││ poster.png ││ dQw4w9…    │
│ Tablet Budi││ HP Sari    ││ 1.2 MB     ││            │
│ layar 720p ││ kamera     ││            ││            │
│ ON AIR     ││ PREVIEW    ││            ││            │
└────────────┘└────────────┘└────────────┘└────────────┘
hover → [Program] [Preview] [Slot…] [Besar] [Stop]
```
Grid `SliverGridDelegateWithMaxCrossAxisExtent(260)`, rasio 16:11. Maks 6 preview live aktif (sisanya poster "Live, klik untuk preview").

## Stage / Studio

```text
┌ Sumber ────┐┌ PREVIEW ─────────────┐        ┌ PROGRAM ━━━ ON AIR ━┐
│ ▣ Budi scr ││ ┌───────┬───────┐    │  Cut   │ ┌───────┬───────┐   │
│ ▣ Sari cam ││ │  Budi │  Sari │    │  Fade  │ │  Budi │ Andi  │   │
│ ▣ Andi scr ││ ├───────┼───────┤    │ ┏━━━━┓ │ ├───────┼───────┤   │
│ ▤ video.mp4││ │   +   │ Andi  │    │ ┃TAKE┃ │ │ video │   +   │   │
│ ▶ YouTube  ││ └───────┴───────┘    │ ┗━━━━┛ │ └───────┴───────┘   │
│            ││ grid2x2              │        │ grid2x2 · fade      │
└────────────┘└──────────────────────┘        └─────────────────────┘
┌ Layout ▢ ▯▯ ▦ ▦▦ ◱ ◳ ▭▁ ┐┌ Scene [1 Pembukaan][2 Diskusi][+] ┐
└──────────────────────────┘└───────────────────────────────────┘
┌ Mixer ─ Budi ▮▮▮▯ 80% 🔇 │ Sari ▮▮▯▯ 60% │ video ▮▮▮▮ 100% │ Master ▮▮▮▯ ┐
└──────────────────────────────────────────────────────────────────────────┘
```
- Panel kiri 220 px (dapat dilipat). Preview/Program masing-masing `Expanded` dengan rasio 16:9; tombol TAKE 96×48, aksen merah saat hover.
- Klik kanan slot → `FlyoutMenu`: Kosongkan, Tukar dengan…, Contain/Cover, Mute, Label.
- Klik dua kali sumber → `showSingleNow`.
- Shortcut (`CallbackShortcuts` di halaman): `Space` Take · `F11` fullscreen output · `1–9` scene→Preview · `Shift+1–9` scene→Program · `Esc` keluar fullscreen · `Ctrl+S` simpan scene dari Preview.
- Overlay statistik (toggle `I`): fps/bitrate/transport tiap slot.

## Jaringan

`ScaffoldPage.scrollable` berisi `Expander` : "Transport" (ComboBox mode, port, rentang UDP), "ICE Server" (daftar + tambah/hapus + Tes), "Kualitas" (profil default, budget bitrate slider 5–100 Mbps, maks stream 1–16). Bar bawah: [Simpan] [Terapkan ke perangkat aktif]. `InfoBar` warning bila `tcp_only`/`relay_only` tanpa TURN.

## Pengaturan

Nama server, aksen warna (`ColorPicker` sederhana 8 swatch), auto-approve show_request, autoFill, lostGraceSec, label di output, folder media, bahasa.

## Log

Monospace (`Cascadia Mono` → `Consolas` → `Menlo`), baris berwarna per level, filter level/sumber/HP (`ComboBox` × 3), `TextBox` cari, toggle auto-scroll, tombol Ekspor `.txt`.

## Remote (Android)

Material 3 dark. **Since v2** remote punya dua layar utama: `DiscoveryScreen`
sebelum tersambung, lalu `DashboardScreen` setelahnya.

### Discovery (layar 1)

```text
┌──────────────────────────────────────────┐
│  NSVC Remote                       ⚙     │
│                                          │
│ PC TERSIMPAN                             │
│ ┌──────────────────────────────────────┐ │
│ │ 📡 Studio PC   192.168.1.10:45678  ›│ │  ← swipe untuk hapus
│ │ 📡 Home PC     192.168.1.20:45678  ›│ │
│ └──────────────────────────────────────┘ │
│                                          │
│ SERVER DI JARINGAN                       │
│ ┌──────────────────────────────────────┐ │
│ │ 📡 Laptop Budi  192.168.1.15:45678 ›│ │
│ └──────────────────────────────────────┘ │
│                                          │
│      [ Alamat manual ]  [ Pindai QR ]    │
└──────────────────────────────────────────┘
```

### MainNav (layar 2)

```text
┌──────────────────────────────────────────┐
│ ● Studio PC — Terhubung    28 ms   OPERATOR│  ← ConnectionBar global
│                                          │
│              (isi tab aktif)             │
│                                          │
├──────────────────────────────────────────┤
│ Daftar PC  Bagikan  Studio  Media  ⚙     │  ← NavigationBar (5 tab)
└──────────────────────────────────────────┘
```

Setelah tersambung, aplikasi memakai satu kerangka dengan **lima tab**:

| Tab | Isi |
|---|---|
| **Daftar PC** | Semua PC tersambung: status per PC, transport aktif, role, tombol putus, tombol Tambah (→ Discovery). Isi daftar = widget [ConnectedServersList] yang sama dipakai ServerListSheet, jadi keduanya tidak bisa beda tingkah laku |
| **Bagikan** | Share layar/kamera, pilihan resolusi & skala, banner stage, status permintaan tampil, tombol Stop |
| **Kontrol Studio** | Operator stage: layout, TAKE, sumber, scene |
| **Media** | Sub-tab **File** (upload) dan **YouTube & Web** (kirim link). Daftar berkas **dikelompokkan** per berkas fisik (satu berkas di N PC = satu tile "N PC") dan punya kontrol playback sinkron: **Putar serempak** (`playAt`), Jeda, Ulang — dikirim ke semua PC dengan `fileId` masing-masing |
| **Pengaturan** | Resolusi/skala default, mikrofon saat berbagi, putuskan semua PC, info versi. **Pilihan tersimpan** (shared_preferences) dan otomatis diterapkan ke share berikutnya; preset resolusi juga mengirim `resolution_request` ke server |

Tab awal adalah **Bagikan** supaya aksi share langsung terlihat. Bottom
navigation **tetap tampil saat sedang berbagi** agar operator bisa pindah ke
Kontrol Studio atau Media tanpa menghentikan siaran; tombol **Stop** ada di
tab Bagikan. Tombol back di tab lain kembali ke tab Bagikan; selama masih
berbagi, back memunculkan snackbar "Tekan Stop di tab Bagikan sebelum keluar".

Saat sedang share, tab Bagikan berubah ke mode **sharing**: preview lokal
memenuhi area, info transport (`UDP host · 2 PC`), tombol Ganti Kamera
(bila kamera), dan tombol Stop.

`ServerListSheet` (bottom sheet) masih tersedia dari kartu jumlah PC di tab
Bagikan: status per PC, transport aktif, tombol **minimize/restore** (khusus
operator), dan tombol putus. Ada juga tombol "Tambah PC" yang kembali ke
Discovery.

Berbagi **mikrofon sebagai sumber terpisah sudah dihapus** (tidak ada tombol
mic): audio mikrofon hanya ikut sebagai track pada share layar/kamera, diatur
lewat Pengaturan → "Mikrofon saat berbagi".

Talkback: indikator "Talkback aktif dari server" muncul di mode sharing
saat server mengirim audio balik.

## Layout responsif & ikon (v3)

Tujuan: satu build UI yang rapi dari **800×600** sampai **4K**, dan dari HP
(360 px) sampai tablet/monitor — tanpa scroll horizontal dan tanpa overflow.

### Ikon

Semua ikon memakai paket **`lucide_icons_flutter: ^4.0.3`** (outline, gaya
Lucide) — menggantikan `FluentIcons.*` (server) dan `Icons.*` (Material,
remote). API: `LucideIcons.<camelCase>`. alasan dependensi baru: ikon
outline modern dan ringan, konsisten di kedua aplikasi; ikon Fluent/Material
terlihat lebih berat. Modul yang diimpor langsung:
`package:lucide_icons_flutter/lucide_icons.dart`.

### Breakpoint server (`lib/ui/theme/responsive.dart`)

Dua set titik potong dipakai server:

| Set | Nilai | Pemakai |
|---|---|---|
| Sidebar (`PaneDisplayMode.auto`, bawaan Fluent) | ≤ 640 minimal · 641–1007 compact · ≥ 1008 expanded | `NavigationView` |
| Konten (`Responsive.ofWidth`) | < 760 compact · 760–1199 medium · ≥ 1200 expanded | halaman & grid |

Semua angka responsif memakai **lebar area konten** (bukan lebar jendela),
karena sidebar memakan 48–240 px.

- Grid statistik Beranda: 1–5 kolom (`Responsive.statColumns`; batas
  480 / 820 / 1180 / 1500).
- Area konten Beranda: 1–3 kolom (`Responsive.contentColumns`; batas 820 / 1320).
- Tabel Perangkat memakai **dua set kolom**: penuh (11 kolom) di ≥ 1180 px
  (`Responsive.tableCompactMax`), ringkas (6 kolom) di bawahnya. Di bawah
  1320 px (`Responsive.detailPanelMax`) panel detail **menggantikan** tabel
  dan bisa ditutup.
- Halaman Stage disusun **vertikal** di bawah 1100 px
  (`Responsive.stageStackMax`); kolom TAKE dibungkus `SingleChildScrollView`
  agar tidak overflow saat tinggi bus panel terjepit.
- Title bar punya tombol ☰ yang memanggil `NavigationViewState.togglePane()`.

### Breakpoint remote (`lib/ui/theme/responsive.dart`)

| Lebar jendela | Mode | Perilaku |
|---|---|---|
| < 760 | `compact` | 1 kolom aksi, padding 12 |
| 760–1199 | `medium` | 2–3 kolom aksi, padding 16 |
| ≥ 1200 | `expanded` | 4 kolom aksi, padding 24, **NavigationRail** di kiri |

`MainNavScreen` memakai `NavigationRail` di layar ≥ 1200 px dan
`NavigationBar` (bottom) di bawahnya. Konten halaman dibatasi
`Responsive.constrain(maxWidth: 720)` / `ResponsiveBody` agar tidak
meregang di monitor.

### Pengujian

`media_server/test/responsive_layout_test.dart` dan
`media_remote/test/responsive_layout_test.dart` merender Beranda/Perangkat/
Stage (server) dan seluruh tab remote pada 800×600, 1920×1080, 360×640,
800×600, dan 1280×800, lalu memastikan **tidak ada overflow** (exception
`RenderFlex` = gagal).

## Tema (token bersama)

| Token | Server (`app_theme.dart`) | Remote (`app_theme.dart`) |
|---|---|---|
| latar | `bg #202020` | `background #202020` |
| kartu | `card #2B2B2B` | `surface #2B2B2B` |
| garis | `border #3A3A3A` | `border #3A3A3A`, `borderStrong #4A4A4A` |
| teks | `text #FFFFFF` / `textSecondary #A0A0A0` | `text #FFFFFF` / `textSecondary #BFBFBF` |
| radius | `chip 4` · `control 6` · `card 8` · `panel 12` | `chip 6` · `control 8` · `card 12` |

