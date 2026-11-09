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

## Visual C++ Runtime (opsional)

Aplikasi Flutter Windows butuh Microsoft Visual C++ Runtime (2015–2022, x64).
`flutter build windows` hanya menyalin DLL runtime ke `Release\` kalau DLL itu
ditemukan di mesin build, jadi PC tujuan yang "bersih" bisa gagal membuka
aplikasi (error `MSVCP140.dll` / `VCRUNTIME140.dll` tidak ditemukan).

Untuk membundelnya, taruh `vc_redist.x64.exe` (dari situs Microsoft) di
`installer\redist\vc_redist.x64.exe` sebelum menjalankan ISCC. Installer lalu
memasangnya secara diam-diam, hanya bila runtime belum terpasang. Tanpa file itu
script tetap bisa dikompilasi; langkah runtime dilewati.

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
