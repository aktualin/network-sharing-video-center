import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/stage/stage_status.dart';
import '../../features/upload/upload_service.dart';
import '../theme/app_theme.dart';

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

    final body = ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        FilledButton.icon(
          icon: const Icon(Icons.photo_library_outlined),
          label: Text(_picking ? 'Membuka…' : 'Video / foto dari galeri'),
          onPressed: _picking ? null : () => _pickAndUpload(fromGallery: true),
        ),
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton.icon(
          icon: const Icon(Icons.folder_open_outlined),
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
        if (files.isNotEmpty) ...[
          const Text(
            'File di server',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final f in files) _RemoteFileTile(file: f),
        ],
      ],
    );

    if (widget.embedded) return body;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Kirim File'),
        actions: [
          IconButton(
            tooltip: 'Pilih file',
            onPressed: _picking ? null : _pickAndUpload,
            icon: const Icon(Icons.upload_file),
          ),
        ],
      ),
      body: body,
    );
  }
}

class _TaskTile extends ConsumerWidget {
  const _TaskTile({required this.task});

  final UploadTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (Color color, String status) = switch (task.status) {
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

class _RemoteFileTile extends ConsumerWidget {
  const _RemoteFileTile({required this.file});

  final RemoteFile file;

  /// Kirim permintaan tampil ke PC yang benar.
  ///
  /// Berkas hasil upload di-broadcast tiap server dengan `fileId` sendiri,
  /// jadi `file:<fileId>` hanya dikenal server pembuatnya.
  void _requestShow(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(showRequestProvider.notifier);
    final serverId = file.serverId;
    final sent = serverId != null
        ? notifier.sendTo(serverId, sourceId: file.sourceId, message: file.name)
        : notifier.send(sourceId: file.sourceId, message: file.name);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sent
              ? 'Permintaan tampil dikirim ke operator'
              : 'Belum terhubung ke server',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isImage = file.type == ContentType.image;
    return Card(
      child: ListTile(
        leading: Icon(isImage ? Icons.image_outlined : Icons.movie_outlined),
        title: Text(file.name, style: const TextStyle(fontSize: 13)),
        subtitle: Text(
          '${_formatSize(file.size)}'
          '${file.uploaderDeviceId != null ? ' · dari ${file.uploaderDeviceId}' : ''}',
          style: const TextStyle(fontSize: 11),
        ),
        trailing: TextButton(
          onPressed: () => _requestShow(context, ref),
          child: const Text('Minta tampil'),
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
