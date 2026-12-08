import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_database.dart';

/// Baris tabel `saved_servers`.
class SavedServer {
  const SavedServer({
    this.id,
    required this.host,
    required this.port,
    this.name,
    this.pin,
    this.sessionToken,
    this.os,
    this.macAddress,
    this.lastConnectedAt,
    required this.createdAt,
  });

  final int? id;
  final String host;
  final int port;
  final String? name;
  final String? pin;
  final String? sessionToken;
  final String? os;
  final String? macAddress;
  final DateTime? lastConnectedAt;
  final DateTime createdAt;

  String get key => '$host:$port';

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'host': host,
        'port': port,
        'name': name,
        'pin': pin,
        'session_token': sessionToken,
        'os': os,
        'mac_address': macAddress,
        'last_connected_at': lastConnectedAt?.millisecondsSinceEpoch,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static SavedServer fromMap(Map<String, Object?> m) => SavedServer(
        id: m['id'] as int?,
        host: m['host'] as String,
        port: m['port'] as int,
        name: m['name'] as String?,
        pin: m['pin'] as String?,
        sessionToken: m['session_token'] as String?,
        os: m['os'] as String?,
        macAddress: m['mac_address'] as String?,
        lastConnectedAt: (m['last_connected_at'] as int?) == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(m['last_connected_at'] as int),
        createdAt: DateTime.fromMillisecondsSinceEpoch(m['created_at'] as int),
      );

  SavedServer copyWith({
    String? name,
    String? pin,
    String? sessionToken,
    String? os,
    String? macAddress,
    DateTime? lastConnectedAt,
  }) =>
      SavedServer(
        id: id,
        host: host,
        port: port,
        name: name ?? this.name,
        pin: pin ?? this.pin,
        sessionToken: sessionToken ?? this.sessionToken,
        os: os ?? this.os,
        macAddress: macAddress ?? this.macAddress,
        lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
        createdAt: createdAt,
      );
}

/// DAO untuk tabel `saved_servers`. Semua akses database melewati kelas ini.
class ServerDao {
  ServerDao(this._db);

  final NsvcDatabase _db;

  /// Simpan atau ganti server berdasarkan kombinasi unik (host, port).
  /// Field null tidak ditimpa — gunakan [update] untuk itu.
  Future<int> upsert(SavedServer server) async {
    final db = await _db.db;
    return db.transaction((txn) async {
      final rows = await txn.query('saved_servers',
          where: 'host = ? AND port = ?',
          whereArgs: [server.host, server.port],
          limit: 1);
      if (rows.isEmpty) return txn.insert('saved_servers', server.toMap());

      final existing = SavedServer.fromMap(rows.first);
      // Pertahankan field yang tidak diubah: pakai copyWith lalu update.
      final merged = existing.copyWith(
        name: server.name,
        pin: server.pin,
        sessionToken: server.sessionToken,
        os: server.os,
        macAddress: server.macAddress,
        lastConnectedAt: server.lastConnectedAt,
      );
      await txn.update('saved_servers', merged.toMap(),
          where: 'id = ?', whereArgs: [existing.id]);
      return existing.id!;
    });
  }

  /// Daftar semua PC tersimpan, urut berdasarkan koneksi terakhir (terbaru dulu).
  Future<List<SavedServer>> listAll() async {
    final db = await _db.db;
    final rows = await db.query('saved_servers',
        orderBy: 'last_connected_at DESC NULLS LAST, created_at DESC');
    return rows.map(SavedServer.fromMap).toList();
  }

  Future<SavedServer?> findByHostPort(String host, int port) async {
    final db = await _db.db;
    final rows = await db.query('saved_servers',
        where: 'host = ? AND port = ?', whereArgs: [host, port], limit: 1);
    return rows.isEmpty ? null : SavedServer.fromMap(rows.first);
  }

  Future<void> deleteById(int id) async {
    final db = await _db.db;
    await db.delete('saved_servers', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteByHostPort(String host, int port) async {
    final db = await _db.db;
    await db.delete('saved_servers',
        where: 'host = ? AND port = ?', whereArgs: [host, port]);
  }

  /// Catat timestamp koneksi terakhir setelah pairing berhasil.
  Future<void> markConnected(int id, {String? sessionToken}) async {
    final db = await _db.db;
    await db.update(
      'saved_servers',
      {
        'last_connected_at': DateTime.now().millisecondsSinceEpoch,
        'session_token': ?sessionToken,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Hapus session token (misal setelah server menolak token lama).
  Future<void> clearToken(int id) async {
    final db = await _db.db;
    await db.update('saved_servers', {'session_token': null},
        where: 'id = ?', whereArgs: [id]);
  }

  /// Kosongkan tabel — dipakai test.
  Future<void> clearAll() async {
    final db = await _db.db;
    await db.delete('saved_servers');
  }
}

final serverDaoProvider =
    Provider<ServerDao>((ref) => ServerDao(ref.read(nsvcDatabaseProvider)));

/// Daftar PC tersimpan — direfresh setelah operasi tulis.
final savedServersProvider = FutureProvider<List<SavedServer>>((ref) async {
  return ref.read(serverDaoProvider).listAll();
});
