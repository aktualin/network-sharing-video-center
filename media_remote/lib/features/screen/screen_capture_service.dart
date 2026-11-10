import 'package:flutter/services.dart';

/// Mode berbagi media yang menentukan tipe foreground service Android.
enum MediaShareMode { screen, camera, mic }

/// Jembatan ke `ScreenCaptureService.kt` (Android foreground service).
///
/// Foreground service menjaga proses tetap hidup selama HP berbagi media,
/// sehingga WebSocket + WebRTC **tidak terputus saat aplikasi masuk
/// background** (layar mati / tombol home). Tipe service disesuaikan mode:
/// layar (`mediaProjection`), kamera (`camera`), atau mic (`microphone`).
///
/// Android 10+ mewajibkan foreground service aktif sebelum capture layar, dan
/// Android 14+ mewajibkan tipe yang benar untuk kamera/mic di background.
class MediaForegroundService {
  const MediaForegroundService();

  static const MethodChannel _channel = MethodChannel('nsvc/screen');

  /// Aktifkan foreground service + notifikasi sesuai [mode].
  Future<bool> start({
    required MediaShareMode mode,
    bool withMic = false,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('startService', {
        'mode': mode.name,
        'withMic': withMic,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      throw ScreenCaptureException('Gagal memulai foreground service: ${e.message}');
    } on MissingPluginException {
      throw const ScreenCaptureException(
        'Foreground service tidak tersedia di platform ini',
      );
    }
  }

  /// Matikan foreground service.
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<bool>('stopService');
    } on PlatformException {
      // Service mungkin sudah mati; abaikan.
    } on MissingPluginException {
      // Platform tanpa service (mis. desktop) — abaikan.
    }
  }
}

class ScreenCaptureException implements Exception {
  const ScreenCaptureException(this.message);
  final String message;

  @override
  String toString() => message;
}
