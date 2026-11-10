import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../signaling/connection_manager.dart';

/// Status satu proses upload.
class UploadTask {
  const UploadTask({
    required this.id,
    required this.name,
    required this.size,
    this.sent = 0,
    this.status = UploadStatus.running,
    this.error,
    this.fileId,
  });

  final String id;
  final String name;
  final int size;
  final int sent;
  final UploadStatus status;
  final String? error;
  final String? fileId;

  double get progress => size <= 0 ? 0 : (sent / size).clamp(0.0, 1.0);

  UploadTask copyWith({
    int? sent,
    UploadStatus? status,
    String? error,
    String? fileId,
  }) => UploadTask(
    id: id,
    name: name,
    size: size,
    sent: sent ?? this.sent,
    status: status ?? this.status,
    error: error ?? this.error,
    fileId: fileId ?? this.fileId,
  );
}

enum UploadStatus { running, done, failed, cancelled }

/// Daftar task upload yang sedang berjalan / selesai.
class UploadQueue extends Notifier<List<UploadTask>> {
  @override
  List<UploadTask> build() => const [];

  void add(UploadTask t) => state = [...state, t];

  void update(String id, UploadTask Function(UploadTask) fn) {
    state = [
      for (final t in state)
        if (t.id == id) fn(t) else t,
    ];
  }

  void remove(String id) => state = state.where((t) => t.id != id).toList();
}

final uploadQueueProvider = NotifierProvider<UploadQueue, List<UploadTask>>(
  UploadQueue.new,
);

/// File yang di-broadcast server lewat `file_uploaded`.
///
/// Tiap server menyimpan salinannya sendiri dengan `fileId` sendiri, jadi
/// satu berkas fisik bisa punya beberapa `fileId` — satu per PC. Karena itu
/// [serverId] ikut disimpan agar permintaan tampil dikirim ke PC yang tepat.
class RemoteFile {
  const RemoteFile({
    required this.fileId,
    required this.name,
    required this.size,
    required this.type,
    this.serverId,
    this.uploaderDeviceId,
  });

  final String fileId;
  final String name;
  final int size;
  final ContentType type;

  /// PC yang menyimpan berkas ini (`host:port`). Null untuk data lama.
  final String? serverId;

  final String? uploaderDeviceId;

  String get sourceId => 'file:$fileId';

  factory RemoteFile.fromPayload(
    Map<String, dynamic> payload, {
    String? serverId,
  }) => RemoteFile(
    fileId: payload['fileId'] as String? ?? '',
    name: payload['name'] as String? ?? 'file',
    size: (payload['size'] as num?)?.toInt() ?? 0,
    type: ContentType.fromWire(payload['type'] as String?) ?? ContentType.file,
    serverId: serverId,
    uploaderDeviceId: payload['uploaderDeviceId'] as String?,
  );
}

/// Daftar file yang diketahui remote (dari broadcast server).
class RemoteFiles extends Notifier<List<RemoteFile>> {
  @override
  List<RemoteFile> build() => const [];

  void apply(SignalMessage msg, {String? serverId}) {
    final f = RemoteFile.fromPayload(msg.payload, serverId: serverId);
    if (f.fileId.isEmpty) return;
    state = [f, ...state.where((e) => e.fileId != f.fileId)];
  }
}

final remoteFilesProvider = NotifierProvider<RemoteFiles, List<RemoteFile>>(
  RemoteFiles.new,
);

/// Layanan upload file dari HP ke server via HTTP Bearer token.
class UploadService {
  UploadService(this.ref);

  final Ref ref;

  AppLogger get _log => ref.read(appLoggerProvider);

  /// Upload satu file ke **semua** PC terhubung. [onProgress] memberi byte
  /// terkirim & total (dari upload pertama — progress agregat tidak praktis
  /// karena tiap PC bisa beda kecepatan).
  Future<UploadTask> upload(
    String path, {
    String? name,
    void Function(int sent, int total)? onProgress,
  }) async {
    final file = File(path);
    final fileName = name ?? file.uri.pathSegments.last;
    final size = await file.length();
    final id = 'u${DateTime.now().microsecondsSinceEpoch}';

    final task = UploadTask(id: id, name: fileName, size: size);
    ref.read(uploadQueueProvider.notifier).add(task);

    final mgr = ref.read(connectionManagerProvider.notifier);
    final connections = mgr.activeConnections
        .where((c) => c.sessionToken != null)
        .toList();

    if (connections.isEmpty) {
      final failed = task.copyWith(
        status: UploadStatus.failed,
        error: 'Belum terhubung ke server',
      );
      ref.read(uploadQueueProvider.notifier).update(id, (_) => failed);
      _log.warn(LogSource.upload, 'upload dibatalkan: belum terhubung');
      return failed;
    }

    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(minutes: 30),
        sendTimeout: const Duration(minutes: 30),
      ),
    );

    String? firstFileId;
    final errors = <String>[];

    for (final conn in connections) {
      try {
        final base = Uri.parse('http://${conn.host}:${conn.port}');
        final form = FormData.fromMap({
          'file': await MultipartFile.fromFile(path, filename: fileName),
        });

        final res = await dio.post<Map<String, dynamic>>(
          '${base.toString()}/api/upload',
          data: form,
          options: Options(
            headers: {'authorization': 'Bearer ${conn.sessionToken}'},
            contentType: 'multipart/form-data',
          ),
          onSendProgress: firstFileId == null
              ? (sent, total) {
                  ref
                      .read(uploadQueueProvider.notifier)
                      .update(id, (t) => t.copyWith(sent: sent));
                  onProgress?.call(sent, total);
                }
              : null,
        );

        final data = res.data ?? const <String, dynamic>{};
        firstFileId ??= data['fileId'] as String?;
        _log.info(
          LogSource.upload,
          'upload ke ${conn.host}:${conn.port} selesai: $fileName',
        );
      } on DioException catch (e) {
        final message = switch (e.response?.statusCode) {
          401 => 'Token tidak valid',
          403 => 'Tidak diizinkan',
          413 => 'File terlalu besar (maks 2 GB)',
          415 => 'Tipe file tidak didukung',
          _ => 'Gagal upload: ${e.message ?? e.type.name}',
        };
        errors.add('${conn.host}:${conn.port}: $message');
        _log.error(
          LogSource.upload,
          'upload ke ${conn.host}:${conn.port} gagal: $message',
        );
      } catch (e) {
        errors.add('${conn.host}:${conn.port}: $e');
        _log.error(
          LogSource.upload,
          'upload ke ${conn.host}:${conn.port} gagal: $e',
        );
      }
    }

    if (firstFileId != null) {
      final done = task.copyWith(
        status: UploadStatus.done,
        sent: size,
        fileId: firstFileId,
      );
      ref.read(uploadQueueProvider.notifier).update(id, (_) => done);
      if (errors.isNotEmpty) {
        _log.warn(
          LogSource.upload,
          'upload sebagian gagal: ${errors.join('; ')}',
        );
      }
      return done;
    }

    final failed = task.copyWith(
      status: UploadStatus.failed,
      error: errors.join('; '),
    );
    ref.read(uploadQueueProvider.notifier).update(id, (_) => failed);
    return failed;
  }
}

final uploadServiceProvider = Provider<UploadService>(
  (ref) => UploadService(ref),
);
