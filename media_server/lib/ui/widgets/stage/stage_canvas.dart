import 'package:fluent_ui/fluent_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/protocol/protocol.dart';
import '../../../features/content/content_registry.dart';
import '../../../features/stage/layout.dart';
import '../../../features/stage/stage_state.dart';
import '../../../features/webrtc/live_view.dart';
import '../../theme/app_theme.dart';
import 'file_slot_view.dart';
import 'web_slot_view.dart';
import 'youtube_slot_view.dart';

/// Kanvas stage: menggambar slot-slot sebuah [StageBus] memakai rect relatif
/// dari layout (0..1 terhadap ukuran kanvas). Lihat docs/08-stage-design.md.
class StageCanvas extends StatelessWidget {
  const StageCanvas({
    super.key,
    required this.bus,
    required this.viewKey,
    this.isProgram = false,
    this.showLabels = true,
    this.showBorder = true,
    this.onSlotTap,
    this.onSlotDrop,
  });

  final StageBus bus;

  /// Prefix unik per tampilan, dipakai sebagai `viewKey` renderer pool.
  final String viewKey;
  final bool isProgram;
  final bool showLabels;

  /// Output fullscreen tidak memakai border (bersih untuk TV).
  final bool showBorder;

  final void Function(int index)? onSlotTap;

  /// Dipanggil saat sumber di-drop ke slot (hanya Preview).
  final void Function(int index, String sourceId)? onSlotDrop;

  @override
  Widget build(BuildContext context) {
    final layout = layoutById(bus.layoutId) ?? builtInLayouts[defaultLayoutId]!;
    final rects = layout.slots.indexed.toList()
      ..sort((a, b) => a.$2.z.compareTo(b.$2.z));

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFF101010),
            borderRadius: BorderRadius.circular(layout.cornerRadius),
            border: showBorder
                ? Border.all(
                    color: isProgram ? AppColors.onAir : AppColors.border,
                    width: isProgram ? 2 : 1,
                  )
                : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(layout.cornerRadius),
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final (index, rect) in rects)
                  Positioned(
                    left: rect.x * size.width,
                    top: rect.y * size.height,
                    width: rect.w * size.width,
                    height: rect.h * size.height,
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: SlotView(
                        slot: index < bus.slots.length ? bus.slots[index] : null,
                        viewKey: '$viewKey:$index',
                        isProgram: isProgram,
                        showLabels: showLabels,
                        onTap: onSlotTap == null ? null : () => onSlotTap!(index),
                        onDrop: onSlotDrop == null
                            ? null
                            : (sourceId) => onSlotDrop!(index, sourceId),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Isi satu slot: live stream, file, gambar, YouTube, atau placeholder.
class SlotView extends ConsumerWidget {
  const SlotView({
    super.key,
    required this.slot,
    required this.viewKey,
    this.isProgram = false,
    this.showLabels = true,
    this.onTap,
    this.onDrop,
  });

  final Slot? slot;
  final String viewKey;
  final bool isProgram;
  final bool showLabels;
  final VoidCallback? onTap;
  final void Function(String sourceId)? onDrop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = slot;
    if (s == null || s.sourceId == null) {
      return _dragTarget(child: _frame(child: const _Placeholder.empty()));
    }

    final sourceId = s.sourceId!;
    return _dragTarget(
      child: GestureDetector(
        onTap: onTap,
        child: _frame(
          label: showLabels ? s.label : null,
          child: _content(ref, sourceId, s),
        ),
      ),
    );
  }

  Widget _dragTarget({required Widget child}) {
    if (onDrop == null) return child;
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => SourceId.isLive(details.data) ||
          SourceId.isFile(details.data) ||
          SourceId.isYoutube(details.data) ||
          SourceId.isWeb(details.data),
      onAcceptWithDetails: (details) => onDrop!(details.data),
      builder: (context, candidate, rejected) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.chip),
            border: Border.all(
              color: candidate.isEmpty ? AppColors.border : AppColors.preview,
              width: candidate.isEmpty ? 1 : 2,
            ),
          ),
          child: child,
        );
      },
    );
  }

  Widget _content(WidgetRef ref, String sourceId, Slot s) {
    if (SourceId.isLive(sourceId)) {
      final objectFit = s.fit == SlotFit.cover
          ? RTCVideoViewObjectFit.RTCVideoViewObjectFitCover
          : RTCVideoViewObjectFit.RTCVideoViewObjectFitContain;
      return PooledLiveView(
        key: ValueKey('live-$sourceId'),
        sourceId: sourceId,
        viewKey: viewKey,
        objectFit: objectFit,
      );
    }

    final content = ref.watch(contentRegistryProvider)[sourceId];
    final title = content?.title ?? sourceId;
    if (SourceId.isYoutube(sourceId)) {
      // B9.4: pemutar YouTube resmi (IFrame API) di webview.
      return YoutubeSlotView(sourceId: sourceId, viewKey: viewKey, title: title);
    }
    if (SourceId.isWeb(sourceId)) {
      // Halaman web sembarang: webview loadUrl.
      return WebSlotView(sourceId: sourceId, viewKey: viewKey, title: title);
    }
    // B9.3: berkas diputar dengan media_kit (gambar ditampilkan langsung).
    return FileSlotView(sourceId: sourceId, viewKey: viewKey);
  }

  Widget _frame({required Widget child, String? label}) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF151515),
        borderRadius: BorderRadius.circular(AppRadius.chip),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          if (label != null && label.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                color: Colors.black.withValues(alpha: 0.55),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: AppColors.text),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Slot kosong.
class _Placeholder extends StatelessWidget {
  const _Placeholder.empty();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF151515),
      alignment: Alignment.center,
      child: const Icon(LucideIcons.plus, size: 22, color: AppColors.textSecondary),
    );
  }
}
