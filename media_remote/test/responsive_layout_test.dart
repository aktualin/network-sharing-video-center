import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/ui/screens/main_nav_screen.dart';
import 'package:media_remote/ui/theme/responsive.dart';

void main() {
  Future<void> pump(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // Tab Pengaturan memuat preferensi tersimpan saat build — pakai
          // backend memori agar test tidak menyentuh shared_preferences.
          sessionStoreProvider.overrideWithValue(
            SessionStore(MemorySessionBackend()),
          ),
        ],
        child: const MaterialApp(home: MainNavScreen()),
      ),
    );
    await tester.pump();
  }

  group('helper responsif', () {
    test('breakpoint mengikuti lebar', () {
      expect(Responsive.ofWidth(400), Breakpoint.compact);
      expect(Responsive.ofWidth(900), Breakpoint.medium);
      expect(Responsive.ofWidth(1500), Breakpoint.expanded);
    });

    test('jumlah kolom aksi mengikuti lebar', () {
      expect(Responsive.actionColumns(360), 1);
      expect(Responsive.actionColumns(600), 2);
      expect(Responsive.actionColumns(800), 3);
      expect(Responsive.actionColumns(1400), 4);
    });
  });

  group('layout HP (360×640)', () {
    testWidgets('bottom navigation dipakai dan tidak ada overflow', (
      tester,
    ) async {
      await pump(tester, const Size(360, 640));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.text('Bagikan konten'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('layout tablet (800×600)', () {
    testWidgets('tetap memakai bottom navigation dan tidak ada overflow', (
      tester,
    ) async {
      await pump(tester, const Size(800, 600));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('layout monitor (1280×800)', () {
    testWidgets('navigation rail dipakai dan tidak ada overflow', (
      tester,
    ) async {
      await pump(tester, const Size(1280, 800));

      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
