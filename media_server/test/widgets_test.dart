import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/stage/layout.dart';
import 'package:media_server/features/stage/scene.dart';
import 'package:media_server/features/stage/stage_controller.dart';
import 'package:media_server/features/stage/stage_state.dart';
import 'package:media_server/ui/pages/stage_page.dart';
import 'package:media_server/ui/theme/app_theme.dart';
import 'package:media_server/ui/widgets/badges.dart';
import 'package:media_server/ui/widgets/stage/stage_canvas.dart';

Widget wrap(Widget child) => ProviderScope(
  child: FluentApp(
    theme: buildDarkTheme(0xFF0078D4),
    home: ScaffoldPage(content: Center(child: child)),
  ),
);

void main() {
  group('layout bawaan', () {
    test('semua rect dalam 0..1', () {
      for (final layout in builtInLayouts.values) {
        for (final r in layout.slots) {
          expect(r.x >= 0 && r.y >= 0, isTrue, reason: layout.id);
          expect(
            r.x + r.w <= 1.0001 && r.y + r.h <= 1.0001,
            isTrue,
            reason: layout.id,
          );
          expect(r.w > 0 && r.h > 0, isTrue, reason: layout.id);
        }
      }
    });

    test('jumlah slot dan z-order PIP', () {
      expect(layoutById('grid3x3')!.slots.length, 9);
      expect(layoutById('grid2x2')!.slots.length, 4);
      final pip = layoutById('pip1')!;
      expect(pip.slots[1].z, greaterThan(pip.slots[0].z));
      expect(
        builtInLayouts.keys,
        containsAll([
          'single',
          'side_by_side',
          'grid2x2',
          'grid3x3',
          'pip1',
          'pip3',
          'spotlight_filmstrip',
        ]),
      );
    });
  });

  group('badge', () {
    test('PingBadge ambang 50 / 150 ms', () {
      expect(PingBadge.colorFor(null), AppColors.standby);
      expect(PingBadge.colorFor(49), AppColors.ok);
      expect(PingBadge.colorFor(50), AppColors.warn);
      expect(PingBadge.colorFor(150), AppColors.warn);
      expect(PingBadge.colorFor(151), AppColors.err);
    });

    testWidgets('OnAirBadge 3 varian', (tester) async {
      await tester.pumpWidget(
        wrap(
          const Column(
            children: [
              OnAirBadge(StageStatus.onAir),
              OnAirBadge(StageStatus.preview),
              OnAirBadge(StageStatus.standby),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(find.text('ON AIR'), findsOneWidget);
      expect(find.text('PREVIEW'), findsOneWidget);
      expect(find.text('STANDBY'), findsOneWidget);
    });

    testWidgets('TransportChip: kosong, UDP, relay', (tester) async {
      await tester.pumpWidget(
        wrap(
          const Column(
            children: [
              TransportChip(),
              TransportChip(protocol: 'udp'),
              TransportChip(protocol: 'tcp', relay: true),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(find.text('—'), findsOneWidget);
      expect(find.text('UDP'), findsOneWidget);
      expect(find.text('RELAY TCP'), findsOneWidget);
    });
  });

  testWidgets('StageCanvas grid2x2 → 4 slot pada posisi rect relatif', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrap(
        const SizedBox(
          width: 800,
          height: 450,
          child: StageCanvas(
            bus: StageBus(layoutId: 'grid2x2'),
            viewKey: 'uji',
          ),
        ),
      ),
    );
    await tester.pump();
    final positioned = tester
        .widgetList<Positioned>(find.byType(Positioned))
        .toList();
    expect(positioned.length, 4);
    final rects = layoutById('grid2x2')!.slots;
    expect(
      positioned.map((p) => p.width).toSet(),
      rects.map((r) => r.w * 800).toSet(),
    );
    expect(
      positioned.map((p) => p.left).toSet(),
      rects.map((r) => r.x * 800).toSet(),
    );
    expect(
      positioned.map((p) => p.top).toSet(),
      rects.map((r) => r.y * 450).toSet(),
    );
  });

  testWidgets('StagePage: tombol Spasi menjalankan TAKE', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: FluentApp(
          theme: buildDarkTheme(0xFF0078D4),
          home: const StagePage(),
        ),
      ),
    );
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.text('TAKE')),
    );
    container
        .read(stageControllerProvider.notifier)
        .assignSlot(StageBusId.preview, 0, 'file:abc');
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(
      container.read(stageControllerProvider).program.slots.first.sourceId,
      'file:abc',
    );
  });
  testWidgets(
    'StagePage: 1–9 scene ke Preview, Shift+1–9 ke Program, Ctrl+S simpan',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: FluentApp(
            theme: buildDarkTheme(0xFF0078D4),
            home: const StagePage(),
          ),
        ),
      );
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.text('TAKE')),
      );
      container
          .read(sceneRegistryProvider.notifier)
          .add(
            const Scene(
              id: 'sc1',
              name: 'Berkas',
              layoutId: 'single',
              slots: [SceneSlot(index: 0, sourceId: 'file:abc')],
              hotkey: 1,
            ),
          );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pump();
      var state = container.read(stageControllerProvider);
      expect(state.preview.slots.first.sourceId, 'file:abc');
      expect(state.program.slots.firstOrNull?.sourceId, isNull);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      state = container.read(stageControllerProvider);
      expect(state.program.slots.first.sourceId, 'file:abc');

      final before = container.read(sceneRegistryProvider).length;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(container.read(sceneRegistryProvider).length, before + 1);
      await tester.pump(const Duration(seconds: 1));
    },
  );
}
