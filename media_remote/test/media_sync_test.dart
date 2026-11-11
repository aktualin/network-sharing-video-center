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
}) => RemoteFile(
  fileId: fileId,
  name: name,
  size: size,
  type: ContentType.file,
  serverId: serverId,
  uploaderDeviceId: uploader,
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
  });
}
