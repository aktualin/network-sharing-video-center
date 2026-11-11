import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../content/content_registry.dart';
import '../output/output_manager.dart';
import '../stage/stage_actions.dart';

/// Menangani `web_open` / `web_close` dari HP: menampilkan halaman web
/// sembarang lewat webview (loadUrl), paralel dengan YoutubeService.
class WebService {
  WebService(this.ref);

  final Ref ref;
  bool _attached = false;

  /// Batas halaman web aktif bersamaan (mengikuti batas YouTube).
  static const maxActive = 2;

  AppLogger get _log => ref.read(loggerProvider.notifier);

  void attach() {
    if (_attached) return;
    _attached = true;
    final hub = ref.read(signalingHubProvider);
    hub.registerHandler(MessageType.webOpen, _onOpen);
    hub.registerHandler(MessageType.webClose, _onClose);
  }

  int get activeCount => ref
      .read(contentRegistryProvider)
      .values
      .where((c) => c.type == ContentType.web)
      .length;

  Future<void> _onOpen(WsConnection conn, SignalMessage msg) async {
    final result = open(
      msg.str('url')!,
      title: msg.str('title'),
      deviceId: conn.deviceId,
    );
    if (result != null) {
      conn.send(
        SignalMessage.error(
          code: result,
          message: _messageFor(result),
          replyTo: msg.id,
        ),
      );
    }
  }

  Future<void> _onClose(WsConnection conn, SignalMessage msg) async {
    close(msg.str('url')!, deviceId: conn.deviceId);
  }

  /// Daftarkan URL lalu langsung tampilkan di Program (auto-show, tanpa
  /// approval operator). Null kalau berhasil, atau kode error.
  ErrorCode? open(String url, {String? title, String? deviceId}) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      return ErrorCode.badMessage;
    }
    final registry = ref.read(contentRegistryProvider.notifier);
    final already = ref
        .read(contentRegistryProvider)
        .values
        .any((c) => c.type == ContentType.web && c.url == url);
    if (!already && activeCount >= maxActive) {
      _log.warn(
        LogSource.web,
        'web_open ditolak: sudah $maxActive aktif',
        deviceId: deviceId,
      );
      return ErrorCode.limitReached;
    }
    final id = registry.addWeb(url: url, title: title ?? uri.host);
    _log.info(
      LogSource.web,
      'Halaman web dibuka: ${uri.host}',
      deviceId: deviceId,
    );
    _autoShow(id);
    return null;
  }

  /// Tutup halaman: kosongkan slot yang memakainya lalu hapus dari registry.
  void close(String url, {String? deviceId}) {
    final content = ref
        .read(contentRegistryProvider)
        .values
        .where((c) => c.type == ContentType.web && c.url == url)
        .firstOrNull;
    if (content == null) return;
    ref.read(contentStageActionsProvider).stopSource(content.id);
    _log.info(
      LogSource.web,
      'Halaman web ditutup: ${Uri.parse(url).host}',
      deviceId: deviceId,
    );
  }

  /// Auto-show: langsung di Program + output fullscreen (pola StageSync).
  ///
  /// Sumber yang sudah di Program tidak ditendang — halaman web masuk slot
  /// tambahan supaya tayang kamera HP tidak terputus.
  void _autoShow(String sourceId) {
    ref.read(contentStageActionsProvider).showAdditive(sourceId);
    ref.read(outputManagerProvider.notifier).autoEnable();
  }

  static String _messageFor(ErrorCode code) => switch (code) {
    ErrorCode.limitReached => 'maksimal $maxActive halaman web aktif',
    _ => 'url tidak valid',
  };
}

final webServiceProvider = Provider<WebService>((ref) {
  ref.keepAlive();
  return WebService(ref);
});
