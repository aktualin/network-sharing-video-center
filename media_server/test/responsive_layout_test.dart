import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/devices/connected_device.dart';
import 'package:media_server/features/devices/device_registry.dart';
import 'package:media_server/ui/pages/devices_page.dart';
import 'package:media_server/ui/pages/home_page.dart';
import 'package:media_server/ui/pages/stage_page.dart';
import 'package:media_server/ui/theme/app_theme.dart';
import 'package:media_server/ui/theme/responsive.dart';

/// Registry dengan isi tetap; tanpa ping loop dan tanpa SignalingHub.
class _FixedRegistry extends DeviceRegistry {
  _FixedRegistry(this.devices);
  final Map<String, ConnectedDevice> devices;

  @override
  Map<String, ConnectedDevice> build() => devices;
}

ConnectedDevice _device(String id, String name) {
  final now = DateTime(2026, 1, 1, 10, 30);
  return ConnectedDevice(
    deviceId: id,
    name: name,
    model: 'Pixel 8',
    osVersion: 'Android 15',
    appVersion: '1.0.0',
    ip: '192.168.1.${id.hashCode % 200 + 2}',
    role: Role.source,
    connectedAt: now,
    lastSeen: now,
  );
}

final _threeDevices = {
  'a': _device('a', 'HP Andi'),
  'b': _device('b', 'HP Budi'),
  'c': _device('c', 'HP Citra'),
};

Widget _wrap(Widget child) => ProviderScope(
  overrides: [
    deviceRegistryProvider.overrideWith(() => _FixedRegistry(_threeDevices)),
  ],
  child: FluentApp(
    theme: buildDarkTheme(0xFF0078D4),
    darkTheme: buildDarkTheme(0xFF0078D4),
    home: child,
  ),
);

void _setView(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

void main() {
  group('helper responsif', () {
    test('jumlah kolom statistik mengikuti lebar', () {
      expect(Responsive.statColumns(400), 1);
      expect(Responsive.statColumns(600), 2);
      expect(Responsive.statColumns(900), 3);
      expect(Responsive.statColumns(1300), 4);
      expect(Responsive.statColumns(1600), 5);
    });

    test('jumlah kolom konten mengikuti lebar', () {
      expect(Responsive.contentColumns(700), 1);
      expect(Responsive.contentColumns(1000), 2);
      expect(Responsive.contentColumns(1400), 3);
    });

    test('lebar kartu dibagi rata antar kolom', () {
      expect(Responsive.cardWidth(1000, 1, 12), 1000);
      expect(Responsive.cardWidth(1000, 2, 12), 494);
      expect(Responsive.cardWidth(1000, 5, 12), (1000 - 48) / 5);
    });

    test('breakpoint mengikuti lebar', () {
      expect(Responsive.ofWidth(500), Breakpoint.compact);
      expect(Responsive.ofWidth(900), Breakpoint.medium);
      expect(Responsive.ofWidth(1500), Breakpoint.expanded);
    });
  });

  // Lebar kecil → layout satu kolom/vertikal.
  group('layout sempit (800×600)', () {
    testWidgets('halaman Beranda tidak overflow', (tester) async {
      _setView(tester, const Size(800, 600));
      await tester.pumpWidget(_wrap(const HomePage()));
      await tester.pump();
      expect(find.text('Beranda'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('halaman Perangkat tidak overflow dan memakai kolom ringkas', (
      tester,
    ) async {
      _setView(tester, const Size(800, 600));
      await tester.pumpWidget(_wrap(const DevicesPage()));
      await tester.pump();
      expect(find.text('PERANGKAT'), findsOneWidget);
      // Kolom ringkas: BITRATE dan FPS tidak ada.
      expect(find.text('BITRATE'), findsNothing);
      expect(find.text('PING WS'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('halaman Stage tidak overflow dan disusun vertikal', (
      tester,
    ) async {
      _setView(tester, const Size(800, 600));
      await tester.pumpWidget(_wrap(const StagePage()));
      await tester.pump();
      expect(find.text('TAKE'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // Lebar besar → layout tiga kolom dan tabel penuh.
  group('layout lebar (1920×1080)', () {
    testWidgets('halaman Beranda tidak overflow dan memakai kolom penuh', (
      tester,
    ) async {
      _setView(tester, const Size(1920, 1080));
      await tester.pumpWidget(_wrap(const HomePage()));
      await tester.pump();
      expect(find.text('Beranda'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('halaman Perangkat memakai tabel penuh', (tester) async {
      _setView(tester, const Size(1920, 1080));
      await tester.pumpWidget(_wrap(const DevicesPage()));
      await tester.pump();
      expect(find.text('BITRATE'), findsOneWidget);
      expect(find.text('FPS'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('halaman Stage tidak overflow', (tester) async {
      _setView(tester, const Size(1920, 1080));
      await tester.pumpWidget(_wrap(const StagePage()));
      await tester.pump();
      expect(find.text('TAKE'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // Panel detail menggantikan tabel di area sempit.
  testWidgets('layout sempit: panel detail menggantikan tabel', (tester) async {
    _setView(tester, const Size(800, 600));
    await tester.pumpWidget(_wrap(const DevicesPage()));
    await tester.pump();

    await tester.tap(find.text('HP Budi'));
    await tester.pump(const Duration(milliseconds: 200));

    // Tabel hilang, detail yang tampil.
    expect(find.text('PERANGKAT'), findsNothing);
    expect(find.text('Stream aktif'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
