import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_multipart/shelf_multipart.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';

import '../../core/config/config_store.dart';
import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../content/content_registry.dart';
import '../output/output_manager.dart';
import '../stage/stage_actions.dart';
import 'file_store.dart';

/// Hasil autentikasi bearer token.
enum _AuthStatus {
  /// Token valid, device ditemukan, role memenuhi.
  ok,

  /// Token tidak ada / tidak dikenal → 401.
  unauthorized,

  /// Token valid tapi role tidak cukup → 403.
  forbidden,
}

class _AuthResult {
  const _AuthResult.ok(this.connection) : status = _AuthStatus.ok;

  const _AuthResult.unauthorized()
    : status = _AuthStatus.unauthorized,
      connection = null;

  const _AuthResult.forbidden(this.connection) : status = _AuthStatus.forbidden;

  final _AuthStatus status;
  final WsConnection? connection;
}

/// Registry file yang tersimpan di server.
class UploadRegistry extends Notifier<Map<String, StoredFile>> {
  @override
  Map<String, StoredFile> build() {
    ref.keepAlive();
    return {};
  }

  void add(StoredFile f) => state = {...state, f.id: f};

  StoredFile? byId(String id) => state[id];

  /// Hapus file dari registry (file di disk dihapus terpisah).
  bool remove(String id) {
    if (!state.containsKey(id)) return false;
    final next = {...state}..remove(id);
    state = next;
    return true;
  }

  List<StoredFile> sorted() {
    final list = state.values.toList();
    list.sort((a, b) => b.uploadedAt.compareTo(a.uploadedAt));
    return list;
  }
}

final uploadRegistryProvider =
    NotifierProvider<UploadRegistry, Map<String, StoredFile>>(
      UploadRegistry.new,
    );

/// Folder upload di dalam folder data aplikasi.
final uploadDirProvider = FutureProvider<Directory>((ref) async {
  final dir = await ref.watch(appDirProvider.future);
  final uploads = Directory('${dir.path}${Platform.pathSeparator}uploads');
  if (!uploads.existsSync()) uploads.createSync(recursive: true);
  return uploads;
});

/// Layanan HTTP upload: autentikasi Bearer, validasi tipe & ukuran, simpan
/// ke folder khusus, lalu broadcast `file_uploaded`.
class UploadService {
  UploadService(this.ref);

  final Ref ref;
  static const _uuid = Uuid();

  AppLogger get _log => ref.read(loggerProvider.notifier);
  SignalingHub get _hub => ref.read(signalingHubProvider);

  /// Daftarkan route HTTP upload ke router server.
  void installRoutes(Router router) {
    router.post('/api/upload', _handleUpload);
    router.get('/api/files', _handleList);
    router.get('/api/files/<id>', _handleGet);
    router.delete('/api/files/<id>', _handleDelete);
    // Router hanya menerima handler dengan argumen path.
  }

  /// Auto-show berkas di Program (pola YouTube/Web).
  ///
  /// Remote mengunggah berkas ke **semua** PC yang terhubung, jadi setiap PC
  /// menyimpan salinannya sendiri dengan `fileId` sendiri. Menampilkan berkas
  /// di Program membuat tiap PC memutar salinannya → suara file terdengar di
  /// setiap komputer, bukan hanya di PC tempat operator menekan tombol.
  ///
  /// Sumber lama **tidak** ditendang: kalau operator sedang menyiarkan
  /// kamera HP, berkas masuk slot tambahan dan layout menyesuaikan.
  void _autoShow(String sourceId) {
    try {
      ref.read(contentStageActionsProvider).showAdditive(sourceId);
      ref.read(outputManagerProvider.notifier).autoEnable();
    } catch (e) {
      _log.warn(LogSource.upload, 'gagal auto-show berkas: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Autentikasi
  // ---------------------------------------------------------------------------

  /// Token mentah dari header Authorization.
  String _tokenOf(Request request) {
    final header =
        request.headers['authorization'] ?? request.headers['Authorization'];
    if (header == null || !header.toLowerCase().startsWith('bearer ')) {
      return '';
    }
    return header.substring(7).trim();
  }

  /// Ambil device dari header Authorization: Bearer [sessionToken].
  _AuthResult _authenticate(Request request, {bool requireOperator = false}) {
    final token = _tokenOf(request);
    if (token.isEmpty) return const _AuthResult.unauthorized();
    final conn = _hub.byToken(token);
    if (conn == null || conn.deviceId == null) {
      return const _AuthResult.unauthorized();
    }
    if (requireOperator && conn.role != Role.operator) {
      return _AuthResult.forbidden(conn);
    }
    return _AuthResult.ok(conn);
  }

  Response _unauthorized(_AuthResult auth) {
    final forbidden = auth.status == _AuthStatus.forbidden;
    return Response(
      forbidden ? 403 : 401,
      body: jsonEncode({
        'ok': false,
        'error': forbidden ? 'forbidden' : 'unauthorized',
      }),
      headers: {'content-type': 'application/json'},
    );
  }

  // ---------------------------------------------------------------------------
  // Handler
  // ---------------------------------------------------------------------------

  Future<Response> _handleUpload(Request request) async {
    final auth = _authenticate(request);
    if (auth.status != _AuthStatus.ok) return _unauthorized(auth);
    final conn = auth.connection!;

    final form = request.formData();
    if (form == null) {
      return Response.badRequest(
        body: jsonEncode({'ok': false, 'error': 'multipart_required'}),
        headers: {'content-type': 'application/json'},
      );
    }

    String? rawName;
    int size = 0;
    final dir = await ref.read(uploadDirProvider.future);
    final store = FileStore(dir);
    await store.ensureDirectory();

    String? fileId;
    IOSink? sink;
    bool tooLarge = false;
    File? target;

    try {
      await for (final data in form.formData) {
        if (data.name != 'file') continue;
        rawName = data.filename;
        if (rawName == null || rawName.trim().isEmpty) {
          return Response.badRequest(
            body: jsonEncode({'ok': false, 'error': 'filename_required'}),
            headers: {'content-type': 'application/json'},
          );
        }

        final safeName = FileStore.sanitizeFileName(rawName);
        if (!FileStore.isAllowed(safeName)) {
          return Response(
            415,
            body: jsonEncode({
              'ok': false,
              'error': 'unsupported_type',
              'allowed': FileStore.allowedExtensions.toList()..sort(),
            }),
            headers: {'content-type': 'application/json'},
          );
        }

        fileId = _uuid.v4();
        final storedName = FileStore.storedNameFor(fileId, safeName);
        target = store.fileFor(
          StoredFile(
            id: fileId,
            name: safeName,
            storedName: storedName,
            size: 0,
            type: FileStore.contentTypeOf(safeName),
            uploadedAt: DateTime.now(),
          ),
        );
        sink = target.openWrite();

        await for (final chunk in data.part) {
          size += chunk.length;
          if (size > FileStore.maxUploadBytes) {
            tooLarge = true;
            break;
          }
          sink.add(chunk);
        }
        await sink.flush();
        await sink.close();
        sink = null;
        break;
      }
    } catch (e) {
      await sink?.close();
      if (target != null && target.existsSync()) target.deleteSync();
      _log.error(LogSource.upload, 'upload gagal: $e');
      return Response.internalServerError(
        body: jsonEncode({'ok': false, 'error': 'internal'}),
        headers: {'content-type': 'application/json'},
      );
    }

    if (tooLarge) {
      if (target != null && target.existsSync()) target.deleteSync();
      _log.warn(LogSource.upload, 'upload ditolak: ukuran melebihi 2 GB');
      return Response(
        413,
        body: jsonEncode({'ok': false, 'error': 'too_large'}),
        headers: {'content-type': 'application/json'},
      );
    }

    if (fileId == null || target == null) {
      return Response.badRequest(
        body: jsonEncode({'ok': false, 'error': 'file_field_required'}),
        headers: {'content-type': 'application/json'},
      );
    }

    final stored = StoredFile(
      id: fileId,
      name: FileStore.sanitizeFileName(rawName ?? 'file'),
      storedName: FileStore.storedNameFor(fileId, rawName ?? 'file'),
      size: size,
      type: FileStore.contentTypeOf(rawName ?? 'file'),
      uploadedAt: DateTime.now(),
      uploaderDeviceId: conn.deviceId,
    );

    ref.read(uploadRegistryProvider.notifier).add(stored);
    ref
        .read(contentRegistryProvider.notifier)
        .addFile(
          fileId: stored.id,
          type: stored.type,
          title: stored.name,
          size: stored.size,
          thumbnailUrl: '/api/files/${stored.id}',
        );
    _autoShow(stored.sourceId);
    _hub.broadcast(
      SignalMessage.fileUploaded(
        fileId: stored.id,
        name: stored.name,
        size: stored.size,
        type: stored.type,
        uploaderDeviceId: stored.uploaderDeviceId,
      ),
    );
    _log.info(
      LogSource.upload,
      'file diterima: ${stored.name} (${stored.size} byte)',
    );

    return Response.ok(
      jsonEncode({
        'ok': true,
        'fileId': stored.id,
        'name': stored.name,
        'size': stored.size,
        'type': stored.type.name,
      }),
      headers: {'content-type': 'application/json'},
    );
  }

  Response _handleList(Request request) {
    final auth = _authenticate(request);
    if (auth.status != _AuthStatus.ok) return _unauthorized(auth);
    final files = ref.read(uploadRegistryProvider.notifier).sorted();
    return Response.ok(
      jsonEncode({'ok': true, 'files': files.map((f) => f.toJson()).toList()}),
      headers: {'content-type': 'application/json'},
    );
  }

  Future<Response> _handleGet(Request request, String id) async {
    final auth = _authenticate(request);
    if (auth.status != _AuthStatus.ok) return _unauthorized(auth);
    final stored = ref.read(uploadRegistryProvider.notifier).byId(id);
    if (stored == null) {
      return Response(
        404,
        body: jsonEncode({'ok': false, 'error': 'not_found'}),
        headers: {'content-type': 'application/json'},
      );
    }
    final dir = await ref.read(uploadDirProvider.future);
    final file = FileStore(dir).fileFor(stored);
    if (!file.existsSync()) {
      return Response(
        404,
        body: jsonEncode({'ok': false, 'error': 'not_found'}),
        headers: {'content-type': 'application/json'},
      );
    }
    return Response.ok(
      file.openRead(),
      headers: {
        'content-type': stored.type == ContentType.image
            ? 'image/*'
            : 'application/octet-stream',
        'content-length': '${file.lengthSync()}',
      },
    );
  }

  Future<Response> _handleDelete(Request request, String id) async {
    final auth = _authenticate(request, requireOperator: true);
    if (auth.status != _AuthStatus.ok) return _unauthorized(auth);
    final registry = ref.read(uploadRegistryProvider.notifier);
    final stored = registry.byId(id);
    if (stored == null) {
      return Response(
        404,
        body: jsonEncode({'ok': false, 'error': 'not_found'}),
        headers: {'content-type': 'application/json'},
      );
    }
    final dir = await ref.read(uploadDirProvider.future);
    final file = FileStore(dir).fileFor(stored);
    if (file.existsSync()) {
      try {
        file.deleteSync();
      } catch (e) {
        _log.warn(LogSource.upload, 'gagal hapus file $id: $e');
      }
    }
    registry.remove(id);
    ref.read(contentRegistryProvider.notifier).remove(stored.sourceId);
    _log.info(LogSource.upload, 'file dihapus: ${stored.name}');
    return Response.ok(
      jsonEncode({'ok': true, 'fileId': id}),
      headers: {'content-type': 'application/json'},
    );
  }
}

final uploadServiceProvider = Provider<UploadService>((ref) {
  final s = UploadService(ref);
  ref.onDispose(() {});
  return s;
});
