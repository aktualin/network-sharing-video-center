import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nsvc_shared/nsvc_shared.dart'
    show HubEndpoint, isSha256Hex, sha256File;
import 'package:uuid/uuid.dart';

import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../relay/relay_manager.dart';
import 'file_store.dart';
import 'pull_token_store.dart';
import 'upload_service.dart';

/// Hasil satu tarikan berkas berantai yang sudah lolos verifikasi checksum.
class ChainDownloadResult {
  const ChainDownloadResult({
    required this.partFile,
    required this.size,
    required this.checksum,
  });

  /// Berkas `.part` lengkap di folder upload (belum diberi nama final).
  final File partFile;
  final int size;
  final String checksum;
}

/// Kegagalan tarik berantai dengan pesan yang bisa dibaca operator.
class ChainDownloadException implements Exception {
  const ChainDownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Respons HTTP minimal yang dibutuhkan [ChainDownloader].
class ChainHttpResponse {
  const ChainHttpResponse({
    required this.statusCode,
    required this.body,
    this.contentLength,
    this.contentRange,
    this.checksum,
  });

  final int statusCode;
  final Stream<List<int>> body;
  final int? contentLength;
  final String? contentRange;

  /// Nilai header `x-nsvc-checksum` dari server, bila ada.
  final String? checksum;
}

/// Transport HTTP yang bisa diganti di test (tanpa membuka socket).
abstract interface class ChainHttpGet {
  Future<ChainHttpResponse> get(
    Uri url, {
    required Map<String, String> headers,
  });
}

/// Implementasi default memakai `HttpClient` Dart.
class HttpClientChainGet implements ChainHttpGet {
  HttpClientChainGet({HttpClient? client})
    : _client =
          client ??
          (HttpClient()
            ..autoUncompress = false
            ..connectionTimeout = const Duration(seconds: 10)
            ..idleTimeout = const Duration(minutes: 5));

  final HttpClient _client;

  @override
  Future<ChainHttpResponse> get(
    Uri url, {
    required Map<String, String> headers,
  }) async {
    final request = await _client.getUrl(url);
    for (final entry in headers.entries) {
      request.headers.set(entry.key, entry.value);
    }
    final response = await request.close();
    return ChainHttpResponse(
      statusCode: response.statusCode,
      body: response,
      contentLength: response.contentLength >= 0
          ? response.contentLength
          : null,
      contentRange: response.headers.value('content-range'),
      checksum: response.headers.value('x-nsvc-checksum'),
    );
  }

  void close() => _client.close(force: true);
}

/// Menarik satu berkas dari induk dengan resume `Range:` + verifikasi SHA-256.
///
/// Murni terhadap Riverpod dan bisa diuji dengan [ChainHttpGet] palsu.
class ChainDownloader {
  ChainDownloader({
    required this.uploadDir,
    required this.fileId,
    required this.size,
    required this.checksum,
    required this.host,
    required this.port,
    required this.pullToken,
    ChainHttpGet? http,
  }) : _http = http ?? HttpClientChainGet();

  final Directory uploadDir;
  final String fileId;
  final int size;
  final String checksum;
  final String host;
  final int port;
  final String pullToken;
  final ChainHttpGet _http;

  Uri get url {
    final safeHost = host.contains(':') ? '[$host]' : host;
    return Uri.parse('http://$safeHost:$port/api/files/$fileId');
  }

  /// Berkas sementara; namanya stabil supaya resume setelah putus jaringan
  /// menemukan byte yang sudah diterima.
  File get partFile {
    final safe = fileId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return File('${uploadDir.path}${Platform.pathSeparator}$safe.part');
  }

  /// Jalankan tarikan. Bila `.part` sudah ada, lanjutkan dari offset-nya.
  ///
  /// Server yang mengabaikan `Range` (balas 200) ditangani: `.part` dibuang
  /// lalu ditulis ulang dari awal. Checksum diperiksa sebelum hasil dipakai.
  Future<ChainDownloadResult> run() async {
    if (!await uploadDir.exists()) {
      await uploadDir.create(recursive: true);
    }
    if (size < 0) {
      throw const ChainDownloadException('ukuran berkas tidak valid');
    }

    final part = partFile;
    var offset = await part.exists() ? await part.length() : 0;
    if (offset > size) {
      await part.delete();
      offset = 0;
    }

    if (size == 0) {
      if (!await part.exists()) await part.writeAsBytes(const []);
      return _verify(part);
    }
    if (offset == size) return _verify(part);

    final response = await _http.get(
      url,
      headers: {
        'x-nsvc-pull-token': pullToken,
        if (offset > 0) 'range': 'bytes=$offset-',
      },
    );

    final remoteChecksum = response.checksum;
    if (remoteChecksum != null &&
        isSha256Hex(remoteChecksum) &&
        remoteChecksum != checksum) {
      throw const ChainDownloadException(
        'checksum yang diumumkan induk berbeda dari berkasnya',
      );
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const ChainDownloadException('token tarik ditolak induk');
    }
    if (response.statusCode == 404) {
      throw const ChainDownloadException('berkas tidak ada di induk');
    }
    if (response.statusCode == 416) {
      if (offset == size) return _verify(part);
      if (await part.exists()) await part.delete();
      throw const ChainDownloadException('range ditolak induk; ulangi');
    }
    if (response.statusCode != 200 && response.statusCode != 206) {
      throw ChainDownloadException(
        'induk membalas HTTP ${response.statusCode}',
      );
    }

    // 206 = lanjutan dari offset; 200 = kirim penuh, jadi mulai dari nol.
    final append = response.statusCode == 206 && offset > 0;
    if (!append) {
      offset = 0;
      if (await part.exists()) await part.delete();
    }

    final raf = await part.open(mode: FileMode.append);
    try {
      await for (final chunk in response.body) {
        await raf.writeFrom(chunk);
      }
      await raf.flush();
    } finally {
      await raf.close();
    }

    final received = await part.length();
    if (received != size) {
      // Berkas sengaja dipertahankan: percobaan berikutnya melanjutkan dari
      // byte yang sudah ada, bukan mengulang 500 MB.
      throw ChainDownloadException(
        'tarikan belum lengkap: $received/$size byte',
      );
    }
    return _verify(part);
  }

  Future<ChainDownloadResult> _verify(File part) async {
    final actual = await sha256File(part);
    if (actual != checksum) {
      if (await part.exists()) await part.delete();
      throw ChainDownloadException(
        'checksum tidak cocok ($actual != $checksum); berkas dihapus',
      );
    }
    return ChainDownloadResult(
      partFile: part,
      size: await part.length(),
      checksum: actual,
    );
  }
}

/// Penyebaran berkas berantai (Stage 5).
///
/// - Hub: setelah menerima upload dari HP, broadcast `file_uploaded` lalu
///   menitipkan perintah tarik beralamat ke setiap anak lewat HP pemiliknya.
/// - Node non-hub: menerima `file_uploaded{to: diri, from: induk,
///   pullToken}`, menarik dari induk lewat HTTP (`Range` + resume),
///   memverifikasi checksum, mendaftarkan berkas, lalu mengumumkannya ke
///   anaknya sendiri.
class UploadChain {
  UploadChain(this.ref);

  final Ref ref;
  static const _uuid = Uuid();

  bool _attached = false;
  HttpClientChainGet? _http;
  final Set<String> _inflight = {};

  /// Tarikan dijalankan berurutan supaya beberapa berkas besar tidak menulis
  /// disk/berebut bandwidth sekaligus. Error satu tarikan tidak menghentikan
  /// antrean.
  Future<void> _queue = Future<void>.value();

  SignalingHub get _hub => ref.read(signalingHubProvider);
  RelayManager get _relay => ref.read(relayManagerProvider);
  AppLogger get _log => ref.read(loggerProvider.notifier);
  PullTokenStore get _tokens => ref.read(pullTokenStoreProvider);

  /// Daftarkan handler `file_uploaded` masuk. Aman dipanggil berkali-kali.
  void attach() {
    if (_attached) return;
    _attached = true;
    _hub.registerHandler(MessageType.fileUploaded, _onFileUploaded);
  }

  void dispose() {
    _http?.close();
    _http = null;
  }

  /// Umumkan berkas yang baru diterima lewat upload HTTP biasa.
  ///
  /// Mengembalikan jumlah anak langsung yang diminta menarik berkas. 0 berarti
  /// hanya broadcast (mesh / bukan hub / tree belum siap).
  int afterLocalUpload(StoredFile stored, {required bool chain}) {
    final selfId = _relay.selfNode?.id;
    final checksum = stored.checksum;
    final children = _relay.childOwners;
    final canChain =
        chain &&
        _relay.isHub &&
        selfId != null &&
        checksum != null &&
        children.isNotEmpty &&
        _relay.canChainUpload;

    if (chain && !canChain) {
      _log.warn(
        LogSource.upload,
        'upload berantai diminta tetapi tree belum lengkap — '
        'hanya broadcast ke HP',
      );
    }

    // Broadcast tetap dikirim: HP perlu melihat berkas ini di hub walau
    // penyebaran ke PC lain belum/tidak berjalan. Antrean ber-rate-limit
    // (Stage 6) supaya 100 PC tidak dibanjiri sekaligus.
    unawaited(_hub.broadcastLimited(
      SignalMessage.fileUploaded(
        fileId: stored.id,
        name: stored.name,
        size: stored.size,
        type: stored.type,
        uploaderDeviceId: stored.uploaderDeviceId,
        checksum: checksum,
        sourceHubId: canChain ? selfId : null,
      ),
    ));
    if (!canChain) return 0;

    final token = _tokens.issue(stored.id);
    var sent = 0;
    for (final entry in children.entries) {
      final ok = _hub.send(
        entry.value,
        SignalMessage.fileUploaded(
          fileId: stored.id,
          name: stored.name,
          size: stored.size,
          type: stored.type,
          uploaderDeviceId: stored.uploaderDeviceId,
          checksum: checksum,
          sourceHubId: selfId,
          from: selfId,
          to: entry.key,
          pullToken: token,
        ),
      );
      if (ok) sent++;
    }
    _log.info(
      LogSource.upload,
      'berkas ${stored.name} disebarkan berantai ke $sent anak langsung',
    );
    return sent;
  }

  Future<void> _onFileUploaded(WsConnection conn, SignalMessage msg) async {
    // Hanya pesan beralamat (bukan broadcast) yang meminta tarikan.
    final to = msg.str('to');
    if (to == null || to.isEmpty) return;

    final fileId = msg.str('fileId');
    final name = msg.str('name');
    final from = msg.str('from');
    final pullToken = msg.str('pullToken');
    final checksum = msg.str('checksum');
    final size = msg.integer('size');
    final type = ContentType.fromWire(msg.str('type'));

    if (fileId == null ||
        name == null ||
        from == null ||
        pullToken == null ||
        checksum == null ||
        !isSha256Hex(checksum) ||
        size == null ||
        size < 0 ||
        type == null) {
      _log.warn(
        LogSource.upload,
        'file_uploaded berantai tidak lengkap — dibuang',
      );
      return;
    }

    // PC tujuan hanya menerima perintah dari induk yang ditugaskan hub.
    // `from` sengaja tidak ditulis ulang HP; keduanya dihitung hub.
    final parent = _relay.selfNode?.parentId;
    if (parent == null ||
        HubEndpoint.normalize(parent) != HubEndpoint.normalize(from)) {
      _log.warn(
        LogSource.upload,
        'file_uploaded dari $from bukan induk ${parent ?? '-'} — dibuang',
      );
      return;
    }

    final endpoint = HubEndpoint.parse(from);
    if (endpoint == null) {
      _log.warn(LogSource.upload, 'alamat induk "$from" tidak valid');
      return;
    }

    // Sudah punya salinan dengan checksum sama (mis. pesan diulang).
    final already = ref
        .read(uploadRegistryProvider.notifier)
        .sorted()
        .any((f) => f.checksum == checksum);
    if (already) {
      _log.debug(
        LogSource.upload,
        'berkas $name sudah dimiliki (sha256 sama) — tarikan dilewati',
      );
      return;
    }

    if (!_inflight.add(checksum)) return;
    final sourceHubId = msg.str('sourceHubId');
    final uploaderDeviceId = msg.str('uploaderDeviceId');

    _queue = _queue.then((_) async {
      try {
        await _pull(
          fileId: fileId,
          name: name,
          size: size,
          checksum: checksum,
          from: from,
          endpoint: endpoint,
          pullToken: pullToken,
          sourceHubId: sourceHubId,
          uploaderDeviceId: uploaderDeviceId,
        );
      } catch (e) {
        _log.warn(
          LogSource.upload,
          'tarik berantai $name dari $from gagal: $e',
        );
      } finally {
        _inflight.remove(checksum);
      }
    });
  }

  Future<void> _pull({
    required String fileId,
    required String name,
    required int size,
    required String checksum,
    required String from,
    required HubEndpoint endpoint,
    required String pullToken,
    String? sourceHubId,
    String? uploaderDeviceId,
  }) async {
    final dir = await ref.read(uploadDirProvider.future);
    final downloader = ChainDownloader(
      uploadDir: dir,
      fileId: fileId,
      size: size,
      checksum: checksum,
      host: endpoint.host,
      port: endpoint.port,
      pullToken: pullToken,
      http: _http ??= HttpClientChainGet(),
    );
    _log.info(LogSource.upload, 'menarik $name ($size byte) dari $from…');
    final result = await downloader.run();

    final localId = _uuid.v4();
    final safeName = FileStore.sanitizeFileName(name);
    final storedName = FileStore.storedNameFor(localId, safeName);
    final target = File('${dir.path}${Platform.pathSeparator}$storedName');
    await result.partFile.rename(target.path);

    final stored = StoredFile(
      id: localId,
      name: safeName,
      storedName: storedName,
      size: result.size,
      type: FileStore.contentTypeOf(safeName),
      uploadedAt: DateTime.now(),
      uploaderDeviceId: uploaderDeviceId,
      checksum: checksum,
      sourceHubId: sourceHubId,
    );
    ref.read(uploadRegistryProvider.notifier).add(stored);
    ref.read(uploadServiceProvider).publish(stored);
    _log.info(
      LogSource.upload,
      'berkas $name diterima berantai dari $from '
      '(${result.size} byte, sha256 ${checksum.substring(0, 12)}…)',
    );

    _announceToChildren(stored);
  }

  /// Umumkan salinan lokal ke HP + titipkan perintah tarik ke anak sendiri.
  void _announceToChildren(StoredFile stored) {
    final checksum = stored.checksum;
    if (checksum == null) return;

    unawaited(_hub.broadcastLimited(
      SignalMessage.fileUploaded(
        fileId: stored.id,
        name: stored.name,
        size: stored.size,
        type: stored.type,
        uploaderDeviceId: stored.uploaderDeviceId,
        checksum: checksum,
        sourceHubId: stored.sourceHubId,
      ),
    ));

    final selfId = _relay.selfNode?.id;
    final children = _relay.childOwners;
    if (selfId == null || children.isEmpty) return;

    final token = _tokens.issue(stored.id);
    var sent = 0;
    for (final entry in children.entries) {
      final ok = _hub.send(
        entry.value,
        SignalMessage.fileUploaded(
          fileId: stored.id,
          name: stored.name,
          size: stored.size,
          type: stored.type,
          uploaderDeviceId: stored.uploaderDeviceId,
          checksum: checksum,
          sourceHubId: stored.sourceHubId,
          from: selfId,
          to: entry.key,
          pullToken: token,
        ),
      );
      if (ok) sent++;
    }
    if (sent > 0) {
      _log.info(
        LogSource.upload,
        'berkas ${stored.name} diteruskan berantai ke $sent anak langsung',
      );
    }
  }
}

final uploadChainProvider = Provider<UploadChain>((ref) {
  final chain = UploadChain(ref);
  ref.keepAlive();
  ref.onDispose(chain.dispose);
  return chain;
});
