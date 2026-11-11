import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Satu izin tarik untuk satu berkas.
class _Grant {
  const _Grant({required this.fileId, required this.expiresAt});

  final String fileId;
  final DateTime expiresAt;
}

/// Token berumur pendek untuk `GET /api/files/<id>` saat tarik berantai.
///
/// PC tidak punya `sessionToken` seperti HP, jadi hub/parent memberi token
/// per-berkas yang dititipkan lewat `file_uploaded{pullToken}`. Token hanya
/// berlaku untuk satu `fileId` dan kedaluwarsa (default 1 jam), sehingga
/// kebocoran token tidak membuka seluruh folder upload.
class PullTokenStore {
  PullTokenStore({Random? random, this.ttl = const Duration(hours: 1)})
    : _random = random ?? Random.secure();

  final Random _random;
  final Duration ttl;

  /// token → izin. Dihapus saat kedaluwarsa/di-revoke.
  final Map<String, _Grant> _grants = {};

  /// Jumlah token yang masih tersimpan (dipakai test).
  int get length => _grants.length;

  /// Buat token baru untuk [fileId].
  String issue(String fileId, {DateTime? now}) {
    final at = now ?? DateTime.now();
    _prune(at);
    // 32 byte acak → base64url tanpa padding (43 karakter).
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    final token = base64UrlEncode(bytes).replaceAll('=', '');
    _grants[token] = _Grant(fileId: fileId, expiresAt: at.add(ttl));
    return token;
  }

  /// True bila [token] sah untuk [fileId] dan belum kedaluwarsa.
  bool allows(String? token, String fileId, {DateTime? now}) {
    if (token == null || token.isEmpty) return false;
    final at = now ?? DateTime.now();
    _prune(at);
    final grant = _grants[token];
    return grant != null &&
        grant.fileId == fileId &&
        grant.expiresAt.isAfter(at);
  }

  /// Cabut semua token untuk [fileId] (berkas dihapus).
  void revoke(String fileId) {
    _grants.removeWhere((_, grant) => grant.fileId == fileId);
  }

  /// Hapus token kedaluwarsa. Dipanggil malas supaya tidak perlu timer.
  void _prune(DateTime now) {
    _grants.removeWhere((_, grant) => !grant.expiresAt.isAfter(now));
  }
}

final pullTokenStoreProvider = Provider<PullTokenStore>((ref) {
  final store = PullTokenStore();
  ref.keepAlive();
  return store;
});
