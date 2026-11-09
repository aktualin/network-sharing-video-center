import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/devices/connected_device.dart';
import 'package:media_server/features/devices/device_registry.dart';
import 'package:media_server/ui/pages/devices_page.dart';
import 'package:media_server/ui/theme/app_theme.dart';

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

Widget _wrap(Map<String, ConnectedDevice> devices) => ProviderScope(
      overrides: [
        deviceRegistryProvider.overrideWith(() => _FixedRegistry(devices)),
      ],
      child: FluentApp(
        theme: buildDarkTheme(0xFF0078D4),
        darkTheme: buildDarkTheme(0xFF0078D4),
        // Font uji (Ahem) memberi tiap huruf lebar 1 em, jadi chip "STANDBY" di kolom
        // 90 px meluap ~1 px. Perkecil sedikit skala teks; dengan font asli tidak meluap.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(0.9)),
          child: child!,
        ),
        home: const DevicesPage(),
      ),
    );

void _setView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

final _threeDevices = {
  'a': _device('a', 'HP Andi'),
  'b': _device('b', 'HP Budi'),
  'c': _device('c', 'HP Citra'),
};

void main() {
  testWidgets('registry kosong menampilkan empty state', (tester) async {
    _setView(tester);
    await tester.pumpWidget(_wrap(const {}));
    await tester.pump();

    expect(find.text('Perangkat (0)'), findsOneWidget);
    expect(find.text('Belum ada perangkat'), findsOneWidget);
    expect(find.text('PERANGKAT'), findsNothing);
  });

  testWidgets('3 perangkat di registry tampil sebagai 3 baris', (tester) async {
    _setView(tester);
    await tester.pumpWidget(_wrap(_threeDevices));
    await tester.pump();

    expect(find.text('Perangkat (3)'), findsOneWidget);
    expect(find.text('Belum ada perangkat'), findsNothing);
    expect(find.text('PERANGKAT'), findsOneWidget);
    for (final name in ['HP Andi', 'HP Budi', 'HP Citra']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('Pixel 8'), findsNWidgets(3));
    // Panel detail belum muncul.
    expect(find.text('Stream aktif'), findsNothing);
  });

  testWidgets('tap baris memunculkan panel detail', (tester) async {
    _setView(tester);
    await tester.pumpWidget(_wrap(_threeDevices));
    await tester.pump();

    await tester.tap(find.text('HP Budi'));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Stream aktif'), findsOneWidget);
    expect(find.text('Pixel 8 · Android 15'), findsOneWidget);
    // Nama muncul di baris dan di panel detail.
    expect(find.text('HP Budi'), findsNWidgets(2));
    expect(find.text('HP Andi'), findsOneWidget);
    expect(find.text('Jadikan operator'), findsOneWidget);

    // Tombol tutup menyembunyikan panel lagi.
    await tester.tap(find.byIcon(FluentIcons.chrome_close));
    // HoverButton fluent menyisakan timer 100 ms setelah tap.
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Stream aktif'), findsNothing);
  });
}
