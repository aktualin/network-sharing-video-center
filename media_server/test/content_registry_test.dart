import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/content/content_registry.dart';

void main() {
  test('live dari perangkat didaftarkan dan bisa dihapus', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final registry = container.read(contentRegistryProvider.notifier);

    registry.addLive(
      sourceId: 'dev1:abc',
      type: ContentType.camera,
      title: 'dev1',
      deviceId: 'dev1',
      streamId: 'abc',
    );

    final all = container.read(contentRegistryProvider);
    expect(all.length, 1);
    expect(all['dev1:abc']!.isLive, isTrue);
    expect(all['dev1:abc']!.deviceId, 'dev1');
    expect(all['dev1:abc']!.type, ContentType.camera);

    registry.remove('dev1:abc');
    expect(container.read(contentRegistryProvider), isEmpty);
  });

  test('file dan youtube masuk registry dengan id yang benar', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final registry = container.read(contentRegistryProvider.notifier);

    registry.addFile(
      fileId: 'file-1',
      type: ContentType.file,
      title: 'video.mp4',
      size: 1024,
    );
    registry.addYoutube(videoId: 'dQw4w9WgXcQ', title: 'Video');

    final all = container.read(contentRegistryProvider);
    // Id konten berkas memakai format sourceId `file:<fileId>`.
    expect(all.containsKey('file:file-1'), isTrue);
    expect(all.containsKey('yt:dQw4w9WgXcQ'), isTrue);
    expect(all['yt:dQw4w9WgXcQ']!.thumbnailUrl,
        'https://img.youtube.com/vi/dQw4w9WgXcQ/hqdefault.jpg');
    expect(container.read(liveContentProvider), isEmpty);
  });

  test('markLost menandai sinyal hilang tanpa menghapus', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final registry = container.read(contentRegistryProvider.notifier);

    registry.addLive(
      sourceId: 'dev2:x',
      type: ContentType.screen,
      title: 'dev2',
      deviceId: 'dev2',
    );
    registry.markLost('dev2:x');

    final c = container.read(contentRegistryProvider)['dev2:x']!;
    expect(c.signalLost, isTrue);
    expect(c.isLive, isTrue);
  });
}
