import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/stage/stage_state.dart';
import 'package:media_server/features/stage/stage_sync.dart';
import 'package:media_server/core/protocol/protocol.dart';

void main() {
  StageState stateWith({
    List<String?> preview = const [],
    List<String?> program = const [],
    String layoutId = 'single',
  }) {
    List<Slot> mk(List<String?> srcs) => [
          for (var i = 0; i < srcs.length; i++)
            Slot(index: i, sourceId: srcs[i]),
        ];
    return StageState(
      preview: StageBus(layoutId: layoutId, slots: mk(preview)),
      program: StageBus(layoutId: layoutId, slots: mk(program)),
    );
  }

  test('perangkat tanpa slot → standby', () {
    final info = computeDeviceStage(stateWith(), 'devA');
    expect(info.status, StageStatus.standby);
    expect(info.programSlots, isEmpty);
    expect(info.previewSlots, isEmpty);
  });

  test('hanya di preview → status preview', () {
    final info = computeDeviceStage(
      stateWith(preview: ['devA:s1']),
      'devA',
    );
    expect(info.status, StageStatus.preview);
    expect(info.previewSlots.single['sourceId'], 'devA:s1');
    expect(info.previewSlots.single['deviceId'], 'devA');
    expect(info.previewSlots.single['index'], 0);
  });

  test('di program → on_air walau juga di preview', () {
    final info = computeDeviceStage(
      stateWith(preview: ['devA:s1'], program: ['devA:s1']),
      'devA',
    );
    expect(info.status, StageStatus.onAir);
  });

  test('slot milik perangkat lain tidak dihitung', () {
    final info = computeDeviceStage(
      stateWith(preview: ['devB:s1'], program: ['devB:s1']),
      'devA',
    );
    expect(info.status, StageStatus.standby);
  });

  test('sumber file/YouTube tidak terhitung sebagai perangkat', () {
    final info = computeDeviceStage(
      stateWith(program: ['file:abc', 'yt:xyz']),
      'devA',
    );
    expect(info.status, StageStatus.standby);
  });

  test('beberapa slot milik satu perangkat tetap satu status', () {
    final info = computeDeviceStage(
      stateWith(program: ['devA:s1', 'devA:s2']),
      'devA',
    );
    expect(info.status, StageStatus.onAir);
    expect(info.programSlots.length, 2);
  });
}
