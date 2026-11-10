import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';

/// Satu item konten yang bisa ditampilkan: live dari HP, file, gambar, YouTube.
class SharedContent {
  const SharedContent({
    required this.id,
    required this.type,
    required this.title,
    required this.startedAt,
    this.deviceId,
    this.streamId,
    this.isLive = false,
    this.signalLost = false,
    this.size,
    this.thumbnailUrl,
    this.url,
  });

  /// sourceId untuk live, fileId untuk file, `yt:<id>` untuk YouTube,
  /// `web:<id>` untuk halaman web.
  final String id;
  final ContentType type;
  final String title;
  final DateTime startedAt;
  final String? deviceId;
  final String? streamId;
  final bool isLive;
  final bool signalLost;
  final int? size;
  final String? thumbnailUrl;

  /// URL halaman untuk konten `web`.
  final String? url;

  SharedContent copyWith({
    String? title,
    bool? isLive,
    bool? signalLost,
    String? thumbnailUrl,
  }) =>
      SharedContent(
        id: id,
        type: type,
        title: title ?? this.title,
        startedAt: startedAt,
        deviceId: deviceId,
        streamId: streamId,
        isLive: isLive ?? this.isLive,
        signalLost: signalLost ?? this.signalLost,
        size: size,
        thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
        url: url,
      );
}

/// Petakan jenis stream ke tipe konten yang ditampilkan di stage.
ContentType contentTypeOf(StreamKind kind) {
  switch (kind) {
    case StreamKind.screen:
      return ContentType.screen;
    case StreamKind.mic:
      return ContentType.mic;
    case StreamKind.camera:
      return ContentType.camera;
  }
}

/// Daftar semua konten yang dikenal server.
class ContentRegistry extends Notifier<Map<String, SharedContent>> {
  @override
  Map<String, SharedContent> build() {
    ref.keepAlive();
    return {};
  }

  void addLive({
    required String sourceId,
    required ContentType type,
    required String title,
    String? deviceId,
    String? streamId,
  }) {
    state = {
      ...state,
      sourceId: SharedContent(
        id: sourceId,
        type: type,
        title: title,
        startedAt: DateTime.now(),
        deviceId: deviceId,
        streamId: streamId,
        isLive: true,
      ),
    };
  }

  /// Daftarkan berkas upload. Id konten memakai format `file:<fileId>`
  /// supaya konsisten dengan [SourceId] dan slot stage.
  void addFile({
    required String fileId,
    required ContentType type,
    required String title,
    required int size,
    String? thumbnailUrl,
  }) {
    final id = SourceId.file(fileId);
    state = {
      ...state,
      id: SharedContent(
        id: id,
        type: type,
        title: title,
        startedAt: DateTime.now(),
        size: size,
        thumbnailUrl: thumbnailUrl,
      ),
    };
  }

  void addYoutube({required String videoId, required String title}) {
    final id = SourceId.youtube(videoId);
    state = {
      ...state,
      id: SharedContent(
        id: id,
        type: ContentType.youtube,
        title: title,
        startedAt: DateTime.now(),
        thumbnailUrl: 'https://img.youtube.com/vi/$videoId/hqdefault.jpg',
      ),
    };
  }

  /// Daftarkan halaman web. Id pendek (`web:<id>`) supaya muat di sourceId;
  /// URL asli disimpan di [SharedContent.url]. Mengembalikan sourceId.
  String addWeb({required String url, required String title}) {
    // Id deterministik dari URL supaya buka ulang URL sama tidak dobel.
    final existing = state.values
        .where((c) => c.type == ContentType.web && c.url == url)
        .firstOrNull;
    if (existing != null) return existing.id;
    final id = SourceId.web(url.hashCode.toUnsigned(32).toRadixString(36));
    state = {
      ...state,
      id: SharedContent(
        id: id,
        type: ContentType.web,
        title: title,
        startedAt: DateTime.now(),
        url: url,
      ),
    };
    return id;
  }

  void markLost(String id) {
    final c = state[id];
    if (c == null) return;
    state = {...state, id: c.copyWith(signalLost: true)};
  }

  void remove(String id) {
    if (!state.containsKey(id)) return;
    final next = {...state}..remove(id);
    state = next;
  }

  void clear() => state = {};
}

final contentRegistryProvider =
    NotifierProvider<ContentRegistry, Map<String, SharedContent>>(ContentRegistry.new);

/// Konten live saja.
final liveContentProvider = Provider<List<SharedContent>>((ref) {
  final all = ref.watch(contentRegistryProvider);
  return all.values.where((c) => c.isLive).toList();
});
