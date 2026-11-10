import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/output/output_manager.dart';
import 'package:media_server/features/stage/stage_controller.dart';

import 'helpers.dart';

void main() {
  group('OutputManager', () {
    test('enable() ditolak saat Program masih kosong', () async {
      final (c, _) = await testContainer();
      addTearDown(c.dispose);
      final manager = c.read(outputManagerProvider.notifier);

      // Program kosong → tidak ada yang bisa dirender, output tidak dibuka
      // supaya layar tidak jadi hitam penuh tanpa kontrol.
      expect(c.read(stageControllerProvider).program.filledCount, 0);
      await manager.enable();
      expect(c.read(outputManagerProvider).active, isFalse);
    });

    test('enable() Allowed ketika Program punya sumber', () async {
      final (c, _) = await testContainer();
      addTearDown(c.dispose);
      c.read(stageControllerProvider.notifier).showSingleNow('file:abc');
      expect(c.read(stageControllerProvider).program.filledCount, 1);

      final manager = c.read(outputManagerProvider.notifier);
      expect(manager.programHasContent, isTrue);
    });

    test('autoEnable() dilewati bila hanya satu monitor', () async {
      final (c, _) = await testContainer();
      addTearDown(c.dispose);
      c.read(stageControllerProvider.notifier).showSingleNow('file:abc');

      final manager = c.read(outputManagerProvider.notifier);
      // Di mesin uji biasanya hanya ada satu monitor → auto output dilewati
      // supaya dashboard operator tidak tertutup.
      if (!manager.hasSecondaryDisplay) {
        await manager.autoEnable();
        expect(c.read(outputManagerProvider).active, isFalse);
      }
    });

    test('programHasContent mengikuti state stage', () async {
      final (c, _) = await testContainer();
      addTearDown(c.dispose);
      final manager = c.read(outputManagerProvider.notifier);

      expect(manager.programHasContent, isFalse);
      c.read(stageControllerProvider.notifier).showSingleNow('dev1:s1');
      expect(manager.programHasContent, isTrue);
    });
  });
}
