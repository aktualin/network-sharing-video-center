import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/upload/upload_service.dart';

/// Keputusan chain vs mesh harus bisa diuji tanpa jaringan: satu PC lama saja
/// sudah cukup membuat HP harus mengirim langsung ke semua PC.
void main() {
  const hub = '192.168.1.10:45678';
  const leaf1 = '192.168.1.11:45678';
  const leaf2 = '192.168.1.12:45678';

  Map<String, bool> allSupport() => {hub: true, leaf1: true, leaf2: true};

  group('planUploadTargets', () {
    test('rantai siap: upload sekali ke hub', () {
      final plan = planUploadTargets(
        connected: [leaf1, hub, leaf2],
        supportsChain: allSupport(),
        hubId: hub,
        hubChainReady: true,
        hubChildIds: const [leaf1, leaf2],
      );

      expect(plan.mode, UploadMode.chain);
      expect(plan.isChain, isTrue);
      expect(plan.targets, [hub]);
      expect(plan.hubId, hub);
      expect(plan.reason, isNull);
    });

    test('target mesh diurutkan supaya deterministik', () {
      final plan = planUploadTargets(
        connected: [leaf2, hub, leaf1],
        supportsChain: allSupport(),
      );
      expect(plan.mode, UploadMode.mesh);
      expect(plan.targets, [hub, leaf1, leaf2]);
    });

    test('relay tidak aktif → mesh ke semua PC', () {
      final plan = planUploadTargets(
        connected: [leaf1, hub, leaf2],
        supportsChain: allSupport(),
        hubChainReady: true,
        hubChildIds: const [leaf1],
      );
      expect(plan.isChain, isFalse);
      expect(plan.targets, hasLength(3));
      expect(plan.reason, contains('relay'));
    });

    test('hub terputus (tidak ada di daftar) → mesh', () {
      final plan = planUploadTargets(
        connected: [leaf1, leaf2],
        supportsChain: {leaf1: true, leaf2: true},
        hubId: hub,
        hubChainReady: true,
        hubChildIds: const [leaf1],
      );
      expect(plan.isChain, isFalse);
      expect(plan.reason, contains('relay'));
    });

    test('hub belum menyatakan rantai siap → mesh', () {
      final plan = planUploadTargets(
        connected: [hub, leaf1],
        supportsChain: allSupport(),
        hubId: hub,
        hubChainReady: false,
        hubChildIds: const [leaf1],
      );
      expect(plan.isChain, isFalse);
      expect(plan.reason, contains('belum menyatakan'));
    });

    test('hub belum punya anak → mesh', () {
      final plan = planUploadTargets(
        connected: [hub, leaf1],
        supportsChain: allSupport(),
        hubId: hub,
        hubChainReady: true,
      );
      expect(plan.isChain, isFalse);
      expect(plan.reason, contains('anak'));
    });

    test('satu PC versi lama membatalkan rantai', () {
      final plan = planUploadTargets(
        connected: [hub, leaf1, leaf2],
        supportsChain: {hub: true, leaf1: true, leaf2: false},
        hubId: hub,
        hubChainReady: true,
        hubChildIds: const [leaf1, leaf2],
      );
      expect(plan.isChain, isFalse);
      expect(plan.reason, contains(leaf2));
      expect(plan.targets, hasLength(3), reason: 'semua PC tetap dikirimi');
    });

    test('PC tanpa server_info dianggap belum mendukung', () {
      final plan = planUploadTargets(
        connected: [hub, leaf1],
        supportsChain: {hub: true},
        hubId: hub,
        hubChainReady: true,
        hubChildIds: const [leaf1],
      );
      expect(plan.isChain, isFalse);
      expect(plan.reason, contains(leaf1));
    });

    test('hanya satu PC → mesh (rantai tidak berguna)', () {
      final plan = planUploadTargets(
        connected: [hub],
        supportsChain: {hub: true},
        hubId: hub,
        hubChainReady: true,
        hubChildIds: const [leaf1],
      );
      expect(plan.isChain, isFalse);
      expect(plan.targets, [hub]);
    });

    test('belum terhubung → target kosong', () {
      final plan = planUploadTargets(
        connected: const [],
        supportsChain: const {},
        hubId: hub,
        hubChainReady: true,
      );
      expect(plan.targets, isEmpty);
    });
  });

  group('RemoteFile — field Stage 5', () {
    test('checksum dan sourceHubId dibaca dari payload', () {
      final f = RemoteFile.fromPayload({
        'fileId': 'f1',
        'name': 'a.mp4',
        'size': 10,
        'type': 'file',
        'checksum': 'a' * 64,
        'sourceHubId': hub,
        'to': leaf1,
        'pullToken': 'tok',
      }, serverId: hub);

      expect(f.checksum, 'a' * 64);
      expect(f.sourceHubId, hub);
      expect(f.serverId, hub);
    });

    test('payload server lama tanpa checksum tetap valid', () {
      final f = RemoteFile.fromPayload({
        'fileId': 'f2',
        'name': 'b.mp4',
        'size': 5,
        'type': 'file',
      });
      expect(f.checksum, isNull);
      expect(f.sourceHubId, isNull);
    });

    test('payload file_uploaded berantai bisa dikonversi tanpa error', () {
      final msg = SignalMessage.fileUploaded(
        fileId: 'f3',
        name: 'c.mp4',
        size: 1,
        type: ContentType.file,
        checksum: 'b' * 64,
        sourceHubId: hub,
        from: hub,
        to: leaf1,
        pullToken: 'tok',
      );
      final f = RemoteFile.fromPayload(msg.payload, serverId: leaf1);
      expect(f.fileId, 'f3');
      expect(f.checksum, 'b' * 64);
    });
  });

  group('UploadTask', () {
    const base = UploadTask(
      id: 'u1',
      name: 'a.mp4',
      size: 100,
      status: UploadStatus.hashing,
      note: 'Menghitung checksum…',
    );

    test('status hashing punya progress 0', () {
      expect(base.progress, 0);
    });

    test('copyWith mempertahankan checksum dan note', () {
      final t = base.copyWith(
        status: UploadStatus.done,
        checksum: 'c' * 64,
        sent: 100,
      );
      expect(t.checksum, 'c' * 64);
      expect(t.note, 'Menghitung checksum…');
      expect(t.progress, 1);
    });

    test('clearNote menghapus keterangan', () {
      final t = base.copyWith(status: UploadStatus.failed, clearNote: true);
      expect(t.note, isNull);
    });
  });
}
