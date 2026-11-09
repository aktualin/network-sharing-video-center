import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/ui/pages/network_page.dart';
import 'package:media_server/ui/theme/app_theme.dart';

Widget wrap(Widget child) => ProviderScope(
      child: FluentApp(
        theme: buildDarkTheme(0xFF0078D4),
        darkTheme: buildDarkTheme(0xFF0078D4),
        home: child,
      ),
    );

void main() {
  testWidgets('halaman Jaringan menampilkan bagian transport, ICE, kualitas',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(wrap(const NetworkPage()));
    await tester.pump();

    expect(find.text('Jaringan'), findsOneWidget);
    expect(find.text('Transport'), findsOneWidget);
    expect(find.text('ICE server (0)'), findsOneWidget);
    expect(find.text('Kualitas'), findsOneWidget);
    expect(find.textContaining('mode LAN murni'), findsOneWidget);

    // Belum ada perubahan → Simpan nonaktif.
    final simpan = tester.widget<FilledButton>(
        find.ancestor(of: find.text('Simpan'), matching: find.byType(FilledButton)));
    expect(simpan.onPressed, isNull);
  });

  testWidgets('menambah TURN kosong memunculkan error validasi', (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(wrap(const NetworkPage()));
    await tester.pump();

    await tester.tap(find.text('+ TURN'));
    await tester.pumpAndSettle();

    expect(find.text('ICE server (1)'), findsOneWidget);
    expect(find.text('Periksa isian'), findsOneWidget);
  });
}
