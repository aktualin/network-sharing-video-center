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

### Dashboard (layar 2)

```text
┌──────────────────────────────────────────┐
│ ● 2 PC tersambung              [ PC ▾ ]   │  ← chip jumlah PC → ServerListSheet
│ ┏━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┓│
│ ┃  ● ON AIR — kamu sedang tampil di layar ┃│  ← merah / oranye PREVIEW / abu STANDBY
│ ┗━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┛│
│                                          │
│ Resolusi: [Auto] [480p] [720p] [1080p]   │
│                                          │
│ [ Share Layar ] [ Kamera ] [ Mic ]       │
│ [ Kirim File  ] [ YouTube ]              │
│ [ Minta Tampil ]  status: menunggu…      │
│ (operator) [ Kontrol Studio ]            │
└──────────────────────────────────────────┘
```

Saat sedang share, dashboard berubah ke mode **sharing**: preview lokal
memenuhi layar, info transport (`UDP host · 2 PC`), tombol Ganti Kamera
(bila kamera), dan tombol Stop. Tombol **back diblokir** selama share —
muncul snackbar "Tekan Stop dulu".

`ServerListSheet` (bottom sheet) menampilkan daftar PC tersambung: status
per PC, transport aktif, tombol **minimize/restore** (khusus operator) dan
tombol putus. Ada juga tombol "Tambah PC" yang kembali ke Discovery.

Talkback: indikator "Talkback aktif dari server" muncul di mode sharing
saat server mengirim audio balik.
