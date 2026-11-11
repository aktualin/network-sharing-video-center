import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../core/config/config_store.dart';
import '../../core/logger/app_logger.dart';
import 'media_source.dart';

/// Status pool renderer.
class RendererPoolState {
  const RendererPoolState({this.active = 0, this.max = 16, this.rejected = 0});
  final int active;
  final int max;
  final int rejected;

  RendererPoolState copyWith({int? active, int? max, int? rejected}) =>
      RendererPoolState(
        active: active ?? this.active,
        max: max ?? this.max,
        rejected: rejected ?? this.rejected,
      );
}

class _PooledRenderer {
  _PooledRenderer(this.renderer, this.sourceId);
  final RTCVideoRenderer renderer;
  final String sourceId;
  bool released = false;
}

/// Pool renderer video.
///
/// Satu stream boleh tampil di beberapa tempat, tetapi tiap tampilan memakai
/// `RTCVideoRenderer` sendiri (viewKey berbeda) agar Flutter bisa placing
/// widget-nya. Decoding tetap satu karena `MediaStream` yang sama dipakai.
class RendererPool extends Notifier<RendererPoolState> {
  final Map<String, _PooledRenderer> _entries = {};

  @override
  RendererPoolState build() {
    ref.keepAlive();
    return const RendererPoolState();
  }

  AppLogger get _log => ref.read(loggerProvider.notifier);

  int get activeCount => _entries.length;

  /// Ambil renderer untuk [viewKey]. Null bila pool penuh atau stream hilang.
  Future<RTCVideoRenderer?> acquire({
    required String sourceId,
    required String viewKey,
  }) async {
    final existing = _entries[viewKey];
    if (existing != null && !existing.released) {
      return existing.renderer;
    }

    final max = ref.read(rendererPoolLimitProvider);
    if (_entries.length >= max) {
      state = state.copyWith(rejected: state.rejected + 1);
      _log.warn(
        LogSource.webrtc,
        'pool renderer penuh ($max), tampilan "$viewKey" ditolak',
      );
      return null;
    }

    final source = ref.read(liveSourcesProvider)[sourceId];
    if (source == null) {
      _log.warn(
        LogSource.webrtc,
        'sumber "$sourceId" tidak ada, renderer tidak dibuat',
      );
      return null;
    }

    final renderer = RTCVideoRenderer();
    await renderer.initialize();
    renderer.srcObject = source.stream;
    _entries[viewKey] = _PooledRenderer(renderer, sourceId);
    state = state.copyWith(active: _entries.length, max: max);
    return renderer;
  }

  /// Lepas renderer milik [viewKey].
  void release(String viewKey) {
    final entry = _entries.remove(viewKey);
    if (entry == null) return;
    entry.released = true;
    entry.renderer.srcObject = null;
    entry.renderer.dispose();
    state = state.copyWith(active: _entries.length);
  }

  /// Lepas semua renderer milik satu sumber (mis. perangkat putus).
  void releaseSource(String sourceId) {
    final keys = _entries.entries
        .where((e) => e.value.sourceId == sourceId)
        .map((e) => e.key)
        .toList();
    for (final k in keys) {
      release(k);
    }
  }

  /// Jumlah renderer aktif untuk satu sumber.
  int countFor(String sourceId) =>
      _entries.values.where((e) => e.sourceId == sourceId).length;

  /// Arahkan ulang renderer milik [sourceId] ke stream terbaru.
  ///
  /// Track audio biasanya tiba **setelah** track video, dan snapshot stream
  /// di server dibuat per event `onTrack`. Tanpa arah ulang, renderer tetap
  /// memegang snapshot video-only: audio tetap berbunyi (native mencari
  /// stream lewat id) tapi volume/mute tidak bisa mengatur track audio.
  void rebindSource(String sourceId, MediaStream stream) {
    for (final entry in _entries.values.toList()) {
      if (entry.sourceId != sourceId) continue;
      if (identical(entry.renderer.srcObject, stream)) continue;
      try {
        entry.renderer.srcObject = stream;
      } catch (e) {
        _log.warn(
          LogSource.webrtc,
          'gagal arahkan ulang renderer $sourceId: $e',
        );
      }
    }
  }

  /// Set volume audio (0..1) untuk semua renderer milik satu sumber.
  void setSourceVolume(String sourceId, double volume) {
    for (final entry in _entries.values) {
      if (entry.sourceId != sourceId) continue;
      try {
        entry.renderer.setVolume(volume);
      } catch (e) {
        _log.warn(LogSource.webrtc, 'gagal set volume $sourceId: $e');
      }
    }
  }
}

final rendererPoolProvider = NotifierProvider<RendererPool, RendererPoolState>(
  RendererPool.new,
);

/// Batas renderer aktif (dari config server).
final rendererPoolLimitProvider = Provider<int>((ref) {
  return ref.watch(configValueProvider).maxRenderers;
});
