import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../core/logger/app_logger.dart';

/// Halaman embed resmi YouTube (IFrame Player API). Video dimulai dalam
/// keadaan mute agar autoplay diizinkan oleh browser engine.
String youtubeEmbedHtml(String videoId) => '''
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}#player{width:100%;height:100%}</style>
</head>
<body>
<div id="player"></div>
<script src="https://www.youtube.com/iframe_api"></script>
<script>
  var player;
  function onYouTubeIframeAPIReady() {
    player = new YT.Player('player', {
      width: '100%', height: '100%',
      videoId: '$videoId',
      playerVars: { autoplay: 1, mute: 1, controls: 0, rel: 0, playsinline: 1 },
      events: { onReady: function (e) { e.target.playVideo(); } }
    });
  }
</script>
</body>
</html>
''';

class _YoutubeEntry {
  _YoutubeEntry(this.controller, this.ownerViewKey);
  final WebviewController controller;
  final String ownerViewKey;
}

/// Pool webview YouTube: satu webview per video. Tampilan kedua untuk video
/// yang sama tidak membuat player baru (stream tidak dirender dua kali).
class YoutubePlayerPool extends Notifier<int> {
  final Map<String, _YoutubeEntry> _entries = {};

  @override
  int build() {
    ref.keepAlive();
    ref.onDispose(() {
      for (final e in _entries.values) {
        e.controller.dispose();
      }
      _entries.clear();
    });
    return 0;
  }

  AppLogger get _log => ref.read(loggerProvider.notifier);

  /// Webview hanya tersedia di Windows (webview_windows / WebView2).
  static bool get supported => Platform.isWindows;

  /// Pemilik tampilan untuk [sourceId], null kalau belum ada.
  String? ownerOf(String sourceId) => _entries[sourceId]?.ownerViewKey;

  Future<WebviewController?> acquire({
    required String sourceId,
    required String videoId,
    required String viewKey,
  }) async {
    if (!supported) return null;
    final existing = _entries[sourceId];
    if (existing != null) {
      return existing.ownerViewKey == viewKey ? existing.controller : null;
    }
    final controller = WebviewController();
    _entries[sourceId] = _YoutubeEntry(controller, viewKey);
    state = _entries.length;
    try {
      await controller.initialize();
      await controller.loadStringContent(youtubeEmbedHtml(videoId));
      return controller;
    } catch (e) {
      _log.error(LogSource.youtube, 'webview YouTube gagal ($videoId): $e');
      release(sourceId, viewKey);
      return null;
    }
  }

  void release(String sourceId, String viewKey) {
    final entry = _entries[sourceId];
    if (entry == null || entry.ownerViewKey != viewKey) return;
    _entries.remove(sourceId);
    entry.controller.dispose();
    state = _entries.length;
  }
}

final youtubePlayerPoolProvider =
    NotifierProvider<YoutubePlayerPool, int>(YoutubePlayerPool.new);
