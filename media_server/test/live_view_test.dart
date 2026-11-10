import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:media_server/core/logger/app_logger.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/webrtc/live_view.dart';
import 'package:media_server/features/webrtc/media_source.dart';
import 'package:media_server/features/webrtc/renderer_pool.dart';

import 'helpers.dart';
import 'webrtc_fakes.dart';

Widget _wrapLiveView(ProviderContainer container) => UncontrolledProviderScope(
      container: container,
      child: const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 320,
            height: 240,
            child: PooledLiveView(sourceId: 'hp-1:s1', viewKey: 'uji:1'),
          ),
        ),
      ),
    );

ProviderContainer _container() => widgetTestContainer(
      overrides: [
        rendererPoolProvider.overrideWith(FakeRendererPool.new),
        rendererPoolLimitProvider.overrideWithValue(16),
      ],
    );

void main() {
  testWidgets('acquire renderer tidak dipanggil saat widget tree dibangun',
      (tester) async {
    final container = _container();
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrapLiveView(container));
    await tester.pump();

    final pool = container.read(rendererPoolProvider.notifier) as FakeRendererPool;
    expect(pool.calls, ['hp-1:s1|uji:1']);
    // Fase scheduler saat acquire dipanggil: harus di luar fase build.
    expect(pool.phases, isNot(contains(SchedulerPhase.persistentCallbacks)));
    // Sumber belum ada → preview tetap di state "menyiapkan".
    expect(find.text('Menyiapkan video…'), findsOneWidget);
  });

  testWidgets('sumber live yang muncul belakangan memicu acquire ulang',
      (tester) async {
    final container = _container();
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrapLiveView(container));
    await tester.pump();

    final pool = container.read(rendererPoolProvider.notifier) as FakeRendererPool;
    expect(pool.calls.length, 1);
    expect(find.text('Menyiapkan video…'), findsOneWidget);

    // Sumber live masuk belakangan (stream baru diterima dari HP).
    container.read(liveSourcesProvider.notifier).add(MediaSource(
          sourceId: 'hp-1:s1',
          deviceId: 'hp-1',
          streamId: 's1',
          kind: StreamKind.screen,
          stream: FakeMediaStream(),
        ));
    await tester.pump();
    await tester.pump();

    // Pool dicoba lagi dan preview sekarang memakai video view.
    expect(pool.calls.length, greaterThanOrEqualTo(2));
    expect(find.byType(RTCVideoView), findsOneWidget);
    expect(find.text('Menyiapkan video…'), findsNothing);
  });

  testWidgets('preview tanpa sumber tidak melempar error provider',
      (tester) async {
    final container = _container();
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrapLiveView(container));
    await tester.pump();

    expect(tester.takeException(), isNull);
    // Log tetap tercatat walau sumber belum ada.
    final logs = container.read(loggerProvider);
    expect(logs.any((e) => e.message.contains('tidak ada')), isTrue);
  });
}
