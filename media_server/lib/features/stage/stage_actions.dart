import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../content/content_registry.dart';
import '../webrtc/media_source.dart';
import 'stage_controller.dart';
import 'stage_state.dart';

/// Aksi stage yang dipakai halaman Konten.
abstract class ContentStageActions {
  void showInProgram(String sourceId);

  /// Tampilkan sumber **tanpa** menendang sumber lain yang sudah di Program.
  ///
  /// Dipakai untuk auto-show berkas/YouTube/Web: operator yang sedang
  /// menyiarkan kamera HP tidak boleh kehilangan tayangnya hanya karena ada
  /// berkas yang diupload.
  void showAdditive(String sourceId);

  void sendToPreview(String sourceId);
  void stopSource(String sourceId);
}

class _StageActions implements ContentStageActions {
  _StageActions(this.ref);

  final Ref ref;

  StageController get _stage => ref.read(stageControllerProvider.notifier);

  @override
  void showInProgram(String sourceId) {
    _stage.showSingleNow(sourceId);
  }

  @override
  void showAdditive(String sourceId) {
    _stage.showAdditive(sourceId);
  }

  @override
  void sendToPreview(String sourceId) {
    _stage.sendToPreview(sourceId);
  }

  @override
  void stopSource(String sourceId) {
    // Kosongkan slot yang memakai sumber ini di kedua bus.
    final state = ref.read(stageControllerProvider);
    final cleared = state.copyWith(
      preview: _clearSource(state.preview, sourceId),
      program: _clearSource(state.program, sourceId),
    );
    _stage.replace(cleared);
    ref.read(contentRegistryProvider.notifier).remove(sourceId);
    ref.read(liveSourcesProvider.notifier).remove(sourceId);
  }

  StageBus _clearSource(StageBus bus, String sourceId) {
    var changed = false;
    final slots = bus.slots.map((s) {
      if (s.sourceId == sourceId) {
        changed = true;
        return s.copyWith(clearSource: true);
      }
      return s;
    }).toList();
    return changed ? bus.copyWith(slots: slots) : bus;
  }
}

final contentStageActionsProvider = Provider<ContentStageActions>(
  (ref) => _StageActions(ref),
);

/// Daftar sumber yang bisa ditarik ke slot stage (live, file, YouTube).
class StageSourceItem {
  const StageSourceItem({
    required this.sourceId,
    required this.title,
    required this.subtitle,
    required this.type,
    required this.isLive,
  });

  final String sourceId;
  final String title;
  final String subtitle;
  final ContentType type;
  final bool isLive;
}

final stageSourceItemsProvider = Provider<List<StageSourceItem>>((ref) {
  final live = ref.watch(liveSourcesProvider);
  final content = ref.watch(contentRegistryProvider);
  final items = <StageSourceItem>[];

  for (final source in live.values) {
    items.add(
      StageSourceItem(
        sourceId: source.sourceId,
        title: source.deviceId,
        subtitle: source.kind.name,
        type: switch (source.kind) {
          StreamKind.screen => ContentType.screen,
          StreamKind.camera => ContentType.camera,
        },
        isLive: true,
      ),
    );
  }

  for (final c in content.values) {
    if (c.isLive) continue;
    items.add(
      StageSourceItem(
        sourceId: c.id,
        title: c.title,
        subtitle: c.type.name,
        type: c.type,
        isLive: false,
      ),
    );
  }

  items.sort((a, b) => a.title.compareTo(b.title));
  return items;
});
