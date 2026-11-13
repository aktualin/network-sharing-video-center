# Installer Windows (Inno Setup)

Script `media_server.iss` membungkus hasil build Windows `media_server` menjadi
installer `NSVC-Server-Setup-<versi>.exe` (x64, butuh hak admin karena
menambahkan aturan firewall).

## Membangun di Windows

Kebutuhan: Flutter (Windows desktop aktif), Visual Studio dengan workload
"Desktop development with C++", dan [Inno Setup 6](https://jrsoftware.org/isinfo.php).

```powershell
# 1. Build aplikasi
cd media_server
flutter pub get
flutter build windows --release
cd ..

# 2. Buat installer (dari root repo)
& "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" /DAppVersion=1.2.3 installer\media_server.iss
```

Hasilnya: `installer\Output\NSVC-Server-Setup-1.2.3.exe`. Tanpa `/DAppVersion`,
versi default `1.0.0`. Kalau `media_server.exe` belum ada di
`media_server\build\windows\x64\runner\Release\`, ISCC berhenti dengan pesan
error.

Isi folder `Release\` disalin seluruhnya (termasuk subfolder `data\`), jadi DLL
plugin seperti `media_kit` (libmpv), `flutter_webrtc`, dan `webview_windows` ikut
terpasang tanpa perlu didaftarkan satu per satu.

Bahasa installer: Inggris, ditambah Indonesia bila file
`Languages\Indonesian.isl` ada di folder Inno Setup (file ini tidak selalu ikut
instalasi standar; unduh dari halaman terjemahan Inno Setup kalau perlu).

## Visual C++ Runtime

Aplikasi Flutter Windows butuh Microsoft Visual C++ Runtime (2015–2022, x64).
`flutter build windows` **tidak** menyalin DLL runtime (`msvcp140.dll`,
`vcruntime140.dll`, `vcruntime140_1.dll`) ke `Release\`, jadi tanpa penanganan
khusus PC tujuan yang "bersih" gagal membuka aplikasi dengan error
`The code execution cannot proceed because MSVCP140.dll was not found`.

Workflow CI `build` (.github/workflows/build.yml) menanganinya dua lapis:

1. **DLL CRT app-local** — sesudah build, DLL CRT disalin dari toolchain Visual
   Studio runner ke `Release\`. Ikut terbawa ke zip portable maupun installer,
   sehingga aplikasi bisa jalan walau runtime sistem belum terpasang.
2. **`vc_redist.x64.exe`** — CI mengunduhnya ke `installer\redist\` sebelum
   ISCC jalan. Installer lalu memasang runtime secara sistem-wide, diam-diam,
   hanya bila belum terpasang (fungsi `VCRedistNeeded` di script `.iss`).

Untuk build manual di Windows, lakukan keduanya sendiri: salin DLL dari
`...\VC\Redist\MSVC\<versi>\x64\Microsoft.VC143.CRT\` ke `Release\`, dan taruh
`vc_redist.x64.exe` (tautan resmi:
<https://learn.microsoft.com/cpp/windows/latest-supported-vc-redist>) di
`installer\redist\` sebelum menjalankan ISCC. Tanpa file-file itu script tetap
terkompilasi, tetapi aplikasi hanya jalan di PC yang sudah punya runtime.

## Aturan firewall yang dibuat

Semua aturan inbound, profil **Private** dan **Domain**. Aturan dengan nama sama
dihapus dulu sebelum ditambah (instal ulang/upgrade aman), dan dihapus lagi saat
uninstall.

| Nama aturan                    | Isi                                                    |
| ------------------------------ | ------------------------------------------------------ |
| `NSVC Server HTTP/WebSocket`   | TCP 8080 (HTTP, upload, dan signaling `/ws`)           |
| `NSVC Server mDNS`             | UDP 5353 (discovery `_mediaserver._tcp`)               |
| `NSVC Server WebRTC`           | Program `media_server.exe`, UDP dan TCP (2 aturan)     |

Aturan program diperlukan karena media WebRTC memakai port UDP acak (ephemeral),
jadi aturan port saja tidak cukup.

Cek di PowerShell/CMD:

```powershell
netsh advfirewall firewall show rule name="NSVC Server HTTP/WebSocket"
netsh advfirewall firewall show rule name="NSVC Server mDNS"
netsh advfirewall firewall show rule name="NSVC Server WebRTC" verbose
```

Penting: aturan hanya berlaku di profil Private/Domain. Kalau Wi-Fi PC tercatat
sebagai jaringan **Public**, ubah ke **Private** (Settings → Network & Internet →
properti jaringan), atau HP tidak akan bisa terhubung.

## Hal yang perlu diketahui

- **Data pengguna tidak dihapus saat uninstall.** Konfigurasi, file upload, log,
  dan scene disimpan di folder data aplikasi (`%APPDATA%\org.mediaserver\media_server`,
  lewat `path_provider`). Hapus manual kalau ingin bersih total.
- Aplikasi yang sedang berjalan ditutup otomatis saat upgrade.
- Setelah instalasi, aplikasi dijalankan sebagai pengguna biasa (bukan admin),
  supaya data tersimpan di profil pengguna yang benar.
- **AP/Client Isolation:** kalau router memblokir komunikasi antar-klien Wi-Fi,
  HP tidak bisa menjangkau PC walau firewall sudah benar. Matikan fitur itu di
  router, atau pakai jaringan lain. Firewall atau router yang memblokir UDP 5353
  membuat discovery mDNS gagal; pakai input IP manual atau scan QR.
- **TURN tidak wajib.** Di satu LAN aplikasi jalan penuh tanpa TURN, STUN, atau
  internet. Lihat [`infra/coturn/README.md`](../infra/coturn/README.md) untuk kasus
  yang memang butuh relay (port 3478 dan 49160–49200 ada di mesin TURN, bukan
  diatur installer ini).
