import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/media/media_sync_service.dart';
import 'package:media_remote/features/upload/upload_service.dart';

RemoteFile _file(
  String fileId,
  String name,
  int size, {
  String? serverId,
  String? uploader,
  String? checksum,
}) => RemoteFile(
  fileId: fileId,
  name: name,
  size: size,
  type: ContentType.file,
  serverId: serverId,
  uploaderDeviceId: uploader,
  checksum: checksum,
);

void main() {
  group('RemoteFileGroups', () {
    test('berkas sama di beberapa PC jadi satu kelompok', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Simulasikan rebuild manual lewat notifier.
      final notifier = container.read(remoteFileGroupsProvider.notifier);
      notifier.rebuild([
        _file('id-a', 'musik.mp3', 100, serverId: '192.168.1.10:45678'),
        _file('id-b', 'musik.mp3', 100, serverId: '192.168.1.11:45678'),
        _file('id-c', 'video.mp4', 200, serverId: '192.168.1.10:45678'),
      ]);

      final result = container.read(remoteFileGroupsProvider);
      expect(result.length, 2);

      final musik = result.firstWhere((g) => g.name == 'musik.mp3');
      expect(musik.serverCount, 2);
      // Tiap PC punya fileId sendiri.
      expect(musik.fileIdByServer, {
        '192.168.1.10:45678': 'id-a',
        '192.168.1.11:45678': 'id-b',
      });

      final video = result.firstWhere((g) => g.name == 'video.mp4');
      expect(video.serverCount, 1);
    });

    test('nama sama tapi ukuran berbeda tetap terpisah', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(remoteFileGroupsProvider.notifier).rebuild([
        _file('id-a', 'musik.mp3', 100, serverId: 'a'),
        _file('id-b', 'musik.mp3', 999, serverId: 'b'),
      ]);

      expect(container.read(remoteFileGroupsProvider).length, 2);
    });

    test('pengirim berbeda tidak digabung', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(remoteFileGroupsProvider.notifier).rebuild([
        _file('id-a', 'musik.mp3', 100, serverId: 'a', uploader: 'hp1'),
        _file('id-b', 'musik.mp3', 100, serverId: 'b', uploader: 'hp2'),
      ]);

      expect(container.read(remoteFileGroupsProvider).length, 2);
    });

    test('daftar kosong menghasilkan nol kelompok', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(remoteFileGroupsProvider.notifier).rebuild([]);
      expect(container.read(remoteFileGroupsProvider), isEmpty);
    });

    test('checksum sama digabung walau nama/uploader berbeda', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(remoteFileGroupsProvider.notifier).rebuild([
        _file(
          'id-a',
          'video.mp4',
          100,
          serverId: 'a',
          uploader: 'hp1',
          checksum: 'a' * 64,
        ),
        // Salinan hasil tarik berantai: nama sama, uploader bisa berbeda.
        _file(
          'id-b',
          'video.mp4',
          100,
          serverId: 'b',
          uploader: 'pc',
          checksum: 'a' * 64,
        ),
      ]);

      final groups = container.read(remoteFileGroupsProvider);
      expect(groups, hasLength(1));
      expect(groups.single.serverCount, 2);
      expect(groups.single.fileIdByServer, {'a': 'id-a', 'b': 'id-b'});
    });

    test('checksum berbeda tetap terpisah walau nama & ukuran sama', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(remoteFileGroupsProvider.notifier).rebuild([
        _file('id-a', 'video.mp4', 100, serverId: 'a', checksum: 'a' * 64),
        _file('id-b', 'video.mp4', 100, serverId: 'b', checksum: 'b' * 64),
      ]);

      expect(container.read(remoteFileGroupsProvider), hasLength(2));
    });

    test('berkas ber-checksum tidak digabung dengan yang tanpa checksum', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(remoteFileGroupsProvider.notifier).rebuild([
        _file('id-a', 'video.mp4', 100, serverId: 'a', checksum: 'a' * 64),
        _file('id-b', 'video.mp4', 100, serverId: 'b'),
      ]);

      expect(container.read(remoteFileGroupsProvider), hasLength(2));
    });
  });
}
