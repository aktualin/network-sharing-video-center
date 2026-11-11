import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import 'layout.dart';
import 'scene.dart';
import 'stage_state.dart';

/// Bus mana yangdipakai sebuah aksi.
enum StageBusId { preview, program }

/// Pemilik tunggal state stage. Semua aksi murni (tanpa I/O).
class StageController extends Notifier<StageState> {
  @override
  StageState build() {
    ref.keepAlive();
    return StageState(
      preview: StageBus(slots: emptySlotsFor(defaultLayoutId)),
      program: StageBus(slots: emptySlotsFor(defaultLayoutId)),
    );
  }

  // -------------------------------------------------------------------------
  // Helper internal
  // -------------------------------------------------------------------------

  StageBus _bus(StageState s, StageBusId id) =>
      id == StageBusId.preview ? s.preview : s.program;

  StageState _withBus(StageState s, StageBusId id, StageBus bus) =>
      id == StageBusId.preview
      ? s.copyWith(preview: bus)
      : s.copyWith(program: bus);

  List<Slot> _resize(List<Slot> slots, int count) {
    if (slots.length == count) return slots;
    if (slots.length > count) return slots.take(count).toList();
    return [
      ...slots,
      for (var i = slots.length; i < count; i++) Slot(index: i),
    ];
  }

  // -------------------------------------------------------------------------
  // Aksi layout & slot
  // -------------------------------------------------------------------------

  /// Ganti layout; slot yang masih ada indeksnya dipertahankan.
  void setLayout(StageBusId id, String layoutId) {
    final layout = layoutById(layoutId);
    if (layout == null) return;
    final bus = _bus(state, id);
    final slots = _resize(bus.slots, layout.slotCount);
    state = _withBus(state, id, bus.copyWith(layoutId: layoutId, slots: slots));
  }

  /// Isi / kosongkan slot.
  void assignSlot(StageBusId id, int index, String? sourceId) {
    final bus = _bus(state, id);
    if (index < 0 || index >= bus.slots.length) return;
    final slots = [...bus.slots];
    final current = slots[index];
    slots[index] = sourceId == null
        ? current.copyWith(clearSource: true)
        : current.copyWith(sourceId: sourceId);
    state = _withBus(state, id, bus.copyWith(slots: slots));
  }

  void clearSlot(StageBusId id, int index) => assignSlot(id, index, null);

  /// Tukar isi dua slot.
  void swapSlots(StageBusId id, int a, int b) {
    final bus = _bus(state, id);
    if (a < 0 || b < 0 || a >= bus.slots.length || b >= bus.slots.length) {
      return;
    }
    final slots = [...bus.slots];
    final tmp = slots[a];
    slots[a] = slots[b].copyWith(index: a);
    slots[b] = tmp.copyWith(index: b);
    state = _withBus(state, id, bus.copyWith(slots: slots));
  }

  void setSlotFit(StageBusId id, int index, SlotFit fit) {
    final bus = _bus(state, id);
    if (index < 0 || index >= bus.slots.length) return;
    final slots = [...bus.slots];
    slots[index] = slots[index].copyWith(fit: fit);
    state = _withBus(state, id, bus.copyWith(slots: slots));
  }

  void setSlotMuted(StageBusId id, int index, bool muted) {
    final bus = _bus(state, id);
    if (index < 0 || index >= bus.slots.length) return;
    final slots = [...bus.slots];
    slots[index] = slots[index].copyWith(muted: muted);
    state = _withBus(state, id, bus.copyWith(slots: slots));
  }

  void setSlotLabel(StageBusId id, int index, String? label) {
    final bus = _bus(state, id);
    if (index < 0 || index >= bus.slots.length) return;
    final slots = [...bus.slots];
    slots[index] = slots[index].copyWith(label: label);
    state = _withBus(state, id, bus.copyWith(slots: slots));
  }

  // -------------------------------------------------------------------------
  // Aksi program
  // -------------------------------------------------------------------------

  /// Pindahkan Preview ke Program (cut atau fade).
  void take() {
    final preview = state.preview;
    state = state.copyWith(
      program: StageBus(
        layoutId: preview.layoutId,
        slots: preview.slots
            .map(
              (s) => Slot(
                index: s.index,
                sourceId: s.sourceId,
                fit: s.fit,
                muted: s.muted,
                showLabel: s.showLabel,
                label: s.label,
              ),
            )
            .toList(),
      ),
    );
  }

  /// Tampilkan satu sumber langsung di Program (single).
  void showSingleNow(String sourceId) {
    state = state.copyWith(
      program: StageBus(
        layoutId: 'single',
        slots: [Slot(index: 0, sourceId: sourceId)],
      ),
    );
  }

  /// Tampilkan sumber **tanpa menendang** sumber yang sudah di Program.
  ///
  /// Dipakai untuk berkas/YouTube/Web: kalau operator sedang menyiarkan
  /// kamera HP dan ada berkas yang diupload, sumber lama harus tetap tampil.
  /// Sumber baru ditaruh di slot pertama, sumber lama menyusul, dan layout
  /// dipilih otomatis sesuai jumlah sumber.
  void showAdditive(String sourceId) {
    final existing = state.program.sourceIds
        .where((id) => id != sourceId)
        .toList();
    final ids = [sourceId, ...existing];
    final layoutId = autoLayoutFor(ids.length);
    final layout = layoutById(layoutId) ?? builtInLayouts[defaultLayoutId]!;
    final slots = <Slot>[
      for (var i = 0; i < layout.slotCount; i++)
        Slot(index: i, sourceId: i < ids.length ? ids[i] : null),
    ];
    state = _withBus(
      state,
      StageBusId.program,
      state.program.copyWith(layoutId: layoutId, slots: slots),
    );
  }

  /// Isi slot kosong pertama di Preview (atau slot 0 bila penuh).
  void sendToPreview(String sourceId) {
    final bus = state.preview;
    final empty = bus.firstEmptyIndex();
    if (empty == null) {
      assignSlot(StageBusId.preview, 0, sourceId);
      return;
    }
    assignSlot(StageBusId.preview, empty, sourceId);
  }

  void setTransition(Transition transition) {
    state = state.copyWith(transition: transition);
  }

  void setAutoFill(bool value) => state = state.copyWith(autoFill: value);

  void setLostGraceSec(int value) =>
      state = state.copyWith(lostGraceSec: value);

  // -------------------------------------------------------------------------
  // Keadian sumber
  // -------------------------------------------------------------------------

  /// Sinyal sumber hilang: slot tetap menampilkan placeholder.
  void onSourceLost(String sourceId, {DateTime? now}) {
    final lost = {...state.lostSince};
    lost[sourceId] = now ?? DateTime.now();
    state = state.copyWith(lostSince: lost);
  }

  void onSourceRestored(String sourceId) {
    if (!state.lostSince.containsKey(sourceId)) return;
    final lost = {...state.lostSince}..remove(sourceId);
    state = state.copyWith(lostSince: lost);
  }

  /// Kosongkan slot sumber yang hilang lebih lama dari grace period.
  void tick({DateTime? now}) {
    final at = now ?? DateTime.now();
    final grace = state.lostGraceSec;
    final expired = state.lostSince.entries
        .where((e) => at.difference(e.value).inSeconds > grace)
        .map((e) => e.key)
        .toSet();
    if (expired.isEmpty) return;

    var next = state;
    for (final id in [StageBusId.preview, StageBusId.program]) {
      final bus = _bus(next, id);
      final slots = bus.slots
          .map(
            (s) => (s.sourceId != null && expired.contains(s.sourceId))
                ? s.copyWith(clearSource: true)
                : s,
          )
          .toList();
      next = _withBus(next, id, bus.copyWith(slots: slots));
    }
    state = next;
  }

  /// Sumber baru masuk; bila autoFill, isi slot kosong pertama di Program.
  void onSourceAdded(String sourceId) {
    if (!state.autoFill) return;
    final bus = state.program;
    final empty = bus.firstEmptyIndex();
    if (empty == null) return;
    assignSlot(StageBusId.program, empty, sourceId);
  }

  /// Auto-show: tampilkan SEMUA sumber live langsung di Program dengan layout
  /// otomatis sesuai jumlah (tanpa operator menekan apa pun). Dipakai agar HP
  /// yang mulai share langsung muncul di layar PC.
  ///
  /// 1 sumber → single, 2 → side_by_side, 3–4 → grid2x2, 5+ → grid3x3.
  void autoShowSources(List<String> sourceIds) {
    final ids = sourceIds.toList();
    final layoutId = autoLayoutFor(ids.length);
    final layout = layoutById(layoutId) ?? builtInLayouts[defaultLayoutId]!;
    final slots = <Slot>[
      for (var i = 0; i < layout.slotCount; i++)
        Slot(index: i, sourceId: i < ids.length ? ids[i] : null),
    ];
    state = _withBus(
      state,
      StageBusId.program,
      state.program.copyWith(layoutId: layoutId, slots: slots),
    );
  }

  /// Layout otomatis berdasarkan jumlah sumber.
  static String autoLayoutFor(int count) {
    if (count <= 1) return 'single';
    if (count == 2) return 'side_by_side';
    if (count <= 4) return 'grid2x2';
    return 'grid3x3';
  }

  /// Pulihkan seluruh state (dari file atau snapshot).
  void replace(StageState next) => state = next;

  /// Ganti rujukan sumber lama ke sumber baru (mis. HP reconnect dengan
  /// streamId baru): slot tetap menunjuk perangkat yang sama.
  void remapSource(String oldSourceId, String newSourceId) {
    state = state.copyWith(
      preview: _remap(state.preview, oldSourceId, newSourceId),
      program: _remap(state.program, oldSourceId, newSourceId),
    );
  }

  StageBus _remap(StageBus bus, String oldSourceId, String newSourceId) {
    var changed = false;
    final slots = bus.slots.map((s) {
      if (s.sourceId == oldSourceId) {
        changed = true;
        return s.copyWith(sourceId: newSourceId);
      }
      return s;
    }).toList();
    return changed ? bus.copyWith(slots: slots) : bus;
  }

  /// Pulihkan scene ke sebuah bus.
  ///
  /// [resolver] mencari sourceId untuk `deviceId` (+ `kind` opsional); null
  /// berarti perangkat tidak sedang berbagi, jadi slot dibiarkan kosong.
  void recallScene(
    Scene scene,
    StageBusId target,
    String? Function(String deviceId, StreamKind? kind) resolver,
  ) {
    final layout = layoutById(scene.layoutId);
    if (layout == null) return;
    final bus = _bus(state, target);
    final slots = _resize(bus.slots, layout.slotCount);
    final next = [for (final slot in slots) slot.copyWith(clearSource: true)];
    for (final sceneSlot in scene.slots) {
      if (sceneSlot.index < 0 || sceneSlot.index >= next.length) continue;
      var sourceId = sceneSlot.sourceId;
      if (sourceId == null && sceneSlot.deviceId != null) {
        sourceId = resolver(sceneSlot.deviceId!, sceneSlot.kind);
      }
      next[sceneSlot.index] = next[sceneSlot.index].copyWith(
        sourceId: sourceId,
        clearSource: sourceId == null,
      );
    }
    state = _withBus(
      state,
      target,
      bus.copyWith(layoutId: scene.layoutId, slots: next),
    );
  }
}

final stageControllerProvider = NotifierProvider<StageController, StageState>(
  StageController.new,
);

/// SourceId → deviceId (untuk status on-air per perangkat).
String? deviceIdOfSource(String sourceId) => SourceId.deviceOf(sourceId);
