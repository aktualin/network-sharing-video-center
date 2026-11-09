import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/content/content_registry.dart';
import '../../features/devices/device_registry.dart';
import '../../features/stage/stage_actions.dart';
import '../../features/webrtc/live_view.dart';
import '../theme/app_theme.dart';
import '../widgets/widgets.dart';

enum _ContentFilter { all, live, file, youtube }

class ContentPage extends ConsumerStatefulWidget {
  const ContentPage({super.key});

  @override
  ConsumerState<ContentPage> createState() => _ContentPageState();
}

class _ContentPageState extends ConsumerState<ContentPage> {
  _ContentFilter _filter = _ContentFilter.all;

  /// Maksimal preview live yang dirender bersamaan (B6.2).
  static const maxLivePreviews = 6;

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(contentRegistryProvider).values.toList();
    final items = all.where(_matches).toList()
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));

    final livePreviews = items.where((c) => c.isLive).take(maxLivePreviews).toList();

    return ScaffoldPage(
      header: PageHeader(
        title: Text('Konten (${items.length})'),
      ),
      padding: const EdgeInsets.fromLTRB(AppSpacing.xl, 0, AppSpacing.xl, AppSpacing.xl),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _FilterBar(
            current: _filter,
            onChanged: (f) => setState(() => _filter = f),
          ),
          const SizedBox(height: AppSpacing.l),
          Expanded(
            child: items.isEmpty
                ? const EmptyState(
                    icon: FluentIcons.photo_video_media,
                    title: 'Belum ada konten',
                    message: 'Bagikan layar/kamera dari HP, kirim file, atau buka YouTube.',
                  )
                : GridView.builder(
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 320,
                      mainAxisExtent: 240,
                      crossAxisSpacing: AppSpacing.l,
                      mainAxisSpacing: AppSpacing.l,
                    ),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final withPreview =
                          item.isLive && livePreviews.any((p) => p.id == item.id);
                      return _ContentCard(
                        content: item,
                        showPreview: withPreview,
                        actions: ref.watch(contentStageActionsProvider),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  bool _matches(SharedContent c) {
    switch (_filter) {
      case _ContentFilter.all:
        return true;
      case _ContentFilter.live:
        return c.isLive;
      case _ContentFilter.file:
        return c.type == ContentType.file || c.type == ContentType.image;
      case _ContentFilter.youtube:
        return c.type == ContentType.youtube;
    }
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.current, required this.onChanged});

  final _ContentFilter current;
  final ValueChanged<_ContentFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final f in _ContentFilter.values)
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.s),
            child: Button(
              onPressed: () => onChanged(f),
              child: Text(_label(f)),
            ),
          ),
      ],
    );
  }

  String _label(_ContentFilter f) {
    switch (f) {
      case _ContentFilter.all:
        return 'Semua';
      case _ContentFilter.live:
        return 'Live';
      case _ContentFilter.file:
        return 'File';
      case _ContentFilter.youtube:
        return 'YouTube';
    }
  }
}

class _ContentCard extends ConsumerWidget {
  const _ContentCard({
    required this.content,
    required this.showPreview,
    required this.actions,
  });

  final SharedContent content;
  final bool showPreview;
  final ContentStageActions actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(deviceRegistryProvider);
    final device = content.deviceId == null ? null : devices[content.deviceId];
    final onAir = content.isLive && device?.stageStatus == StageStatus.onAir;

    return HoverCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _Thumbnail(content: content, showPreview: showPreview),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (content.isLive) ...[
                      const LiveBadge(),
                      const SizedBox(width: AppSpacing.s),
                    ],
                    if (onAir) ...[
                      OnAirBadge(device?.stageStatus ?? StageStatus.standby),
                      const SizedBox(width: AppSpacing.s),
                    ],
                    Expanded(
                      child: Text(
                        content.title,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  _subtitle(),
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
                if (content.isLive) ...[
                  const SizedBox(height: AppSpacing.s),
                  Wrap(
                    spacing: AppSpacing.xs,
                    children: [
                      _MiniButton(
                        label: 'Program',
                        icon: FluentIcons.play,
                        onPressed: () => actions.showInProgram(content.id),
                      ),
                      _MiniButton(
                        label: 'Preview',
                        icon: FluentIcons.eye_shadow,
                        onPressed: () => actions.sendToPreview(content.id),
                      ),
                      _MiniButton(
                        label: 'Hentikan',
                        icon: FluentIcons.stop,
                        onPressed: () => actions.stopSource(content.id),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _subtitle() {
    if (content.isLive) {
      final dur = DateTime.now().difference(content.startedAt);
      final m = dur.inMinutes.toString().padLeft(2, '0');
      final s = (dur.inSeconds % 60).toString().padLeft(2, '0');
      return '$content.type · $m:$s';
    }
    if (content.type == ContentType.youtube) return 'YouTube';
    return '${content.type}${content.size != null ? ' · ${content.size! ~/ 1024} KB' : ''}';
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.content, required this.showPreview});

  final SharedContent content;
  final bool showPreview;

  @override
  Widget build(BuildContext context) {
    if (content.isLive && showPreview) {
      return ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.card)),
        child: PooledLiveView(
          sourceId: content.id,
          viewKey: 'content:${content.id}',
        ),
      );
    }
    if (content.type == ContentType.youtube && content.thumbnailUrl != null) {
      return ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.card)),
        child: Image.network(
          content.thumbnailUrl!,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const _ThumbFallback(icon: FluentIcons.video),
        ),
      );
    }
    return _ThumbFallback(
      icon: content.isLive ? FluentIcons.record2 : FluentIcons.document,
    );
  }
}

class _ThumbFallback extends StatelessWidget {
  const _ThumbFallback({required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.bg,
      alignment: Alignment.center,
      child: Icon(icon, size: 32, color: AppColors.textSecondary),
    );
  }
}

class _MiniButton extends StatelessWidget {
  const _MiniButton({required this.label, required this.icon, required this.onPressed});

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Button(
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(fontSize: 11)),
        ],
      ),
    );
  }
}
