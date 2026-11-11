import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/ui/screens/main_nav_screen.dart';

void main() {
  Future<void> pump(WidgetTester tester) async {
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

  /// Label bottom navigation (bukan judul AppBar di body).
  Finder navLabel(String text) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.text(text),
  );

  testWidgets('bottom navigation punya lima tab dan mulai di Bagikan', (
    tester,
  ) async {
    await pump(tester);

    expect(find.byType(NavigationBar), findsOneWidget);
    for (final label in [
      'Daftar PC',
      'Bagikan',
      'Kontrol Studio',
      'Media',
      'Pengaturan',
    ]) {
      expect(navLabel(label), findsOneWidget, reason: 'tab $label');
    }

    // Tab awal = Bagikan (bukan Daftar PC): aksi share langsung terlihat.
    expect(find.text('Bagikan konten'), findsOneWidget);
    expect(find.text('Share Screen'), findsOneWidget);
    expect(find.text('Share Kamera'), findsOneWidget);
    // Tombol mikrofon berdiri sendiri sudah dihapus.
    expect(find.text('Mikrofon'), findsNothing);
  });

  testWidgets('pindah tab menampilkan layar yang sesuai', (tester) async {
    await pump(tester);

    await tester.tap(navLabel('Pengaturan'));
    await tester.pumpAndSettle();
    expect(find.text('Kualitas kiriman'), findsOneWidget);
    expect(find.text('Resolusi'), findsOneWidget);
    // Gulir ke bawah untuk tindakan koneksi.
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('Putuskan semua PC'), findsOneWidget);

    await tester.tap(navLabel('Daftar PC'));
    await tester.pumpAndSettle();
    expect(find.textContaining('PC Terhubung'), findsOneWidget);
    expect(find.text('Belum ada PC terhubung'), findsOneWidget);

    await tester.tap(navLabel('Media'));
    await tester.pumpAndSettle();
    // Sub-tab File dan YouTube & Web.
    expect(find.text('File'), findsOneWidget);
    expect(find.text('YouTube & Web'), findsOneWidget);

    await tester.tap(navLabel('Kontrol Studio'));
    await tester.pumpAndSettle();
    expect(find.textContaining('operator'), findsWidgets);

    await tester.tap(navLabel('Bagikan'));
    await tester.pumpAndSettle();
    expect(find.text('Share Screen'), findsOneWidget);
  });
}
