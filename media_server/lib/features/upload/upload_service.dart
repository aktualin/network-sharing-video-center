import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nsvc_shared/nsvc_shared.dart'
    show Sha256Accumulator, isSha256Hex;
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
import 'pull_token_store.dart';
import 'upload_chain.dart';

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

  /// Daftarkan berkas ke registry konten lalu tampilkan di Program.
  ///
  /// Dipakai jalur upload HTTP **dan** tarik berantai (Stage 5) supaya
  /// keduanya berperilaku sama: berkas yang diterima langsung bisa diputar.
  void publish(StoredFile stored) {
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
    String? checksumField;
    var chainRequested = false;
    var fileSeen = false;
    var missingFileName = false;
    var unsupportedType = false;
    // Hash dihitung saat byte ditulis — tidak perlu membaca berkas ulang.
    final hash = Sha256Accumulator();

    try {
      await for (final data in form.formData) {
        // Field teks (checksum/chain) bisa datang sebelum atau sesudah file.
        if (data.filename == null) {
          final value = await data.part.readString();
          if (data.name == 'checksum') {
            checksumField = value.trim();
          } else if (data.name == 'chain') {
            chainRequested = value.trim() == '1';
          }
          continue;
        }

        if (data.name != 'file' || fileSeen) {
          // Hanya satu berkas per request; buang bagian file lain.
          await data.part.drain<void>();
          continue;
        }
        fileSeen = true;

        final raw = data.filename;
        if (raw == null || raw.trim().isEmpty) {
          missingFileName = true;
          await data.part.drain<void>();
          continue;
        }
        rawName = raw;

        final safeName = FileStore.sanitizeFileName(raw);
        if (!FileStore.isAllowed(safeName)) {
          unsupportedType = true;
          await data.part.drain<void>();
          continue;
        }

        fileId = _uuid.v4();
        final id = fileId;
        target = store.fileFor(
          StoredFile(
            id: id,
            name: safeName,
            storedName: FileStore.storedNameFor(id, safeName),
            size: 0,
            type: FileStore.contentTypeOf(safeName),
            uploadedAt: DateTime.now(),
          ),
        );
        final out = target.openWrite();
        sink = out;

        await for (final chunk in data.part) {
          size += chunk.length;
          if (size > FileStore.maxUploadBytes) {
            tooLarge = true;
            break;
          }
          out.add(chunk);
          hash.add(chunk);
        }
        await out.flush();
        await out.close();
        sink = null;
        // Terlalu besar: jangan baca sisa body, langsung balas 413.
        if (tooLarge) break;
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

    if (missingFileName) {
      return Response.badRequest(
        body: jsonEncode({'ok': false, 'error': 'filename_required'}),
        headers: {'content-type': 'application/json'},
      );
    }

    if (unsupportedType) {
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

    final targetFile = target;
    final id = fileId;
    final computed = hash.close();

    if (checksumField != null && !isSha256Hex(checksumField)) {
      if (targetFile.existsSync()) targetFile.deleteSync();
      return Response.badRequest(
        body: jsonEncode({'ok': false, 'error': 'bad_checksum'}),
        headers: {'content-type': 'application/json'},
      );
    }
    if (checksumField != null && checksumField != computed) {
      if (targetFile.existsSync()) targetFile.deleteSync();
      _log.warn(
        LogSource.upload,
        'checksum ${rawName ?? 'file'} tidak cocok: '
        '$checksumField != $computed — berkas dihapus',
      );
      return Response(
        400,
        body: jsonEncode({
          'ok': false,
          'error': 'checksum_mismatch',
          'checksum': computed,
        }),
        headers: {'content-type': 'application/json'},
      );
    }

    final safeName = FileStore.sanitizeFileName(rawName ?? 'file');
    final stored = StoredFile(
      id: id,
      name: safeName,
      storedName: FileStore.storedNameFor(id, safeName),
      size: size,
      type: FileStore.contentTypeOf(safeName),
      uploadedAt: DateTime.now(),
      uploaderDeviceId: conn.deviceId,
      checksum: computed,
    );

    ref.read(uploadRegistryProvider.notifier).add(stored);
    publish(stored);
    final chainedTo = ref
        .read(uploadChainProvider)
        .afterLocalUpload(stored, chain: chainRequested);

    _log.info(
      LogSource.upload,
      'file diterima: ${stored.name} (${stored.size} byte, '
      'sha256 ${computed.substring(0, 12)}…)',
    );

    return Response.ok(
      jsonEncode({
        'ok': true,
        'fileId': stored.id,
        'name': stored.name,
        'size': stored.size,
        'type': stored.type.name,
        'checksum': stored.checksum,
        'chain': chainedTo > 0,
        'childCount': chainedTo,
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
    var allowed = auth.status == _AuthStatus.ok;
    if (!allowed) {
      // PC yang menarik berkas berantai tidak punya `sessionToken` HP. Ia
      // memakai token per-berkas dari `file_uploaded{pullToken}`.
      allowed = ref
          .read(pullTokenStoreProvider)
          .allows(request.headers['x-nsvc-pull-token'], id);
    }
    if (!allowed) return _unauthorized(auth);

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

    final total = file.lengthSync();
    final range = parseRangeHeader(request.headers['range'], total);
    final headers = <String, String>{
      'content-type': stored.type == ContentType.image
          ? 'image/*'
          : 'application/octet-stream',
      'accept-ranges': 'bytes',
      if (stored.checksum != null) 'x-nsvc-checksum': stored.checksum!,
    };

    switch (range.status) {
      case RangeParse.unsatisfiable:
        headers['content-range'] = 'bytes */$total';
        return Response(416, headers: headers);
      case RangeParse.ok:
        headers['content-range'] = 'bytes ${range.start}-${range.end}/$total';
        headers['content-length'] = '${range.end - range.start + 1}';
        return Response(
          206,
          body: file.openRead(range.start, range.end + 1),
          headers: headers,
        );
      case RangeParse.none:
        headers['content-length'] = '$total';
        return Response.ok(file.openRead(), headers: headers);
    }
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
    // Token tarik untuk berkas ini tidak boleh lagi berlaku.
    ref.read(pullTokenStoreProvider).revoke(id);
    _log.info(LogSource.upload, 'file dihapus: ${stored.name}');
    return Response.ok(
      jsonEncode({'ok': true, 'fileId': id}),
      headers: {'content-type': 'application/json'},
    );
  }
}

final uploadServiceProvider = Provider<UploadService>((ref) {
  final s = UploadService(ref);
  // Route HTTP memegang instance ini sepanjang umur server; jangan sampai
  // provider di-dispose saat tidak ada listener.
  ref.keepAlive();
  ref.onDispose(() {});
  return s;
});

/// Status hasil parse header `Range`.
enum RangeParse {
  /// Tidak ada / tidak bisa dipahami → kirim seluruh berkas.
  none,

  /// Range sah → 206 Partial Content.
  ok,

  /// Awal range di luar ukuran berkas → 416.
  unsatisfiable,
}

/// Parse satu header `Range: bytes=...` untuk berkas berukuran [size].
///
/// Hanya single-range yang didukung; header multi-range/malformed diabaikan
/// dan berkas dikirim penuh (lebih aman daripada menebak). Fungsi murni
/// supaya bisa diuji tanpa HTTP.
({RangeParse status, int start, int end}) parseRangeHeader(
  String? header,
  int size,
) {
  const none = (status: RangeParse.none, start: 0, end: 0);
  if (header == null || header.trim().isEmpty || size <= 0) return none;

  final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(header.trim());
  if (match == null) return none;
  final rawStart = match.group(1)!;
  final rawEnd = match.group(2)!;
  if (rawStart.isEmpty && rawEnd.isEmpty) return none;

  int start;
  int end;
  if (rawStart.isEmpty) {
    // Suffix range: N byte terakhir.
    final suffix = int.tryParse(rawEnd);
    if (suffix == null || suffix <= 0) return none;
    start = size - suffix;
    if (start < 0) start = 0;
    end = size - 1;
  } else {
    final parsedStart = int.tryParse(rawStart);
    if (parsedStart == null) return none;
    start = parsedStart;
    if (rawEnd.isEmpty) {
      end = size - 1;
    } else {
      final parsedEnd = int.tryParse(rawEnd);
      if (parsedEnd == null) return none;
      end = parsedEnd >= size ? size - 1 : parsedEnd;
    }
  }

  if (start >= size || start > end) {
    return (status: RangeParse.unsatisfiable, start: 0, end: 0);
  }
  return (status: RangeParse.ok, start: start, end: end);
}
