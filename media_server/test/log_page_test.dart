import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/logger/app_logger.dart';
import 'package:media_server/ui/pages/log_page.dart';
import 'package:media_server/ui/theme/app_theme.dart';

void main() {
  testWidgets('halaman Log menampilkan, menyaring, dan mencari baris', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final log = container.read(loggerProvider.notifier);
    log.debug(LogSource.webrtc, 'detail candidate');
    log.info(LogSource.server, 'server aktif');
    log.error(LogSource.upload, 'upload gagal', deviceId: 'hp-a');

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: FluentApp(
        theme: buildDarkTheme(0xFF0078D4),
        home: const LogPage(),
      ),
    ));
    await tester.pump();

    // Default ≥ INFO: baris debug tersembunyi.
    expect(find.text('2 / 3 baris'), findsOneWidget);
    expect(find.textContaining('server aktif'), findsOneWidget);
    expect(find.textContaining('detail candidate'), findsNothing);

    await tester.enterText(find.byType(TextBox), 'upload');
    await tester.pump();
    expect(find.text('1 / 3 baris'), findsOneWidget);
    expect(find.textContaining('upload gagal'), findsOneWidget);
  });
}
