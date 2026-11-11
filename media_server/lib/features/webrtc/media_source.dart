import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../core/protocol/protocol.dart';

/// Sumber media live dari satu perangkat (kamera / layar / mikrofon).
class MediaSource {
  const MediaSource({
    required this.sourceId,
    required this.deviceId,
    required this.streamId,
    required this.kind,
    required this.stream,
    this.width,
    this.height,
    this.fps,
  });

  /// `$deviceId:$streamId`
  final String sourceId;
  final String deviceId;
  final String streamId;
  final StreamKind kind;
  final MediaStream stream;
  final int? width;
  final int? height;
  final int? fps;

  bool get hasVideo => kind == StreamKind.screen || kind == StreamKind.camera;

  /// Sumber membawa track audio?
  ///
  /// Dihitung dari track yang benar-benar ada di stream. Android
  /// `getDisplayMedia` **tidak pernah** mengembalikan track audio
  /// (`flutter_webrtc` → `GetUserMediaImpl.getDisplayMedia` selalu mengisi
  /// array `audioTracks` kosong), jadi asumsi "selalu ada audio" pernah
  /// berbohong ke UI.
  bool get hasAudio => stream.getTracks().any((t) => t.kind == 'audio');
}

/// Peta sourceId → sumber live. Owner tunggal `MediaStream` (dokumen 04).
class LiveSourceRegistry extends Notifier<Map<String, MediaSource>> {
  @override
  Map<String, MediaSource> build() {
    ref.keepAlive();
    return {};
  }

  void add(MediaSource source) => state = {...state, source.sourceId: source};

  /// Perbarui jenis sumber yang sudah ada (mis. `stream_started` telat
  /// sampai setelah `onTrack` membuat sumber dengan tebakan default).
  void updateKind(String sourceId, StreamKind kind) {
    final s = state[sourceId];
    if (s == null || s.kind == kind) return;
    state = {
      ...state,
      sourceId: MediaSource(
        sourceId: s.sourceId,
        deviceId: s.deviceId,
        streamId: s.streamId,
        kind: kind,
        stream: s.stream,
        width: s.width,
        height: s.height,
        fps: s.fps,
      ),
    };
  }

  MediaSource? of(String sourceId) => state[sourceId];

  /// Tandai sumber hilang (perangkat putus) tanpa menghapus stream-nya.
  void markLost(String sourceId) {
    final s = state[sourceId];
    if (s == null) return;
    state = {...state};
  }

  void remove(String sourceId) {
    if (!state.containsKey(sourceId)) return;
    final next = {...state}..remove(sourceId);
    state = next;
  }

  void removeByDevice(String deviceId) {
    state = {
      for (final e in state.entries)
        if (e.value.deviceId != deviceId) e.key: e.value,
    };
  }
}

final liveSourcesProvider =
    NotifierProvider<LiveSourceRegistry, Map<String, MediaSource>>(
      LiveSourceRegistry.new,
    );

/// Daftar source milik satu perangkat.
final deviceSourcesProvider = Provider.family<List<MediaSource>, String>((
  ref,
  deviceId,
) {
  final all = ref.watch(liveSourcesProvider);
  return all.values.where((s) => s.deviceId == deviceId).toList();
});
