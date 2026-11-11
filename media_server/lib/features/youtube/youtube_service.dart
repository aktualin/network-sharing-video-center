import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../content/content_registry.dart';
import '../output/output_manager.dart';
import '../stage/stage_actions.dart';

/// Menangani `youtube_open` / `youtube_close` dari HP (B9.4).
///
/// Server hanya mencatat videoId dan memutarnya lewat embed resmi
/// (IFrame API di webview). Tidak ada unduh atau ekstraksi stream.
class YoutubeService {
  YoutubeService(this.ref);

  final Ref ref;
  bool _attached = false;

  /// Batas video YouTube aktif bersamaan (FR-54).
  static const maxActive = 2;

  AppLogger get _log => ref.read(loggerProvider.notifier);

  void attach() {
    if (_attached) return;
    _attached = true;
    final hub = ref.read(signalingHubProvider);
    hub.registerHandler(MessageType.youtubeOpen, _onOpen);
    hub.registerHandler(MessageType.youtubeClose, _onClose);
  }

  /// Jumlah video YouTube yang sedang terdaftar.
  int get activeCount => ref
      .read(contentRegistryProvider)
      .values
      .where((c) => c.type == ContentType.youtube)
      .length;

  Future<void> _onOpen(WsConnection conn, SignalMessage msg) async {
    final videoId = msg.str('videoId')!;
    final result = open(
      videoId,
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
    close(msg.str('videoId')!, deviceId: conn.deviceId);
  }

  /// Daftarkan video lalu langsung tampilkan di Program (auto-show, tanpa
  /// approval operator). Null kalau berhasil, atau kode error.
  ErrorCode? open(String videoId, {String? title, String? deviceId}) {
    if (!SignalMessage.youtubeIdPattern.hasMatch(videoId)) {
      return ErrorCode.badMessage;
    }
    final id = SourceId.youtube(videoId);
    final registry = ref.read(contentRegistryProvider.notifier);
    if (ref.read(contentRegistryProvider).containsKey(id)) {
      _autoShow(id);
      return null;
    }
    if (activeCount >= maxActive) {
      _log.warn(
        LogSource.youtube,
        'youtube_open ditolak: sudah $maxActive aktif',
        deviceId: deviceId,
      );
      return ErrorCode.limitReached;
    }
    registry.addYoutube(videoId: videoId, title: title ?? 'YouTube $videoId');
    _log.info(
      LogSource.youtube,
      'YouTube dibuka: $videoId',
      deviceId: deviceId,
    );
    _autoShow(id);
    return null;
  }

  /// Auto-show: langsung di Program + output fullscreen (pola StageSync).
  ///
  /// Sumber yang sudah di Program tidak ditendang — YouTube masuk slot
  /// tambahan supaya tayang kamera HP tidak terputus.
  void _autoShow(String sourceId) {
    ref.read(contentStageActionsProvider).showAdditive(sourceId);
    ref.read(outputManagerProvider.notifier).autoEnable();
  }

  /// Tutup video: kosongkan slot yang memakainya lalu hapus dari registry.
  void close(String videoId, {String? deviceId}) {
    final id = SourceId.youtube(videoId);
    if (!ref.read(contentRegistryProvider).containsKey(id)) return;
    ref.read(contentStageActionsProvider).stopSource(id);
    _log.info(
      LogSource.youtube,
      'YouTube ditutup: $videoId',
      deviceId: deviceId,
    );
  }

  static String _messageFor(ErrorCode code) => switch (code) {
    ErrorCode.limitReached => 'maksimal $maxActive video YouTube aktif',
    _ => 'videoId tidak valid',
  };
}

final youtubeServiceProvider = Provider<YoutubeService>((ref) {
  ref.keepAlive();
  return YoutubeService(ref);
});
