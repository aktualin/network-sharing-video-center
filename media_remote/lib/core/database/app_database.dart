import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Nama berkas database lokal di direktori standar aplikasi.
const String kDatabaseName = 'nsvc.db';
const int kDatabaseVersion = 1;

/// Abstraksi tipis atas `sqflite.Database` agar test bisa memakai
/// `sqflite_common_ffi` atau in-memory tanpa mengganggu produksi.
abstract class NsvcDatabase {
  Future<Database> get db;
  Future<void> close();
}

/// Database produksi: dibuka dari direktori data default sqflite.
class FileNsvcDatabase implements NsvcDatabase {
  FileNsvcDatabase({this.pathOverride});

  final String? pathOverride;
  Database? _db;

  @override
  Future<Database> get db async {
    if (_db != null) return _db!;
    final dir = await getDatabasesPath();
    final path = pathOverride ?? p.join(dir, kDatabaseName);
    _db = await openDatabase(
      path,
      version: kDatabaseVersion,
      onCreate: (db, v) async {
        await _createSchema(db);
      },
    );
    return _db!;
  }

  @override
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

/// Skema awal — hanya satu tabel. Migrasi ditambahkan di `onUpgrade` saat
/// kDatabaseVersion dinaikkan.
Future<void> _createSchema(Database db) async {
  await db.execute('''
    CREATE TABLE saved_servers (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      host TEXT NOT NULL,
      port INTEGER NOT NULL,
      name TEXT,
      pin TEXT,
      session_token TEXT,
      os TEXT,
      mac_address TEXT,
      last_connected_at INTEGER,
      created_at INTEGER NOT NULL,
      UNIQUE(host, port)
    )
  ''');
  await db.execute('CREATE INDEX idx_saved_servers_last ON saved_servers(last_connected_at DESC)');
}

/// Provider database — dibisa di-override dengan backend in-memory di test.
final nsvcDatabaseProvider = Provider<NsvcDatabase>((ref) {
  final d = FileNsvcDatabase();
  ref.onDispose(d.close);
  return d;
});
