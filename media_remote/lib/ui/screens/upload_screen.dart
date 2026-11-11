import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/media/media_sync_service.dart';
import '../../features/stage/stage_status.dart';
import '../../features/upload/upload_service.dart';
import '../theme/app_theme.dart';
import '../theme/responsive.dart';

/// Halaman kirim file ke server (B9.2).
///
/// Pilih file dengan file_picker, lalu upload multipart via HTTP Bearer.
class UploadScreen extends ConsumerStatefulWidget {
  const UploadScreen({super.key, this.embedded = false});

  /// True saat dipakai di dalam tab (tanpa Scaffold/AppBar sendiri).
  final bool embedded;

  @override
  ConsumerState<UploadScreen> createState() => _UploadScreenState();
}

class _UploadScreenState extends ConsumerState<UploadScreen> {
  bool _picking = false;

  static const _allowed = [
    'mp4',
    'mkv',
    'mov',
    'jpg',
    'jpeg',
    'png',
    'webp',
    'mp3',
  ];

  /// [fromGallery] membuka pemilih foto/video galeri, bukan pemilih berkas.
  Future<void> _pickAndUpload({bool fromGallery = false}) async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: fromGallery
            ? 'Pilih video/foto dari galeri'
            : 'Pilih file untuk dikirim',
        type: fromGallery ? FileType.media : FileType.custom,
        allowedExtensions: fromGallery ? null : _allowed,
      );
      if (files.isEmpty) return;
      final file = files.first;
      final path = file.path;
      if (path == null) {
        _toast('File tidak bisa dibaca dari penyimpanan');
        return;
      }
      final task = await ref
          .read(uploadServiceProvider)
          .upload(path, name: file.name);
      if (!mounted) return;
      _toast(switch (task.status) {
        UploadStatus.done => 'Upload selesai: ${task.name}',
        UploadStatus.failed => task.error ?? 'Upload gagal',
        _ => 'Upload selesai',
      });
    } catch (e) {
      if (mounted) _toast('Gagal membuka pemilih file: $e');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final queue = ref.watch(uploadQueueProvider);
    final files = ref.watch(remoteFilesProvider);
    // Kelompok berkas: satu entri UI untuk satu berkas fisik, walau
    // tersimpan di beberapa PC (tiap PC punya fileId sendiri).
    final groups = ref.watch(remoteFileGroupsProvider);

    // Kelompok diperbarui setiap kali daftar file berubah.
    ref.listen<List<RemoteFile>>(remoteFilesProvider, (prev, next) {
      ref.read(remoteFileGroupsProvider.notifier).rebuild(next);
    });
    if (groups.isEmpty && files.isNotEmpty) {
      // Build pertama (listener belum terpasang).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(remoteFileGroupsProvider.notifier).rebuild(files);
      });
    }

    final body = ListView(
      padding: Responsive.pagePadding(context),
      children: [
        FilledButton.icon(
          icon: const Icon(LucideIcons.images),
          label: Text(_picking ? 'Membuka…' : 'Video / foto dari galeri'),
          onPressed: _picking ? null : () => _pickAndUpload(fromGallery: true),
        ),
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton.icon(
          icon: const Icon(LucideIcons.folderOpen),
          label: const Text('Pilih berkas lain'),
          onPressed: _picking ? null : _pickAndUpload,
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Tipe: ${_allowed.join(', ')} — maksimal 2 GB per file.',
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: AppSpacing.lg),
        if (queue.isNotEmpty) ...[
          const Text(
            'Upload berjalan',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final task in queue) _TaskTile(task: task),
          const SizedBox(height: AppSpacing.lg),
        ],
        if (groups.isNotEmpty) ...[
          const Text(
            'File di server',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final g in groups) _RemoteFileGroupTile(group: g),
        ],
      ],
    );

    if (widget.embedded) return body;
    final constrained = Responsive.constrain(body);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Kirim File'),
        actions: [
          IconButton(
            tooltip: 'Pilih file',
            onPressed: _picking ? null : _pickAndUpload,
            icon: const Icon(LucideIcons.fileUp),
          ),
        ],
      ),
      body: constrained,
    );
  }
}

class _TaskTile extends ConsumerWidget {
  const _TaskTile({required this.task});

  final UploadTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (Color color, String status) = switch (task.status) {
      UploadStatus.hashing => (AppColors.textSecondary, 'Checksum'),
      UploadStatus.running => (AppColors.accent, 'Mengirim'),
      UploadStatus.done => (AppColors.success, 'Selesai'),
      UploadStatus.failed => (AppColors.onAir, 'Gagal'),
      UploadStatus.cancelled => (AppColors.textSecondary, 'Dibatalkan'),
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    task.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                Text(status, style: TextStyle(color: color, fontSize: 12)),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            LinearProgressIndicator(
              value: task.status == UploadStatus.done ? 1 : task.progress,
            ),
            if (task.note != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  task.note!,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ),
            if (task.error != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  task.error!,
                  style: const TextStyle(color: AppColors.onAir, fontSize: 11),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Tile satu berkas fisik, beserta jumlah PC yang menyimpannya.
///
/// Satu berkas yang dikirim ke N PC akan tampil **satu kali** di daftar
/// (bukan N kali) — tiap PC menyimpan salinannya dengan `fileId` sendiri,
/// sehingga perintah kontrol dikirim ke semua PC memakai `fileId` masing-masing.
class _RemoteFileGroupTile extends ConsumerWidget {
  const _RemoteFileGroupTile({required this.group});

  final RemoteFileGroup group;

  /// Minta Operator menampilkan berkas ini di **semua** PC yang menyimpan.
  void _requestShow(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(showRequestProvider.notifier);
    var sent = 0;
    for (final entry in group.fileIdByServer.entries) {
      if (notifier.sendTo(
        entry.key,
        sourceId: 'file:${entry.value}',
        message: group.name,
      )) {
        sent++;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sent > 0
              ? 'Permintaan tampil dikirim ke $sent PC'
              : 'Belum terhubung ke server',
        ),
      ),
    );
  }

  /// Mulai playback serempak di semua PC.
  ///
  /// Semua PC diberi waktu mulai absolut yang sama; masing-masing menghitung
  /// selisih terhadap jam lokalnya lalu melompat ke posisi yang sesuai.
  void _playSync(BuildContext context, WidgetRef ref) {
    // Beri waktu 2 detik supaya semua PC sempat menerima perintah.
    final epoch = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 2;
    final sent = ref
        .read(mediaSyncServiceProvider)
        .playAtGroup(group, epochSeconds: epoch);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sent > 0
              ? 'Putar serempak di $sent PC'
              : 'Tidak ada PC yang menerima perintah',
        ),
      ),
    );
  }

  /// Jeda playback di semua PC.
  void _pauseAll(BuildContext context, WidgetRef ref) {
    final sent = ref
        .read(mediaSyncServiceProvider)
        .sendToGroup(group, action: 'pause');
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Dijeda di $sent PC')));
  }

  /// Ulangi dari awal di semua PC.
  void _restartAll(BuildContext context, WidgetRef ref) {
    final sent = ref
        .read(mediaSyncServiceProvider)
        .sendToGroup(group, action: 'playAt', value: 0);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Diulang dari awal di $sent PC')));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isImage = group.type == ContentType.image;
    final isPlayable = group.type != ContentType.image;
    final uploader = group.entries
        .map((e) => e.uploaderDeviceId)
        .firstWhere((e) => e != null, orElse: () => null);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(isImage ? LucideIcons.image : LucideIcons.film),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        group.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                      Text(
                        '${_formatSize(group.size)}'
                        ' · ${group.serverCount} PC'
                        '${uploader != null ? ' · dari $uploader' : ''}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => _requestShow(context, ref),
                  child: const Text('Minta tampil'),
                ),
              ],
            ),
            if (isPlayable) ...[
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(LucideIcons.play, size: 16),
                    label: const Text('Putar serempak'),
                    onPressed: () => _playSync(context, ref),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  IconButton(
                    tooltip: 'Jeda semua PC',
                    onPressed: () => _pauseAll(context, ref),
                    icon: const Icon(LucideIcons.pause, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Ulangi dari awal',
                    onPressed: () => _restartAll(context, ref),
                    icon: const Icon(LucideIcons.rotateCcw, size: 18),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}
