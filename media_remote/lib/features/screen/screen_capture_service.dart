import 'package:flutter/services.dart';

/// Jembatan ke `ScreenCaptureService.kt` (Android foreground service).
///
/// Android 10+ (+ wajib di Android 14+) mensyaratkan foreground service
/// bertipe `mediaProjection` **aktif sebelum** capture layar dimulai.
class ScreenCaptureService {
  const ScreenCaptureService();

  static const MethodChannel _channel = MethodChannel('nsvc/screen');

  /// Aktifkan foreground service + notifikasi "Berbagi layar".
  Future<bool> start({
    String title = 'Berbagi layar',
    String text = 'Layar sedang dikirim ke NSVC Server',
    bool withMic = false,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('startService', {
        'title': title,
        'text': text,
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
