# 05 — Konfigurasi Platform & Permission

## Android (`media_remote`)

### `android/app/src/main/AndroidManifest.xml`
- [ ] `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`, `CHANGE_WIFI_MULTICAST_STATE` (mDNS)
- [ ] `CAMERA`, `RECORD_AUDIO`, `MODIFY_AUDIO_SETTINGS`
- [ ] `POST_NOTIFICATIONS` (API 33+)
- [ ] `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PROJECTION`, `FOREGROUND_SERVICE_CAMERA`, `FOREGROUND_SERVICE_MICROPHONE` (API 34+)
- [ ] `WAKE_LOCK`
- [ ] `READ_MEDIA_VIDEO`, `READ_MEDIA_IMAGES` (API 33+), `READ_EXTERNAL_STORAGE` `maxSdkVersion=32`
- [ ] `<uses-feature android:name="android.hardware.camera" android:required="false"/>`
- [ ] `<service android:name=".ScreenCaptureService" android:foregroundServiceType="mediaProjection|camera|microphone" android:exported="false"/>`
- [ ] `android:usesCleartextTraffic="true"` pada `<application>` (server LAN tanpa TLS)
- [ ] `MainActivity` `android:launchMode="singleTop"`, `android:screenOrientation="unspecified"`

### `android/app/build.gradle.kts`
- [x] `minSdk`/`targetSdk` mengikuti default Flutter (minSdk 24, tidak dipaksa 23); `compileSdk = maxOf(flutter.compileSdkVersion, 37)` karena `permission_handler_android` 14.x mewajibkan SDK 37 (10 Nov 2026)
- [ ] `isCoreLibraryDesugaringEnabled` tidak diperlukan; Java 17 (`JavaVersion.VERSION_17`)
- [ ] `ndk.abiFilters` biarkan default (flutter_webrtc membawa arm64-v8a, armeabi-v7a, x86_64)

### Kotlin
- [ ] `ScreenCaptureService.kt`: `startForeground(id, notification, FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)` **sebelum** `getDisplayMedia`; channel notifikasi "Berbagi layar"; `stopSelf` saat `stream_stop`.
- [ ] `MainActivity.kt`: `MethodChannel("nsvc/screen")` dengan metode `startService`, `stopService`.

### Runtime permission (permission_handler)
- `Permission.camera`, `Permission.microphone`, `Permission.notification` (API 33+). File picker memakai system picker → tidak perlu storage permission di API 33+.

## macOS (`media_server`)

### `macos/Runner/DebugProfile.entitlements` & `Release.entitlements`
- [ ] `com.apple.security.app-sandbox` = **false** untuk Debug (mempermudah webview, media_kit, port bind). Jika sandbox dipertahankan untuk Release: `com.apple.security.network.server`, `com.apple.security.network.client`, `com.apple.security.device.camera`, `com.apple.security.device.audio-input`, `com.apple.security.files.user-selected.read-write`.
- [ ] `com.apple.security.cs.allow-jit` = true (Debug, untuk hot reload)

### `macos/Runner/Info.plist`
- [ ] `NSLocalNetworkUsageDescription` — "Aplikasi menerima koneksi dari perangkat di jaringan lokal."
- [ ] `NSBonjourServices` — array: `_mediaserver._tcp`
- [ ] `NSCameraUsageDescription`, `NSMicrophoneUsageDescription` (dibutuhkan flutter_webrtc walau server hanya menerima)

### `macos/Podfile`
- [x] `platform :osx, '12.0'` (target selaras dengan Runner Xcode project)

### Lain
- Xcode penuh wajib (bukan hanya Command Line Tools) untuk build macOS.
- Firewall macOS akan meminta izin "Allow incoming connections" saat pertama bind 45678.

## Windows (`media_server`)

- [ ] Visual Studio 2022 Build Tools dengan workload **Desktop development with C++**.
- [ ] `windows/runner/main.cpp`: tidak perlu diubah; `window_manager` menangani title bar.
- [ ] Firewall: inbound TCP 45678-45697 (default + fallback) dan UDP semua port untuk `media_server.exe`. Diterapkan oleh installer (B12.3) atau manual:
  ```powershell
  netsh advfirewall firewall add rule name="NSVC TCP" dir=in action=allow protocol=TCP localport=45678-45697 program="%ProgramFiles%\NSVC\media_server.exe"
  netsh advfirewall firewall add rule name="NSVC UDP" dir=in action=allow protocol=UDP program="%ProgramFiles%\NSVC\media_server.exe"
  ```
- [ ] `webview_windows` membutuhkan WebView2 Runtime (sudah ada di Windows 10 20H2+/11; installer bisa menyertakan bootstrapper).
- [ ] `media_kit_libs_video` membawa DLL libmpv; pastikan ikut di zip rilis.
- [ ] Acrylic: `flutter_acrylic` `WindowEffect.acrylic` Win10 1803+; `mica` Win11 22000+; deteksi lewat `Platform.operatingSystemVersion`.

## Emulator Android
- mDNS host tidak terlihat → gunakan IP manual `10.0.2.2:45678`.
- Kamera emulator virtual OK; `getDisplayMedia` berfungsi di API 29+ image.

## TURN (opsional, B10.5)

Konfigurasi coturn siap pakai ada di `infra/coturn/` (`turnserver.conf`, `docker-compose.yml`, `README.md`): port 3478 UDP/TCP, relay UDP 49160–49200, kredensial dari variabel lingkungan `TURN_USER`/`TURN_PASSWORD`. Aplikasi tidak pernah membutuhkan TURN di satu LAN.
