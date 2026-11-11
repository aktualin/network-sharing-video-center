import 'dart:io';

import '../../core/protocol/protocol.dart';

/// Model satu file yang sudah tersimpan di server.
class StoredFile {
  const StoredFile({
    required this.id,
    required this.name,
    required this.storedName,
    required this.size,
    required this.type,
    required this.uploadedAt,
    this.uploaderDeviceId,
    this.checksum,
    this.sourceHubId,
  });

  /// Id acak (uuid) yang dipakai di URL dan sebagai sourceId (`file:<id>`).
  final String id;

  /// Nama asli yang sudah disanitasi (dipakai di UI).
  final String name;

  /// Nama file di disk (id + ekstensi), supaya tidak pernah menabrak nama asli.
  final String storedName;

  final int size;
  final ContentType type;
  final DateTime uploadedAt;
  final String? uploaderDeviceId;

  /// SHA-256 isi berkas (hex huruf kecil), dihitung server saat menulis.
  ///
  /// Null hanya untuk berkas lama yang tersimpan sebelum Stage 5; berkas baru
  /// selalu punya checksum. Dipakai untuk verifikasi rantai dan pengelompokan
  /// berkas yang sama di beberapa PC.
  final String? checksum;

  /// `host:port` hub asal rantai (null bila berkas masuk lewat mesh).
  final String? sourceHubId;

  /// sourceId sesuai format protokol: `file:<id>`.
  String get sourceId => 'file:$id';

  Map<String, dynamic> toJson() => {
        'fileId': id,
        'name': name,
        'size': size,
        'type': type.name,
        'uploaderDeviceId': ?uploaderDeviceId,
        'checksum': ?checksum,
        'sourceHubId': ?sourceHubId,
      };

  static const sourceIdPrefix = 'file:';

  /// Ambil id dari sourceId `file:<id>`; null kalau bukan file.
  static String? idFromSourceId(String sourceId) {
    if (!sourceId.startsWith(sourceIdPrefix)) return null;
    final id = sourceId.substring(sourceIdPrefix.length);
    return id.isEmpty ? null : id;
  }
}

/// Penyimpanan file upload: whitelist ekstensi, sanitasi nama, batas ukuran.
class FileStore {
  FileStore(this.directory);

  /// Folder khusus upload (bukan bercampur dengan config/stage).
  final Directory directory;

  /// Ekstensi yang boleh diupload (dokumen FR-52).
  static const allowedExtensions = <String>{
    'mp4',
    'mkv',
    'mov',
    'jpg',
    'jpeg',
    'png',
    'webp',
    'mp3',
  };

  /// Batas ukuran upload: 2 GB (FR-52).
  static const maxUploadBytes = 2 * 1024 * 1024 * 1024;

  /// Nama file final yang aman: buang path, karakter khusus, batasi panjang.
  static String sanitizeFileName(String raw) {
    var name = raw.trim();
    // Buang path Windows maupun Unix.
    name = name.replaceAll('\\', '/');
    final slash = name.lastIndexOf('/');
    if (slash >= 0) name = name.substring(slash + 1);
    // Buang karakter yang tidak aman untuk nama file.
    name = name.replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]'), '_');
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    // Hilangkan titik-titik di awal (termasuk "..") supaya tidak keluar folder.
    name = name.replaceAll(RegExp(r'^\.+'), '');
    if (name.isEmpty) name = 'file';
    if (name.length > 120) {
      final dot = name.lastIndexOf('.');
      final ext = dot > 0 ? name.substring(dot) : '';
      final base = dot > 0 ? name.substring(0, dot) : name;
      name = base.substring(0, 120 - ext.length) + ext;
    }
    return name;
  }

  /// Ekstensi huruf kecil tanpa titik; string kosong kalau tidak ada.
  static String extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }

  static bool isAllowed(String fileName) =>
      allowedExtensions.contains(extensionOf(fileName));

  /// Jenis konten dari ekstensi: gambar → image, selain itu file.
  static ContentType contentTypeOf(String fileName) {
    final ext = extensionOf(fileName);
    const imageExt = {'jpg', 'jpeg', 'png', 'webp'};
    return imageExt.contains(ext) ? ContentType.image : ContentType.file;
  }

  File fileFor(StoredFile f) =>
      File('${directory.path}${Platform.pathSeparator}${f.storedName}');

  Future<void> ensureDirectory() async {
    if (!directory.existsSync()) {
      await directory.create(recursive: true);
    }
  }

  /// Nama file di disk: id + ekstensi dari nama asli.
  static String storedNameFor(String id, String originalName) {
    final ext = extensionOf(originalName);
    return ext.isEmpty ? id : '$id.$ext';
  }
}
