import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../upload/file_store.dart';
import '../upload/upload_service.dart';

/// Hasil penggantian wallpaper.
class WallpaperResult {
  const WallpaperResult(this.ok, this.message);
  final bool ok;
  final String message;
}

typedef _SpiNative = Int32 Function(Uint32 action, Uint32 param, Pointer<Utf16> value, Uint32 winIni);
typedef _SpiDart = int Function(int action, int param, Pointer<Utf16> value, int winIni);

/// Ganti wallpaper desktop dari gambar yang sudah diupload (B9.5).
///
/// Windows: `SystemParametersInfoW(SPI_SETDESKWALLPAPER)` lewat FFI.
/// Platform lain (macOS saat dev): hanya simulasi, tulis log, wallpaper
/// pengguna tidak diubah.
class WallpaperService {
  WallpaperService(this.ref);

  final Ref ref;
  bool _attached = false;

  static const _spiSetDeskWallpaper = 0x0014;
  static const _spifUpdateIniFile = 0x01;
  static const _spifSendChange = 0x02;

  AppLogger get _log => ref.read(loggerProvider.notifier);

  void attach() {
    if (_attached) return;
    _attached = true;
    // Role operator sudah dicek SignalingHub (wallpaper_set operator-only).
    ref.read(signalingHubProvider).registerHandler(MessageType.wallpaperSet, _onSet);
  }

  Future<void> _onSet(WsConnection conn, SignalMessage msg) async {
    final fileId = msg.str('fileId');
    if (fileId == null) {
      conn.send(SignalMessage.error(
          code: ErrorCode.badMessage, message: 'fileId wajib', replyTo: msg.id));
      return;
    }
    final result = await setFromFile(fileId, deviceId: conn.deviceId);
    if (result.ok) {
      conn.send(SignalMessage.wallpaperResult(ok: true, message: result.message));
    } else {
      conn.send(SignalMessage.error(
          code: ErrorCode.notFound, message: result.message, replyTo: msg.id));
    }
  }

  /// Ganti wallpaper dari file upload [fileId] (harus gambar).
  Future<WallpaperResult> setFromFile(String fileId, {String? deviceId}) async {
    final stored = ref.read(uploadRegistryProvider.notifier).byId(fileId);
    if (stored == null || stored.type != ContentType.image) {
      _log.warn(LogSource.server, 'wallpaper ditolak: file bukan gambar / tidak ada',
          deviceId: deviceId);
      return const WallpaperResult(false, 'file gambar tidak ditemukan');
    }
    final dir = await ref.read(uploadDirProvider.future);
    final path = FileStore(dir).fileFor(stored).path;

    if (!Platform.isWindows) {
      _log.info(LogSource.server, '[simulasi] wallpaper akan diganti ke ${stored.name}',
          deviceId: deviceId);
      return const WallpaperResult(true, 'simulasi (bukan Windows)');
    }

    final ok = _setWindowsWallpaper(path);
    if (ok) {
      _log.info(LogSource.server, 'wallpaper diganti ke ${stored.name}', deviceId: deviceId);
      return const WallpaperResult(true, 'wallpaper diganti');
    }
    _log.error(LogSource.server, 'SystemParametersInfoW gagal untuk ${stored.name}',
        deviceId: deviceId);
    return const WallpaperResult(false, 'gagal mengganti wallpaper');
  }

  bool _setWindowsWallpaper(String path) {
    final user32 = DynamicLibrary.open('user32.dll');
    final spi = user32.lookupFunction<_SpiNative, _SpiDart>('SystemParametersInfoW');
    final pathPtr = path.toNativeUtf16();
    try {
      final r = spi(_spiSetDeskWallpaper, 0, pathPtr, _spifUpdateIniFile | _spifSendChange);
      return r != 0;
    } finally {
      malloc.free(pathPtr);
    }
  }
}

final wallpaperServiceProvider = Provider<WallpaperService>((ref) {
  ref.keepAlive();
  return WallpaperService(ref);
});
