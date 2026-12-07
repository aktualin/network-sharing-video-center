import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/config/app_config.dart';
import 'package:media_server/core/config/config_store.dart';
import 'package:media_server/core/network/signaling_hub.dart';
import 'package:media_server/ui/pages/settings_page.dart';
import 'package:media_server/ui/theme/app_theme.dart';
import 'package:media_server/ui/widgets/server_name_field.dart';

/// Config di memori: tanpa `config.json` (I/O sungguhan menggantung di
/// zona fake-async widget test).
class _MemoryConfig extends ConfigController {
  @override
  Future<AppConfig> build() async => const AppConfig(serverName: 'PC-01');
}

Future<ProviderContainer> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final container = ProviderContainer(
    overrides: [configProvider.overrideWith(_MemoryConfig.new)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: FluentApp(
        theme: buildDarkTheme(0xFF0078D4),
        darkTheme: buildDarkTheme(0xFF0078D4),
        home: child,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return container;
}

String _fieldText(WidgetTester tester) => tester
    .widget<TextBox>(find.byKey(ServerNameField.fieldKey))
    .controller!
    .text;

void main() {
  testWidgets('halaman Settings tidak overflow di 800×600', (tester) async {
    await _pump(tester, const SettingsPage());
    expect(find.byType(ServerNameField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('field menampilkan nama alias saat ini', (tester) async {
    await _pump(tester, const ScaffoldPage(content: ServerNameField()));
    expect(_fieldText(tester), 'PC-01');
  });

  testWidgets('Simpan → nama baru tersimpan (dinormalisasi)', (tester) async {
    final c = await _pump(
      tester,
      const ScaffoldPage(content: ServerNameField()),
    );
    await tester.enterText(
      find.byKey(ServerNameField.fieldKey),
      '  Lab    Komputer ',
    );
    await tester.tap(find.byKey(ServerNameField.saveKey));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(c.read(configValueProvider).serverName, 'Lab Komputer');
    expect(_fieldText(tester), 'Lab Komputer');
    expect(find.textContaining('Tersimpan'), findsOneWidget);
  });

  testWidgets('nama kosong ditolak, nama lama tetap', (tester) async {
    final c = await _pump(
      tester,
      const ScaffoldPage(content: ServerNameField()),
    );
    await tester.enterText(find.byKey(ServerNameField.fieldKey), '   ');
    await tester.tap(find.byKey(ServerNameField.saveKey));
    await tester.pump(const Duration(milliseconds: 200));
    expect(c.read(configValueProvider).serverName, 'PC-01');
    expect(find.text('Nama tidak boleh kosong.'), findsOneWidget);
  });

  testWidgets('nama diganti dari HP → field ikut berubah', (tester) async {
    final c = await _pump(
      tester,
      const ScaffoldPage(content: ServerNameField()),
    );
    // Jalur yang sama dengan `server_rename` dari HP.
    await c.read(signalingHubProvider).renameServer('Ruang Guru');
    await tester.pump();
    expect(_fieldText(tester), 'Ruang Guru');
  });
}
