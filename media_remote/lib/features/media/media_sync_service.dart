import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../signaling/connection_manager.dart';
import '../upload/upload_service.dart';

/// Kelompok berkas fisik yang sama di beberapa PC.
///
/// Satu berkas yang dikirim ke N PC menghasilkan N `fileId` berbeda (tiap PC
/// menyimpan salinannya sendiri). Agar tetap sinkron, perintah kontrol harus
/// dikirim ke **semua** PC dalam kelompok, masing-masing memakai `fileId`
/// milik PC itu.
class RemoteFileGroup {
  const RemoteFileGroup({
    required this.name,
    required this.size,
    required this.type,
    required this.entries,
  });

  final String name;
  final int size;
  final ContentType type;

  /// Satu entri per PC yang menyimpan berkas ini.
  final List<RemoteFile> entries;

  /// Jumlah PC yang menyimpan berkas ini.
  int get serverCount => entries.length;

  /// PC yang menyimpan berkas ini (serverId → fileId).
  Map<String, String> get fileIdByServer => {
    for (final e in entries)
      if (e.serverId != null) e.serverId!: e.fileId,
  };

  String get sourceId => 'file:${entries.first.fileId}';
}

/// Daftar berkas remote, dikelompokkan per berkas fisik.
class RemoteFileGroups extends Notifier<List<RemoteFileGroup>> {
  @override
  List<RemoteFileGroup> build() => const [];

  /// Bangun ulang kelompok dari daftar file mentah.
  void rebuild(List<RemoteFile> files) {
    final byKey = <String, List<RemoteFile>>{};
    for (final f in files) {
      // Kunci kelompok: checksum bila ada (Stage 5) — dua salinan berkas yang
      // sama di PC berbeda pasti punya SHA-256 sama, walau nama/uploader
      // berbeda. Server lama tanpa checksum memakai nama + ukuran + pengirim.
      final key = f.checksum != null && f.checksum!.isNotEmpty
          ? 'sha:${f.checksum}'
          : '${f.name}|${f.size}|${f.uploaderDeviceId ?? ''}';
      byKey.putIfAbsent(key, () => []).add(f);
    }
    final groups = <RemoteFileGroup>[];
    for (final entry in byKey.entries) {
      final list = entry.value;
      groups.add(
        RemoteFileGroup(
          name: list.first.name,
          size: list.first.size,
          type: list.first.type,
          entries: list,
        ),
      );
    }
    groups.sort((a, b) => a.name.compareTo(b.name));
    state = groups;
  }
}

final remoteFileGroupsProvider =
    NotifierProvider<RemoteFileGroups, List<RemoteFileGroup>>(
      RemoteFileGroups.new,
    );

/// Mengirim perintah kontrol media ke **semua** PC yang menyimpan berkas.
///
/// Ini yang membuat playback sinkron antar PC: tiap PC diseuruh ke posisi
/// yang sama pada waktu yang sama (lihat aksi `playAt`).
class MediaSyncService {
  MediaSyncService(this.ref);

  final Ref ref;

  ConnectionManager get _mgr => ref.read(connectionManagerProvider.notifier);

  /// Kirim `control` untuk satu sumber di satu PC.
  bool sendTo(
    String serverId,
    String fileId, {
    required String action,
    Object? value,
  }) {
    return _mgr.sendTo(
      serverId,
      SignalMessage.control(
        sourceId: 'file:$fileId',
        action: action,
        value: value,
      ),
    );
  }

  /// Kirim `control` ke semua PC dalam [group].
  ///
  /// Mengembalikan jumlah PC yang menerima perintah.
  int sendToGroup(
    RemoteFileGroup group, {
    required String action,
    Object? value,
  }) {
    var sent = 0;
    for (final entry in group.fileIdByServer.entries) {
      if (sendTo(entry.key, entry.value, action: action, value: value)) {
        sent++;
      }
    }
    return sent;
  }

  /// Mulai/pozisi playback serempak di semua PC.
  ///
  /// `epochSeconds` adalah waktu absolut (detik Unix) saat playback harus
  /// mulai. Tiap PC menghitung selisihnya sendiri terhadap jam lokalnya dan
  /// melompat ke posisi yang sesuai — hasilnya semua PC menampilkan bingkai
  /// yang sama pada saat yang sama.
  int playAtGroup(RemoteFileGroup group, {required int epochSeconds}) {
    var sent = 0;
    for (final entry in group.fileIdByServer.entries) {
      if (sendTo(
        entry.key,
        entry.value,
        action: 'playAt',
        value: epochSeconds,
      )) {
        sent++;
      }
    }
    return sent;
  }
}

final mediaSyncServiceProvider = Provider<MediaSyncService>(
  MediaSyncService.new,
);
