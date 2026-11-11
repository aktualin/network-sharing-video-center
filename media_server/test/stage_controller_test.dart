import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/stage/layout.dart';
import 'package:media_server/features/stage/stage_controller.dart';
import 'package:media_server/features/stage/stage_state.dart';

void main() {
  late ProviderContainer container;
  late StageController stage;

  setUp(() {
    container = ProviderContainer();
    stage = container.read(stageControllerProvider.notifier);
  });

  tearDown(() => container.dispose());

  test('layout bawaan punya jumlah slot yang sesuai', () {
    expect(builtInLayouts['single']!.slotCount, 1);
    expect(builtInLayouts['side_by_side']!.slotCount, 2);
    expect(builtInLayouts['grid2x2']!.slotCount, 4);
    expect(builtInLayouts['grid3x3']!.slotCount, 9);
    expect(builtInLayouts['pip1']!.slotCount, 2);
    expect(builtInLayouts['pip3']!.slotCount, 4);
    expect(builtInLayouts['spotlight_filmstrip']!.slotCount, 5);
  });

  group('autoShowSources (auto-show saat HP share)', () {
    test('autoLayoutFor memilih layout sesuai jumlah sumber', () {
      expect(StageController.autoLayoutFor(0), 'single');
      expect(StageController.autoLayoutFor(1), 'single');
      expect(StageController.autoLayoutFor(2), 'side_by_side');
      expect(StageController.autoLayoutFor(3), 'grid2x2');
      expect(StageController.autoLayoutFor(4), 'grid2x2');
      expect(StageController.autoLayoutFor(5), 'grid3x3');
      expect(StageController.autoLayoutFor(9), 'grid3x3');
    });

    test('1 sumber → single, langsung di Program slot 0', () {
      stage.autoShowSources(['devA:s1']);
      final program = container.read(stageControllerProvider).program;
      expect(program.layoutId, 'single');
      expect(program.slots.first.sourceId, 'devA:s1');
    });

    test('2 sumber → side_by_side, keduanya di Program', () {
      stage.autoShowSources(['devA:s1', 'devB:s1']);
      final program = container.read(stageControllerProvider).program;
      expect(program.layoutId, 'side_by_side');
      expect(program.slots[0].sourceId, 'devA:s1');
      expect(program.slots[1].sourceId, 'devB:s1');
    });

    test('3 sumber → grid2x2 dengan slot ke-4 kosong', () {
      stage.autoShowSources(['devA:s1', 'devB:s1', 'devC:s1']);
      final program = container.read(stageControllerProvider).program;
      expect(program.layoutId, 'grid2x2');
      expect(program.slots[0].sourceId, 'devA:s1');
      expect(program.slots[2].sourceId, 'devC:s1');
      expect(program.slots[3].sourceId, isNull);
    });

    test('sumber berkurang → layout menyusut (grid2x2 → single)', () {
      stage.autoShowSources(['devA:s1', 'devB:s1', 'devC:s1']);
      expect(
        container.read(stageControllerProvider).program.layoutId,
        'grid2x2',
      );
      stage.autoShowSources(['devA:s1']);
      final program = container.read(stageControllerProvider).program;
      expect(program.layoutId, 'single');
      expect(program.slots.first.sourceId, 'devA:s1');
    });
  });

  test('setLayout mempertahankan slot yang indeksnya sama', () {
    stage.setLayout(StageBusId.preview, 'side_by_side');
    stage.assignSlot(StageBusId.preview, 0, 'dev1:s1');
    stage.assignSlot(StageBusId.preview, 1, 'dev2:s1');

    stage.setLayout(StageBusId.preview, 'grid2x2');
    final bus = container.read(stageControllerProvider).preview;
    expect(bus.slots.length, 4);
    expect(bus.slots[0].sourceId, 'dev1:s1');
    expect(bus.slots[1].sourceId, 'dev2:s1');
    expect(bus.slots[2].sourceId, isNull);
  });

  test('assignSlot dan clearSlot bekerja', () {
    stage.setLayout(StageBusId.preview, 'grid2x2');
    stage.assignSlot(StageBusId.preview, 2, 'dev1:s1');
    expect(
      container.read(stageControllerProvider).preview.slots[2].sourceId,
      'dev1:s1',
    );
    stage.clearSlot(StageBusId.preview, 2);
    expect(
      container.read(stageControllerProvider).preview.slots[2].sourceId,
      isNull,
    );
  });

  test('swapSlots menukar isi dua slot', () {
    stage.setLayout(StageBusId.preview, 'side_by_side');
    stage.assignSlot(StageBusId.preview, 0, 'a:1');
    stage.assignSlot(StageBusId.preview, 1, 'b:1');
    stage.swapSlots(StageBusId.preview, 0, 1);
    final bus = container.read(stageControllerProvider).preview;
    expect(bus.slots[0].sourceId, 'b:1');
    expect(bus.slots[1].sourceId, 'a:1');
  });

  test('TAKE menyalin preview ke program tanpa mengubah preview', () {
    stage.setLayout(StageBusId.preview, 'side_by_side');
    stage.assignSlot(StageBusId.preview, 0, 'a:1');
    stage.assignSlot(StageBusId.preview, 1, 'b:1');

    stage.take();

    final state = container.read(stageControllerProvider);
    expect(state.program.slots[0].sourceId, 'a:1');
    expect(state.program.slots[1].sourceId, 'b:1');
    expect(state.program.layoutId, 'side_by_side');
    expect(state.preview.slots[0].sourceId, 'a:1');
  });

  test('showSingleNow mengganti program dengan satu slot', () {
    stage.setLayout(StageBusId.program, 'grid2x2');
    stage.assignSlot(StageBusId.program, 0, 'a:1');
    stage.showSingleNow('b:1');
    final program = container.read(stageControllerProvider).program;
    expect(program.layoutId, 'single');
    expect(program.slots.length, 1);
    expect(program.slots[0].sourceId, 'b:1');
  });

  test('showAdditive menaruh sumber baru di slot pertama tanpa menendang yang lama', () {
    stage.assignSlot(StageBusId.program, 0, 'a:1');
    stage.showAdditive('file:abc');
    final program = container.read(stageControllerProvider).program;
    // Sumber lama masih ada, sumber baru di depan.
    expect(program.sourceIds, ['file:abc', 'a:1']);
    // Layout menyesuaikan jumlah sumber (2 → side_by_side).
    expect(program.layoutId, 'side_by_side');
  });

  test('showAdditive dengan program kosong memakai layout single', () {
    stage.showAdditive('file:abc');
    final program = container.read(stageControllerProvider).program;
    expect(program.layoutId, 'single');
    expect(program.slots[0].sourceId, 'file:abc');
  });

  test('showAdditive idempoten untuk sumber yang sama', () {
    stage.showAdditive('file:abc');
    stage.showAdditive('file:abc');
    final program = container.read(stageControllerProvider).program;
    expect(program.sourceIds, ['file:abc']);
  });

  test('sendToPreview mengisi slot kosong pertama', () {
    stage.setLayout(StageBusId.preview, 'grid2x2');
    stage.assignSlot(StageBusId.preview, 0, 'a:1');
    stage.sendToPreview('b:1');
    expect(
      container.read(stageControllerProvider).preview.slots[1].sourceId,
      'b:1',
    );
  });

  test('sendToPreview menimpa slot 0 bila preview penuh', () {
    stage.setLayout(StageBusId.preview, 'side_by_side');
    stage.assignSlot(StageBusId.preview, 0, 'a:1');
    stage.assignSlot(StageBusId.preview, 1, 'b:1');
    stage.sendToPreview('c:1');
    final bus = container.read(stageControllerProvider).preview;
    expect(bus.slots[0].sourceId, 'c:1');
    expect(bus.slots[1].sourceId, 'b:1');
  });

  test('sumber hilang diKosongkan setelah grace period', () {
    stage.setLayout(StageBusId.preview, 'side_by_side');
    stage.assignSlot(StageBusId.preview, 0, 'a:1');
    stage.onSourceLost('a:1', now: DateTime(2026, 1, 1, 12));
    expect(container.read(stageControllerProvider).isLost('a:1'), isTrue);

    stage.tick(now: DateTime(2026, 1, 1, 12, 0, 5));
    expect(
      container.read(stageControllerProvider).preview.slots[0].sourceId,
      'a:1',
    );

    stage.tick(now: DateTime(2026, 1, 1, 12, 0, 20));
    expect(
      container.read(stageControllerProvider).preview.slots[0].sourceId,
      isNull,
    );
  });

  test('sumber yang kembali menghapus flag hilang', () {
    stage.onSourceLost('a:1');
    stage.onSourceRestored('a:1');
    expect(container.read(stageControllerProvider).isLost('a:1'), isFalse);
  });

  test('autoFill mengisi slot kosong program saat sumber baru masuk', () {
    stage.setAutoFill(true);
    stage.setLayout(StageBusId.program, 'grid2x2');
    stage.onSourceAdded('new:1');
    expect(
      container.read(stageControllerProvider).program.slots[0].sourceId,
      'new:1',
    );
  });

  test('autoFill mati tidak mengisi slot', () {
    stage.setLayout(StageBusId.program, 'grid2x2');
    stage.onSourceAdded('new:1');
    expect(
      container.read(stageControllerProvider).program.slots[0].sourceId,
      isNull,
    );
  });

  test('slot yang hilang dipulihkan ke slot yang sama setelah reconnect', () {
    // Skenario: HP putus → sumber hilang → grace habis → slot kosong;
    // HP reconnect dengan streamId baru → sumber baru masuk ke slot kosong pertama.
    stage.setLayout(StageBusId.program, 'side_by_side');
    stage.assignSlot(StageBusId.program, 0, 'dev1:s1');
    stage.assignSlot(StageBusId.program, 1, 'dev2:s1');

    stage.onSourceLost('dev1:s1', now: DateTime(2026, 1, 1, 12));
    stage.tick(now: DateTime(2026, 1, 1, 12, 0, 30));
    var program = container.read(stageControllerProvider).program;
    expect(program.slots[0].sourceId, isNull);
    expect(program.slots[1].sourceId, 'dev2:s1');

    // Reconnect: stream id baru untuk device yang sama.
    stage.onSourceAdded('dev1:s9');
    stage.assignSlot(StageBusId.program, 0, 'dev1:s9');
    program = container.read(stageControllerProvider).program;
    expect(program.slots[0].sourceId, 'dev1:s9');
    expect(program.slots[1].sourceId, 'dev2:s1');
  });

  test('state bisa diserialisasi dan dipulihkan', () {
    stage.setLayout(StageBusId.program, 'grid2x2');
    stage.assignSlot(StageBusId.program, 1, 'dev1:s1');
    final json = container.read(stageControllerProvider).toJson();

    final restored = StageState.fromJson(json);
    expect(restored.program.layoutId, 'grid2x2');
    expect(restored.program.slots.length, 4);
    expect(restored.program.slots[1].sourceId, 'dev1:s1');
  });
}
