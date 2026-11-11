import 'package:fluent_ui/fluent_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../../features/content/content_registry.dart';
import '../../../features/youtube/youtube_player_pool.dart';

/// Slot halaman web: webview memuat URL langsung (Windows). Di platform lain
/// atau saat halaman sudah tampil di slot lain, yang muncul hanya keterangan.
class WebSlotView extends ConsumerStatefulWidget {
  const WebSlotView({
    super.key,
    required this.sourceId,
    required this.viewKey,
    required this.title,
  });

  final String sourceId;
  final String viewKey;
  final String title;

  @override
  ConsumerState<WebSlotView> createState() => _WebSlotViewState();
}

class _WebSlotViewState extends ConsumerState<WebSlotView> {
  WebviewController? _controller;
  bool _loading = true;

  /// Disimpan di field: `ref` tidak boleh dipakai di `dispose()`.
  late final YoutubePlayerPool _pool;

  @override
  void initState() {
    super.initState();
    _pool = ref.read(youtubePlayerPoolProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) => _acquire());
  }

  @override
  void didUpdateWidget(covariant WebSlotView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourceId != widget.sourceId || oldWidget.viewKey != widget.viewKey) {
      // Jangan lepas webview saat widget tree dibangun: `release()` mengubah
      // state provider dan Riverpod menolak perubahan itu selama build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pool.release(oldWidget.sourceId, oldWidget.viewKey);
      });
      _controller = null;
      _loading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _acquire());
    }
  }

  @override
  void dispose() {
    _pool.release(widget.sourceId, widget.viewKey);
    super.dispose();
  }

  Future<void> _acquire() async {
    final url = ref.read(contentRegistryProvider)[widget.sourceId]?.url;
    if (url == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final controller = await ref.read(youtubePlayerPoolProvider.notifier).acquire(
          sourceId: widget.sourceId,
          url: url,
          viewKey: widget.viewKey,
        );
    if (!mounted) return;
    setState(() {
      _controller = controller;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller != null) return Webview(controller);

    final String detail;
    if (!YoutubePlayerPool.supported) {
      detail = 'Tampilan web hanya tersedia di Windows';
    } else if (_loading) {
      detail = 'Memuat…';
    } else {
      detail = 'Sedang tampil di slot lain';
    }
    return Container(
      color: const Color(0xFF151515),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(LucideIcons.globe, size: 22, color: Color(0xFFBDBDBD)),
          const SizedBox(height: 4),
          Text(widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12)),
          Text(detail,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 10, color: Color(0xFFBDBDBD))),
        ],
      ),
    );
  }
}
