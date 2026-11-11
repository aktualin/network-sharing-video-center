import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nsvc_shared/nsvc_shared.dart' show sha256File;

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../signaling/connection_manager.dart';
import '../signaling/server_connection.dart';
import '../webrtc/hub_selector.dart';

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
    this.checksum,
    this.note,
  });

  final String id;
  final String name;
  final int size;
  final int sent;
  final UploadStatus status;
  final String? error;
  final String? fileId;

  /// SHA-256 isi berkas (hex huruf kecil). Dihitung sekali di HP sebelum
  /// upload supaya server/node bisa memverifikasi tanpa saling percaya.
  final String? checksum;

  /// Keterangan cara berkas dikirim: langsung ke N PC, atau lewat hub.
  final String? note;

  double get progress => size <= 0 ? 0 : (sent / size).clamp(0.0, 1.0);

  UploadTask copyWith({
    int? sent,
    UploadStatus? status,
    String? error,
    String? fileId,
    String? checksum,
    String? note,
    bool clearNote = false,
  }) => UploadTask(
    id: id,
    name: name,
    size: size,
    sent: sent ?? this.sent,
    status: status ?? this.status,
    error: error ?? this.error,
    fileId: fileId ?? this.fileId,
    checksum: checksum ?? this.checksum,
    note: clearNote ? null : (note ?? this.note),
  );
}

enum UploadStatus {
  /// Membaca berkas untuk menghitung SHA-256 sebelum dikirim.
  hashing,
  running,
  done,
  failed,
  cancelled,
}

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
    this.checksum,
    this.sourceHubId,
  });

  final String fileId;
  final String name;
  final int size;
  final ContentType type;

  /// PC yang menyimpan berkas ini (`host:port`). Null untuk data lama.
  final String? serverId;

  final String? uploaderDeviceId;

  /// SHA-256 isi berkas (hex huruf kecil). Null untuk server versi lama.
  ///
  /// Dipakai untuk mengenali berkas fisik yang sama di beberapa PC — lebih
  /// andal daripada nama + ukuran.
  final String? checksum;

  /// `host:port` hub asal rantai; null bila berkas masuk lewat mesh.
  final String? sourceHubId;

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
    checksum: payload['checksum'] as String?,
    sourceHubId: payload['sourceHubId'] as String?,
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

/// Cara satu berkas dikirim ke PC.
enum UploadMode {
  /// Kirim HTTP ke setiap PC (perilaku v1/v2, dipakai bila rantai belum siap).
  mesh,

  /// Upload sekali ke hub; hub menyebarkannya mengikuti tree (Stage 5).
  chain,
}

/// Rencana tujuan upload satu berkas.
class UploadPlan {
  const UploadPlan({
    required this.mode,
    required this.targets,
    this.hubId,
    this.reason,
  });

  final UploadMode mode;

  /// `serverId` yang harus menerima HTTP upload dari HP.
  final List<String> targets;

  /// Hub tujuan (hanya terisi saat [mode] = chain).
  final String? hubId;

  /// Alasan jatuh ke mesh — untuk log/UI, bukan untuk logika.
  final String? reason;

  bool get isChain => mode == UploadMode.chain;

  @override
  String toString() =>
      'UploadPlan(${mode.name}, targets: $targets, reason: ${reason ?? '-'})';
}

/// Putuskan tujuan upload: satu kali ke hub, atau ke semua PC.
///
/// Syarat chain sengaja ketat: **semua** PC yang terhubung harus mengumumkan
/// `server_info.chainUpload`, hub harus menyatakan tree-nya lengkap
/// (`topology_update.chainUpload`) dan sudah punya anak. Bila salah satu
/// tidak terpenuhi, berkas akan hilang di PC yang belum bisa menariknya,
/// jadi lebih aman mengirim langsung (mesh). Fungsi murni supaya bisa diuji.
UploadPlan planUploadTargets({
  required List<String> connected,
  required Map<String, bool> supportsChain,
  String? hubId,
  bool hubChainReady = false,
  List<String> hubChildIds = const [],
}) {
  final targets = [...connected]..sort();

  if (targets.isEmpty) {
    return const UploadPlan(
      mode: UploadMode.mesh,
      targets: [],
      reason: 'belum terhubung ke PC',
    );
  }
  if (targets.length < 2) {
    // Satu PC: chain tidak memberi keuntungan dan menambah syarat.
    return UploadPlan(
      mode: UploadMode.mesh,
      targets: targets,
      reason: 'hanya satu PC terhubung',
    );
  }
  if (hubId == null || !targets.contains(hubId)) {
    return UploadPlan(
      mode: UploadMode.mesh,
      targets: targets,
      reason: 'relay tidak aktif',
    );
  }
  if (!hubChainReady) {
    return UploadPlan(
      mode: UploadMode.mesh,
      targets: targets,
      reason: 'hub belum menyatakan rantai siap',
    );
  }
  if (hubChildIds.isEmpty) {
    return UploadPlan(
      mode: UploadMode.mesh,
      targets: targets,
      reason: 'hub belum punya anak',
    );
  }
  final legacy = targets.where((id) => supportsChain[id] != true).toList();
  if (legacy.isNotEmpty) {
    return UploadPlan(
      mode: UploadMode.mesh,
      targets: targets,
      reason: 'PC versi lama: ${legacy.join(', ')}',
    );
  }
  return UploadPlan(mode: UploadMode.chain, targets: [hubId], hubId: hubId);
}

/// Layanan upload file dari HP ke server via HTTP Bearer token.
class UploadService {
  UploadService(this.ref);

  final Ref ref;

  AppLogger get _log => ref.read(appLoggerProvider);

  /// Upload satu file ke PC.
  ///
  /// Bila rantai siap (Stage 5), file dikirim **sekali** ke hub lalu hub
  /// menyebarkannya ke tree. Selain itu file dikirim langsung ke setiap PC
  /// (mesh). Bila hub menolak menyebarkan, sisa PC dikirimi langsung supaya
  /// tidak ada PC yang kehilangan berkas.
  ///
  /// [onProgress] memberi byte terkirim & total dari upload pertama —
  /// progress agregat tidak praktis karena tiap PC bisa beda kecepatan.
  Future<UploadTask> upload(
    String path, {
    String? name,
    void Function(int sent, int total)? onProgress,
  }) async {
    final file = File(path);
    final fileName = name ?? file.uri.pathSegments.last;
    final size = await file.length();
    final id = 'u${DateTime.now().microsecondsSinceEpoch}';
    final queue = ref.read(uploadQueueProvider.notifier);

    // Status hashing terlihat di UI: berkas 500 MB butuh waktu sebelum byte
    // pertama terkirim, dan tanpa status ini terlihat seperti hang.
    final hashing = UploadTask(
      id: id,
      name: fileName,
      size: size,
      status: UploadStatus.hashing,
      note: 'Menghitung checksum…',
    );
    queue.add(hashing);

    String checksum;
    try {
      checksum = await sha256File(file);
    } catch (e) {
      final failed = hashing.copyWith(
        status: UploadStatus.failed,
        error: 'Gagal membaca berkas: $e',
      );
      queue.update(id, (_) => failed);
      _log.error(LogSource.upload, 'checksum $fileName gagal: $e');
      return failed;
    }

    final mgr = ref.read(connectionManagerProvider.notifier);
    final connections = mgr.activeConnections
        .where((c) => c.sessionToken != null)
        .toList();

    if (connections.isEmpty) {
      final failed = hashing.copyWith(
        status: UploadStatus.failed,
        error: 'Belum terhubung ke server',
        checksum: checksum,
      );
      queue.update(id, (_) => failed);
      _log.warn(LogSource.upload, 'upload dibatalkan: belum terhubung');
      return failed;
    }

    final byId = <String, ServerConnection>{
      for (final c in connections) c.serverId: c,
    };
    final hubState = ref.read(hubSelectorProvider);
    final plan = planUploadTargets(
      connected: byId.keys.toList(),
      supportsChain: mgr.chainSupportByServer,
      hubId: hubState.hubServerId,
      hubChainReady: hubState.chainUpload,
      hubChildIds: hubState.childIds,
    );

    final running = hashing.copyWith(
      status: UploadStatus.running,
      note: plan.isChain
          ? 'Mengirim ke hub — akan disebar ke PC lain'
          : 'Mengirim ke ${plan.targets.length} PC',
    );
    queue.update(id, (_) => running);
    if (!plan.isChain) {
      _log.info(
        LogSource.upload,
        'upload $fileName langsung ke ${plan.targets.length} PC '
        '(${plan.reason ?? 'mesh'})',
      );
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
    final done = <String>{};
    final pending = <String>[...plan.targets];
    String? chainNote;
    var chainFallback = false;

    /// Kirim langsung ke PC yang belum menerima berkas (fallback / mesh).
    void queueRemaining(String hubServerId) {
      for (final other in byId.keys) {
        if (other == hubServerId) continue;
        if (done.contains(other) || pending.contains(other)) continue;
        pending.add(other);
      }
    }

    while (pending.isNotEmpty) {
      final serverId = pending.removeAt(0);
      final conn = byId[serverId];
      if (conn == null) {
        errors.add('$serverId: koneksi sudah terputus');
        continue;
      }
      final isChainHop = plan.isChain && serverId == plan.hubId;
      try {
        final base = Uri.parse('http://${conn.host}:${conn.port}');
        final form = FormData.fromMap({
          'file': await MultipartFile.fromFile(path, filename: fileName),
          // Server menghitung ulang dan menolak bila tidak sama.
          'checksum': checksum,
          if (isChainHop) 'chain': '1',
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
                  queue.update(id, (t) => t.copyWith(sent: sent));
                  onProgress?.call(sent, total);
                }
              : null,
        );

        final data = res.data ?? const <String, dynamic>{};
        firstFileId ??= data['fileId'] as String?;
        final serverChecksum = data['checksum'] as String?;
        if (serverChecksum != null && serverChecksum != checksum) {
          _log.warn(
            LogSource.upload,
            'checksum server $serverId berbeda dari HP: '
            '$serverChecksum != $checksum',
          );
        }
        done.add(serverId);

        if (isChainHop) {
          final children = (data['childCount'] as num?)?.toInt() ?? 0;
          if (data['chain'] == true) {
            chainNote = children > 0
                ? 'Dikirim ke hub — disebar ke $children PC'
                : 'Diterima hub (belum ada anak untuk disebar)';
          } else {
            // Hub menerima tapi tidak menyebarkan (tree belum lengkap).
            chainFallback = true;
            queueRemaining(serverId);
          }
        }

        _log.info(
          LogSource.upload,
          'upload ke ${conn.host}:${conn.port} selesai: $fileName'
          '${isChainHop ? ' (rantai)' : ''}',
        );
      } on DioException catch (e) {
        final message = switch (e.response?.statusCode) {
          400 => 'Berkas ditolak (checksum tidak cocok)',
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
        // Hub gagal menerima: kirim langsung ke PC lain daripada kehilangan
        // berkas sama sekali.
        if (isChainHop) {
          chainFallback = true;
          queueRemaining(serverId);
        }
      } catch (e) {
        errors.add('${conn.host}:${conn.port}: $e');
        _log.error(
          LogSource.upload,
          'upload ke ${conn.host}:${conn.port} gagal: $e',
        );
        if (isChainHop) {
          chainFallback = true;
          queueRemaining(serverId);
        }
      }
    }

    if (done.isNotEmpty) {
      final note =
          chainNote ??
          (chainFallback
              ? 'Rantai belum siap — dikirim langsung ke ${done.length} PC'
              : 'Dikirim langsung ke ${done.length} PC');
      final finished = running.copyWith(
        status: UploadStatus.done,
        sent: size,
        fileId: firstFileId,
        checksum: checksum,
        note: note,
      );
      queue.update(id, (_) => finished);
      if (errors.isNotEmpty) {
        _log.warn(
          LogSource.upload,
          'upload sebagian gagal: ${errors.join('; ')}',
        );
      }
      return finished;
    }

    final failed = running.copyWith(
      status: UploadStatus.failed,
      error: errors.join('; '),
      checksum: checksum,
      clearNote: true,
    );
    queue.update(id, (_) => failed);
    return failed;
  }
}

final uploadServiceProvider = Provider<UploadService>(
  (ref) => UploadService(ref),
);
