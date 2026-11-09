import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/content/content_registry.dart';
import 'package:media_server/features/stage/stage_controller.dart';
import 'package:media_server/features/upload/file_store.dart';
import 'package:media_server/features/upload/upload_service.dart';
import 'package:media_server/features/wallpaper/wallpaper_service.dart';
import 'package:media_server/features/youtube/youtube_player_pool.dart';
import 'package:media_server/features/youtube/youtube_service.dart';

import 'helpers.dart';

void main() {
  group('YouTube', () {
    test('open mendaftarkan yt:<id>, maksimal 2 aktif', () async {
      final (c, _) = await testContainer();
      addTearDown(c.dispose);
      final yt = c.read(youtubeServiceProvider);

      expect(yt.open('dQw4w9WgXcQ'), isNull);
      expect(yt.open('aaaaaaaaaaa'), isNull);
      // Video yang sama tidak dihitung dua kali.
      expect(yt.open('dQw4w9WgXcQ'), isNull);
      expect(yt.open('bbbbbbbbbbb'), ErrorCode.limitReached);
      expect(c.read(contentRegistryProvider).containsKey('yt:dQw4w9WgXcQ'), isTrue);
    });

    test('videoId tidak valid ditolak', () async {
      final (c, _) = await testContainer();
      addTearDown(c.dispose);
      expect(c.read(youtubeServiceProvider).open('bukan-id'), ErrorCode.badMessage);
    });

    test('close menghapus dari registry dan mengosongkan slot', () async {
      final (c, _) = await testContainer();
      addTearDown(c.dispose);
      final yt = c.read(youtubeServiceProvider);
      yt.open('dQw4w9WgXcQ');
      c.read(stageControllerProvider.notifier).showSingleNow('yt:dQw4w9WgXcQ');
      expect(c.read(stageControllerProvider).program.slots.first.sourceId, 'yt:dQw4w9WgXcQ');

      yt.close('dQw4w9WgXcQ');
      expect(c.read(contentRegistryProvider), isEmpty);
      expect(c.read(stageControllerProvider).program.slots.first.sourceId, isNull);
    });

    test('halaman embed memakai IFrame API resmi dengan mute awal', () {
      final html = youtubeEmbedHtml('dQw4w9WgXcQ');
      expect(html, contains('https://www.youtube.com/iframe_api'));
      expect(html, contains("videoId: 'dQw4w9WgXcQ'"));
      expect(html, contains('mute: 1'));
    });
  });

  group('wallpaper', () {
    test('file bukan gambar ditolak', () async {
      final (c, _) = await testContainer();
      addTearDown(c.dispose);
      c.read(uploadRegistryProvider.notifier).add(StoredFile(
            id: 'v1',
            name: 'klip.mp4',
            storedName: 'v1.mp4',
            size: 10,
            type: ContentType.file,
            uploadedAt: DateTime.now(),
          ));
      final r = await c.read(wallpaperServiceProvider).setFromFile('v1');
      expect(r.ok, isFalse);
    });

    test('gambar di non-Windows hanya disimulasikan', () async {
      final (c, _) = await testContainer();
      addTearDown(c.dispose);
      c.read(uploadRegistryProvider.notifier).add(StoredFile(
            id: 'g1',
            name: 'latar.png',
            storedName: 'g1.png',
            size: 10,
            type: ContentType.image,
            uploadedAt: DateTime.now(),
          ));
      final r = await c.read(wallpaperServiceProvider).setFromFile('g1');
      expect(r.ok, isTrue);
      if (!Platform.isWindows) expect(r.message, contains('simulasi'));
    }, skip: Platform.isWindows ? 'mengubah wallpaper asli' : false);
  });
}
