import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/stage/stage_controller.dart';
import 'package:media_server/ui/pages/stage_page.dart';
import 'package:media_server/ui/theme/app_theme.dart';

Widget wrap(Widget child) => ProviderScope(
      child: FluentApp(
        theme: buildDarkTheme(0xFF0078D4),
        darkTheme: buildDarkTheme(0xFF0078D4),
        home: child,
      ),
    );

void main() {
  testWidgets('halaman Stage menampilkan kanvas, TAKE, dan pemilih layout',
      (tester) async {
    await tester.pumpWidget(wrap(const StagePage()));
    await tester.pump();

    expect(find.text('Stage'), findsOneWidget);
    expect(find.text('TAKE'), findsOneWidget);
    expect(find.text('Preview'), findsOneWidget);
    expect(find.text('Program'), findsOneWidget);
    expect(find.text('Single'), findsNWidgets(2));
    expect(find.text('Grid 2×2'), findsNWidgets(2));
    expect(find.text('Tidak ada sumber'), findsOneWidget);
  });

  testWidgets('TAKE memindahkan preview ke program', (tester) async {
    await tester.pumpWidget(wrap(const StagePage()));
    await tester.pump();

    final container = ProviderScope.containerOf(
        tester.element(find.text('TAKE')));
    final controller = container.read(stageControllerProvider.notifier);
    controller.assignSlot(StageBusId.preview, 0, 'file:abc');
    await tester.pump();

    expect(container.read(stageControllerProvider).preview.slots.first.sourceId,
        'file:abc');

    await tester.tap(find.text('TAKE'));
    await tester.pumpAndSettle();

    expect(container.read(stageControllerProvider).program.slots.first.sourceId,
        'file:abc');
  });
}
