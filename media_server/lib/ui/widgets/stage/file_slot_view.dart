import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/protocol/protocol.dart';
import '../../../features/upload/file_store.dart';
import '../../../features/upload/upload_service.dart';
import '../../../features/player/slot_player.dart';

/// Tampilan slot untuk berkas lokal: video diputar dengan media_kit,
/// gambar ditampilkan langsung.
class FileSlotView extends ConsumerStatefulWidget {
  const FileSlotView({
    super.key,
    required this.sourceId,
    required this.viewKey,
  });

  final String sourceId;
  final String viewKey;

  @override
  ConsumerState<FileSlotView> createState() => _FileSlotViewState();
}

class _FileSlotViewState extends ConsumerState<FileSlotView> {
  VideoController? _controller;
  String? _resolvedPath;
  bool _failed = false;

  /// Berkas audio (mp3): Video() hanya hitam, jadi tampilkan penanda audio.
  String? _audioName;

  /// Disimpan di field: `ref` tidak boleh dipakai di `dispose()`.
  late final SlotPlayerPool _pool;

  @override
  void initState() {
    super.initState();
    _pool = ref.read(slotPlayerPoolProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  @override
  void didUpdateWidget(covariant FileSlotView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourceId != widget.sourceId ||
        oldWidget.viewKey != widget.viewKey) {
      _release();
      WidgetsBinding.instance.addPostFrameCallback((_) => _open());
    }
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  void _release() {
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      _pool.release(widget.viewKey);
    }
  }

  Future<void> _open() async {
    final id = StoredFile.idFromSourceId(widget.sourceId);
    if (id == null) return;
    final registry = ref.read(uploadRegistryProvider.notifier);
    final stored = registry.byId(id);
    if (stored == null) {
      setState(() => _failed = true);
      return;
    }
    final dir = await ref.read(uploadDirProvider.future);
    // Widget bisa sudah dibuang saat menunggu direktori upload.
    if (!mounted) return;
    final path = FileStore(dir).fileFor(stored).path;
    if (stored.type == ContentType.image) {
      setState(() => _resolvedPath = path);
      return;
    }
    if (FileStore.extensionOf(stored.name) == 'mp3') _audioName = stored.name;
    final controller = await _pool.acquire(
          viewKey: widget.viewKey,
          sourceId: widget.sourceId,
          path: path,
        );
    if (!mounted) return;
    setState(() {
      _controller = controller;
      _failed = controller == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final path = _resolvedPath;
    if (path != null) {
      return Image.file(
        File(path),
        fit: BoxFit.contain,
        errorBuilder: (context, error, stack) => const Center(
          child: Text('Gambar gagal dimuat',
              style: TextStyle(fontSize: 11, color: Color(0xFFBDBDBD))),
        ),
      );
    }

    final controller = _controller;
    if (controller == null) {
      return Center(
        child: Text(
          _failed ? 'Berkas tidak bisa diputar' : 'Memuat…',
          style: const TextStyle(fontSize: 11, color: Color(0xFFBDBDBD)),
        ),
      );
    }

    final video = Video(
      controller: controller,
      fit: BoxFit.contain,
      controls: null,
      wakelock: false,
    );
    final audio = _audioName;
    if (audio == null) return video;
    // Player tetap dirender (tertutup penanda) agar audio tetap diputar.
    return Stack(
      fit: StackFit.expand,
      children: [
        video,
        Container(
          color: const Color(0xFF151515),
          alignment: Alignment.center,
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(LucideIcons.music, size: 28, color: Color(0xFFBDBDBD)),
              const SizedBox(height: 4),
              Text(audio,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12)),
              const Text('Audio diputar',
                  style: TextStyle(fontSize: 10, color: Color(0xFFBDBDBD))),
            ],
          ),
        ),
      ],
    );
  }
}
