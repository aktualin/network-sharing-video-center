import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:media_server/core/logger/app_logger.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/content/content_registry.dart';
import 'package:media_server/features/devices/connected_device.dart';
import 'package:media_server/features/devices/device_registry.dart';
import 'package:media_server/features/stage/stage_controller.dart';
import 'package:media_server/features/webrtc/media_source.dart';
import 'package:media_server/features/webrtc/renderer_pool.dart';
import 'package:media_server/ui/pages/content_page.dart';
import 'package:media_server/ui/theme/app_theme.dart';

import 'helpers.dart';
import 'webrtc_fakes.dart';

/// Registry konten dengan isi tetap.
class _FixedContentRegistry extends ContentRegistry {
  _FixedContentRegistry(this.items);
  final Map<String, SharedContent> items;

  @override
  Map<String, SharedContent> build() => items;
}

class _FixedDeviceRegistry extends DeviceRegistry {
  @override
  Map<String, ConnectedDevice> build() => const {};
}

SharedContent _live(String id) => SharedContent(
      id: id,
      type: ContentType.screen,
      title: 'HP uji',
      startedAt: DateTime(2026, 1, 1, 10),
      deviceId: 'hp-1',
      streamId: 's1',
      isLive: true,
    );

Widget _wrap(ProviderContainer container) => UncontrolledProviderScope(
      container: container,
      child: FluentApp(
        theme: buildDarkTheme(0xFF0078D4),
        darkTheme: buildDarkTheme(0xFF0078D4),
        home: const ContentPage(),
      ),
    );

void _setView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

ProviderContainer _container({List<dynamic> overrides = const []}) =>
    widgetTestContainer(
      overrides: [
        deviceRegistryProvider.overrideWith(_FixedDeviceRegistry.new),
        contentRegistryProvider.overrideWith(
          () => _FixedContentRegistry({'hp-1:s1': _live('hp-1:s1')}),
        ),
        rendererPoolLimitProvider.overrideWithValue(16),
        ...overrides,
      ],
    );

void main() {
  testWidgets('kartu live tanpa sumber live: tidak ada exception dan tombol hidup',
      (tester) async {
    _setView(tester);
    final container = _container();
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrap(container));
    await tester.pump();

    // Sumber live belum ada di liveSourcesProvider → preview tidak bisa render.
    expect(find.text('Menyiapkan video…'), findsOneWidget);
    // Tidak ada error provider ("Tried to modify a provider while the widget
    // tree was building") yang tertangkap.
    expect(tester.takeException(), isNull);

    // Pool renderer mencatat bahwa sumber memang belum ada (bukan error).
    final logs = container.read(loggerProvider);
    expect(logs.any((e) => e.message.contains('tidak ada')), isTrue);

    // Tombol Program → source masuk ke bus Program.
    await tester.tap(find.text('Program'));
    await tester.pump(const Duration(milliseconds: 200));
    final state = container.read(stageControllerProvider);
    expect(state.program.slots.first.sourceId, 'hp-1:s1');

    // Tombol Preview → source masuk ke bus Preview.
    await tester.tap(find.text('Preview'));
    await tester.pump(const Duration(milliseconds: 200));
    final after = container.read(stageControllerProvider);
    expect(after.preview.slots.first.sourceId, 'hp-1:s1');

    // Tombol Hentikan → konten dihapus dari registry.
    await tester.tap(find.text('Hentikan'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(container.read(contentRegistryProvider).containsKey('hp-1:s1'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('preview live di halaman Konten mencoba acquire lagi saat sumber muncul',
      (tester) async {
    _setView(tester);
    final container = _container(
      overrides: [rendererPoolProvider.overrideWith(FakeRendererPool.new)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrap(container));
    await tester.pump();

    final pool = container.read(rendererPoolProvider.notifier) as FakeRendererPool;
    expect(pool.calls, contains('hp-1:s1|content:hp-1:s1'));
    expect(find.text('Menyiapkan video…'), findsOneWidget);

    // Sumber live masuk → preview mengambil renderer.
    container.read(liveSourcesProvider.notifier).add(MediaSource(
          sourceId: 'hp-1:s1',
          deviceId: 'hp-1',
          streamId: 's1',
          kind: StreamKind.screen,
          stream: FakeMediaStream(),
        ));
    await tester.pump();
    await tester.pump();

    expect(pool.calls.length, greaterThanOrEqualTo(2));
    expect(find.byType(RTCVideoView), findsOneWidget);
    expect(find.text('Menyiapkan video…'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
