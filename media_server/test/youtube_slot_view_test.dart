import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/youtube/youtube_player_pool.dart';
import 'package:media_server/ui/widgets/stage/youtube_slot_view.dart';

/// Pool palsu yang meniru `release()` pool asli: mengubah state provider.
///
/// Pemanggilan dari `didUpdateWidget` (fase build) membuat Riverpod melempar
/// "Tried to modify a provider while the widget tree was building".
class _FakeYoutubePool extends YoutubePlayerPool {
  final List<String> released = [];

  @override
  void release(String sourceId, String viewKey) {
    released.add('$sourceId|$viewKey');
    state = state + 1;
  }
}

Widget _wrap(ProviderContainer container, {required String sourceId}) =>
    UncontrolledProviderScope(
      container: container,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: YoutubeSlotView(
          sourceId: sourceId,
          viewKey: 'uji:$sourceId',
          title: 'Video uji',
        ),
      ),
    );

void main() {
  testWidgets('ganti sumber slot YouTube tidak mengubah provider saat build',
      (tester) async {
    final container = ProviderContainer(
      overrides: [youtubePlayerPoolProvider.overrideWith(_FakeYoutubePool.new)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrap(container, sourceId: 'yt:aaa'));
    await tester.pump();

    // Sumber berubah → widget di-update dengan sumber baru.
    await tester.pumpWidget(_wrap(container, sourceId: 'yt:bbb'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final pool = container.read(youtubePlayerPoolProvider.notifier) as _FakeYoutubePool;
    expect(pool.released, contains('yt:aaa|uji:yt:aaa'));
  });

  testWidgets('melepas slot YouTube tidak melempar error ref',
      (tester) async {
    final container = ProviderContainer(
      overrides: [youtubePlayerPoolProvider.overrideWith(_FakeYoutubePool.new)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(_wrap(container, sourceId: 'yt:aaa'));
    await tester.pump();

    // Slot dibuang → dispose() jalan. `ref` tidak boleh dipakai di dispose.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(tester.takeException(), isNull);
    final pool = container.read(youtubePlayerPoolProvider.notifier) as _FakeYoutubePool;
    expect(pool.released, contains('yt:aaa|uji:yt:aaa'));
  });
}
