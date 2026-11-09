import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/stage/stage_status.dart';
import 'package:media_remote/ui/widgets/stage_banner.dart';

Future<ProviderContainer> pumpBanner(WidgetTester tester) async {
  final container = ProviderContainer(overrides: [
    deviceIdProvider.overrideWith((ref) async => 'hp-saya'),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: const MaterialApp(home: Scaffold(body: StageBanner())),
  ));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('banner STANDBY → PREVIEW → ON AIR mengikuti stage_state', (tester) async {
    final c = await pumpBanner(tester);
    expect(find.text('STANDBY'), findsOneWidget);

    const mine = StageSlotInfo(sourceId: 'hp-saya:s1', deviceId: 'hp-saya');
    c.read(stageSnapshotProvider.notifier).apply(
        const StageSnapshot(status: StageStatus.preview, previewSlots: [mine]));
    await tester.pumpAndSettle();
    expect(find.text('PREVIEW'), findsOneWidget);

    c.read(stageSnapshotProvider.notifier).apply(
        const StageSnapshot(status: StageStatus.onAir, slots: [mine]));
    await tester.pumpAndSettle();
    expect(find.text('ON AIR'), findsOneWidget);
  });

  testWidgets('slot milik HP lain tidak membuat HP ini ON AIR', (tester) async {
    final c = await pumpBanner(tester);
    c.read(stageSnapshotProvider.notifier).apply(const StageSnapshot(
        slots: [StageSlotInfo(sourceId: 'hp-lain:s1', deviceId: 'hp-lain')]));
    await tester.pumpAndSettle();
    expect(find.text('STANDBY'), findsOneWidget);
  });
}
