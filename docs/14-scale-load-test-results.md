# 14. Hasil uji beban & chaos (Stage 7)

Status: **syarat signalling & chaos dijalankan di satu mesin (macOS)**.
Syarat media nyata (100 PC fisik, glass-to-glass, Wi-Fi) **TIDAK TERUJI** —
lihat bagian "Yang TIDAK teruji" di akhir.

---

## 1. Mesin uji

| Item | Nilai |
|---|---|
| OS | macOS 26.5.1 (build 25F80) |
| CPU | 8 inti |
| RAM | 8 GB |
| Jaringan | loopback via IP LAN `192.168.2.1` (Wi-Fi & kabel **tidak** diuji) |
| Build | `flutter build macos --release -t tool/headless_server.dart` (release, bukan debug) |
| Server uji | proses `headless_server` sungguhan (signaling + HTTP + mDNS, tanpa UI) |
| Klien uji | proses Dart in-process (`dart:io` WebSocket), **bukan** HP Android |

Alasan memakai proses in-process untuk klien: 100 HP Android nyata butuh 100
perangkat; yang diuji di sini adalah jalur **server** (signaling, rate limit,
topologi, failover), bukan perilaku OS Android.

## 2. Perkakas

Semua dijalankan lewat **skrip** — tidak perlu menjalankan aplikasi desktop
atau HP:

```bash
# sekali jalan: analyze + test (3 paket) + uji beban & chaos
tools/verify.sh

# hanya uji beban & chaos
tools/load_test.sh                        # 100 klien, 8 node, semua fase
tools/load_test.sh --clients 50           # skala lain
tools/load_test.sh --phases signaling     # satu fase saja
tools/load_test.sh --skip-build           # pakai binary yang sudah ada
```

Isi perkakas:

| Berkas | Peran |
|---|---|
| `tools/verify.sh` | analyze + test di `shared`/`media_server`/`media_remote`, lalu memanggil `tools/load_test.sh` |
| `tools/load_test.sh` | build `headless_server` release, jalankan ketiga fase, salin artefak ke `docs/scale-load-test/`, cetak ringkasan |
| `tools/load_test_summary.py` | membaca artefak JSON terbaru per fase → tabel angka + status LULUS/GAGAL/TIDAK TERUJI |
| `media_server/tool/load_test_runner.dart` | runner Dart (fase `signaling` / `tree` / `failover`) |
| `media_server/tool/load_test_config.dart` | logika murni runner (parser opsi, rencana chaos, percentile) |

Opsi umum runner (dipakai lewat skrip):

```bash
cd media_server
flutter build macos --release -t tool/headless_server.dart
dart run tool/load_test_runner.dart --mode all \
    --clients 100 --nodes 4 --kill-nodes 2 --outage-s 10 \
    --measure-s 10 --out build/load_test
```

| Fase | Yang dilakukan |
|---|---|
| `signaling` | 1 hub headless + N klien WS in-process. Diukur: ramp koneksi, latensi signaling (server→klien, satu arah; jam server dan klien sama karena satu mesin), fan-out `file_uploaded` (lewat antrean ber-rate limit Stage 6), fan-out `stage_snapshot` (broadcast langsung), chaos Wi-Fi (10 %klien memutus socket 10 detik lalu reconnect), CPU/RSS hub. |
| `tree` | 1 hub + M proses headless node relay + "HP palsu" (satu deviceId untuk semua server, seperti remote Android). Diukur: waktu pembentukan tree, jumlah anak hub, penugasan yang diteruskan, chaos kill sebagian node → waktu tree diperbarui, CPU/RSS tiap proses. |
| `failover` | 2 server: hub utama (`relayHubEnabled`) + backup (`relayBackupHubId` ke backup). HP palsu memantau heartbeat 500 ms; setelah 1,5 s tanpa heartbeat mengirim `hub_failover` ke backup. Diukur: waktu permintaan failover dan waktu backup dipromosikan setelah hub utama dibunuh. |

Runner juga: preflight port (gagal cepat kalau port sudah dipakai — server
yang tertinggal akan binds ke port berikutnya dan membuat hasil menyesatkan)
dan pembersihan semua proses server saat keluar, apa pun hasil fase tersebut.

Logika murni runner dipisah ke `media_server/tool/load_test_config.dart`
(parser opsi, rencana chaos, percentile) agar bisa diuji tanpa menjalankan
server apa pun — 21 unit test di `media_server/test/load_test_config_test.dart`.

Artefak mentah tiap run ada di `docs/scale-load-test/` (JSON + CSV):

| Berkas | Fase | Klien / node |
|---|---|---|
| `run-signaling-20clients.json` / `.csv` | signaling | 20 klien, 1 hub |
| `run-signaling-50clients.json` / `.csv` | signaling | 50 klien, 1 hub |
| `run-signaling-100clients.json` / `.csv` | signaling | 100 klien, 1 hub |
| `run-tree-4nodes.json` / `.csv` | tree | 1 hub + 4 node, kill 2 |
| `run-tree-8nodes.json` / `.csv` | tree | 1 hub + 8 node, kill 3 |
| `run-failover.json` / `.csv` | failover | 2 hub |

## 3. Hasil — signaling (skala 20 / 50 / 100 klien)

| Klien | Run | Ramp koneksi (t0 → semua terautentikasi) | Latensi signaling p50 | p95 | p99 | maks | Sampel | CPU hub (puncak) | RSS hub (maks) |
|---|---|---|---|---|---|---|---|---|---|
| 20 | `run-signaling-20clients.json` | 84 ms | 1 ms | 3 ms | 4 ms | 5 ms | 195 | 8,1 % | 89,4 MB |
| 50 | `run-signaling-50clients.json` | 87 ms | 2 ms | 5 ms | 13 ms | 14 ms | 499 | 16,5 % | 90,0 MB |
| **100** | `run-signaling-100clients.json` | **124 ms** | **2 ms** | **7 ms** | **8 ms** | **8 ms** | 1 050 | **12,3 %** | **96,7 MB** |

Sampel latensi: ping server tiap 2 s per klien, dijawab `pong`.

**Interpretasi:** signalling 100 PC **tidak** jadi bottleneck — seluruh klien
terautentikasi dalam 124 ms dan p95 latensi 7 ms. Batas `maxStreams = 9`
tetap tidak relevan di jalur ini (itu jumlah *stream* per server, bukan jumlah
perangkat).

> Catatan: angka ini **varian antar run**. Run berulang pada mesin yang sama
> menghasilkan ramp 106–124 ms, p95 3–9 ms, CPU hub 8–16 % untuk 100 klien.
> Selisihnya berasal dari beban mesin (Flutter tooling, proses lain) dan
> urutan fase — bukan dari perubahan kode. Yang dipublikasikan di tabel atas
> adalah run yang artefaknya ter-commit di `docs/scale-load-test/`.

## 4. Hasil — rate limit broadcast (Stage 6, terverifikasi di beban nyata)

Satu `file_uploaded` (broadcast lewat `BroadcastDispatcher`, token bucket
50/detik, batch 25) disiarkan ke semua klien:

| Klien | Run | Fan-out total (upload → semua klien terima) | Selisih antar klien (spread) | Diterima |
|---|---|---|---|---|
| 20 | `run-signaling-20clients.json` | 34 ms | 3 ms | 20/20 |
| 50 | `run-signaling-50clients.json` | 546 ms | 502 ms | 50/50 |
| **100** | `run-signaling-100clients.json` | **1 523 ms** | **1 502 ms** | **100/100** |

Angka ini **memakai disengaja**: 50/detik × 100 target ≈ 2 s, dikurangi burst
awal 50. Tidak ada klien yang terlewat. Bandingkan `stage_snapshot` (broadcast
langsung ke operator): 0 ms untuk 100 klien — jalur kontrol operator sengaja
tidak diberi rate limit karena operator menunggu snapshot.

## 5. Hasil — tree relay & chaos

| Uji | Run | Hasil |
|---|---|---|
| Tree 1 hub + 4 node | `run-tree-4nodes.json` | terbentuk dalam **2 ms**; anak hub 4 sebelum chaos (2 setelah 2 node dibunuh); 6 penugasan diteruskan; 0 drop |
| Tree 1 hub + 8 node | `run-tree-8nodes.json` | terbentuk dalam **3 ms**; anak hub 8 sebelum chaos (5 setelah 3 node dibunuh); 13 penugasan diteruskan; 0 drop |
| Kill 2 dari 4 node | `run-tree-4nodes.json` | tree diperbarui dalam **321 ms** |
| Kill 3 dari 8 node | `run-tree-8nodes.json` | tree diperbarui dalam **322 ms** |
| RSS per proses | `run-tree-8nodes.json` | hub 75 MB, node 76–86 MB |
| CPU per proses | `run-tree-8nodes.json` | ≈ 0,0 % (hanya signalling, tanpa media) |

Mekanisme pemulihan: node mati → soket HP putus → HP melaporkan ulang kandidat
PC → hub menghitung ulang tree dan menyiarkan perannya lagi.

## 6. Hasil — chaos

| Chaos | Run | Hasil | Catatan |
|---|---|---|---|
| Kill hub utama (proses `SIGTERM`) | `run-failover.json` | permintaan failover **1 600 ms** setelah kill; backup dipromosikan **1 604 ms** setelah kill | 1,6 s ≈ heartbeat timeout 1,5 s + respons backup 4 ms |
| Wi-Fi putus 10 detik pada 10 %klien (100 klien → 10 klien) | `run-signaling-100clients.json` | reconnect **40 ms** (100 klien) / 14 ms (50 klien) / 6 ms (20 klien) | simulasi: soket WS ditutup, lalu dibuka lagi; **bukan** Wi-Fi nyata |

## 7. Penilaian terhadap kriteria lulus (`docs/13-scale-100-design.md` §8)

| Metrik | Target | Angka diuji | Status |
|---|---|---|---|
| 100 PC semua tampil | < 10 s | ramp 100 klien **124 ms** (signaling saja, tanpa media) | **TERUJI sebagian** — jalur signaling; "tampil" (media + stage) tidak diukur |
| p95 latensi glass-to-glass | < 500 ms | p95 signaling **7 ms** | **TIDAK TERUJI / tidak comparable** — latensi media tidak diukur sama sekali (tidak ada encoder/decoder nyata) |
| CPU HP sustained | < 60 % | — | **TIDAK TERUJI** — tidak ada HP Android di run ini |
| CPU hub | laporkan angka nyata | **12,3 %** puncak saat 100 klien + fan-out 1 523 pesan (rentang antar run 8–16 %) | **TERUJI (signaling saja)** — beban media/encode tidak diukur |
| Failover hub | < 3 s | **1 604 ms** | **TERUJI (proses lokal, tanpa media)** |

Tidak ada target yang diturunkan. Yang tidak terukur tetap ditulis "tidak
teruji", bukan dianggap lulus.

## 8. Batas dan penyimpangan dari rencana

1. **100 proses server headless tidak bisa dijalankan di mesin ini.** Tiap
   proses memakai ~70–95 MB RSS → 100 proses ≈ 8 GB, melebihi RAM 8 GB
   (termasuk macOS + Flutter tooling). Karena itu skala 100 diuji pada sisi
   *klien* (100 soket WebSocket ke satu hub), sedangkan skala multi-server
   diuji pada 4–8 node.
2. **"Kill 10 dari 100 node" disimulasikan sebagai "kill 3 dari 8 node"** dan
   "kill 2 dari 4 node" — proporsinya sama (37,5 %), jumlah absolutnya tidak.
3. **Simulasi Wi-Fi putus = soket WS ditutup**, bukan Wi-Fi dimatikan. Jalur
   TCP nyata, paket hilang, dan reconnect NAT tidak diuji.
4. **Clock satu mesin**: latensi signaling diukur satu arah (`t` pada payload
   ping vs jam klien). Pada mesin berbeda, jam bisa berbeda — pengukuran
   seperti ini hanya sah pada satu host.
5. **Fan-out `file_uploaded` diukur, `config_update` tidak** — `config_update`
   hanya bisa dipicu dari UI server (tidak ada endpoint HTTP untuk itu).
6. **Tidak ada media yang mengalir** — semua proses headless tidak
   menjalankan encoder. Semua angka CPU/latensi di sini adalah angka
   *signaling*, bukan angka streaming.
7. **mDNS tidak diuji pada 100 server** — klien uji memakai IP langsung.

## 9. Yang **TIDAK** teruji (jangan diklaim lulus)

| Butir | Alasan |
|---|---|
| 100 PC **fisik** | tidak ada perangkat; simulasi 100 soket WS di satu mesin |
| Media nyata: encode, decode, glass-to-glass | headless server tidak menjalankan encoder; tidak ada HP/PC yang benar-benar exporting layar |
| p95 latensi glass-to-glass | tidak ada jalur media yang diukur |
| CPU HP (Android) | tidak ada HP di run ini |
| CPU hub saat streaming 100 PC | yang diukur hanya beban signalling |
| Fan-out tree 100 node | hanya 4–8 node; builder-nya diuji terpisah (unit test) |
| Wi-Fi vs kabel | seluruh trafik lewat loopback IP LAN |
| mDNS 100 PC | tidak diuji; klien memakai IP |
| Pemulihan setelah router mati (bukan proses server) | simulasi kill proses, bukan padam listrik |
| Upload 500 MB ke 100 PC | lihat `docs/13-scale-100-design.md` §14 (Stage 5) — 128 MB ke 8 node sudah diuji, sisanya TIDAK TERUJI |
| Keamanan saat 100 perangkat (lockout PIN, token) | diuji terpisah per unit, bukan pada skala 100 |

## 10. Kesimpulan

- Jalur **signaling** server kuat pada 100 perangkat: ramp 124 ms, p95 7 ms,
  CPU hub 12,3 %, RSS 97 MB.
- Rate limit Stage 6 **terbukti bekerja** pada beban nyata: 100 target
  tersebar 1,5 s (sesuai 50/detik), tanpa ada yang terlewat.
- Failover **terbukti** pada proses lokal: 1,6 s dari kill hub sampai backup
  dipromosikan (target < 3 s).
- Pemulihan tree setelah node mati: **~321 ms**.
- Semua angka ini **berlaku untuk signalling di loopback**. Beban media, CPU
  encode, dan perilaku Wi-Fi tetap terbuka dan harus diuji di perangkat nyata
  sebelum mengklaim sistem "siap 100 PC".

## 11. Cara mengulang

```bash
tools/verify.sh          # analyze + test + uji beban, semuanya via skrip
```

Tidak ada aplikasi yang perlu dijalankan manual. Untuk mengulang hanya uji
beban: `tools/load_test.sh` (tambah `--clients N` untuk skala lain).
