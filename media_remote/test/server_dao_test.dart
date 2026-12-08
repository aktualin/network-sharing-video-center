import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/database/app_database.dart';
import 'package:media_remote/core/database/server_dao.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Backend in-memory untuk test — tidak menyentuh berkas di perangkat.
class _MemoryDb implements NsvcDatabase {
  Database? _db;

  @override
  Future<Database> get db async {
    if (_db != null) return _db!;
    _db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: kDatabaseVersion,
        onCreate: (db, v) async {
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
        },
      ),
    );
    return _db!;
  }

  @override
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late ServerDao dao;
  late _MemoryDb backend;

  setUp(() {
    backend = _MemoryDb();
    dao = ServerDao(backend);
  });

  tearDown(() async => backend.close());

  test('upsert menyimpan server baru lalu list mengembalikan baris itu', () async {
    final now = DateTime.now();
    final id = await dao.upsert(SavedServer(
      host: '192.168.1.10',
      port: 45678,
      name: 'Studio PC',
      pin: '1234',
      os: 'windows',
      createdAt: now,
    ));
    expect(id, greaterThan(0));

    final rows = await dao.listAll();
    expect(rows, hasLength(1));
    expect(rows.first.host, '192.168.1.10');
    expect(rows.first.port, 45678);
    expect(rows.first.name, 'Studio PC');
    expect(rows.first.pin, '1234');
  });

  test('upsert kedua ke (host, port) sama tidak membuat duplikat', () async {
    final now = DateTime.now();
    await dao.upsert(SavedServer(host: '10.0.0.5', port: 45678, name: 'A', createdAt: now));
    await dao.upsert(SavedServer(host: '10.0.0.5', port: 45678, name: 'A baru', pin: '5678', createdAt: now));

    final rows = await dao.listAll();
    expect(rows, hasLength(1));
    expect(rows.first.name, 'A baru');
    expect(rows.first.pin, '5678');
  });

  test('upsert bersamaan untuk server yang sama tidak membuat duplikat', () async {
    final now = DateTime.now();
    final ids = await Future.wait([
      dao.upsert(SavedServer(host: '10.0.0.6', port: 45678, name: 'A', createdAt: now)),
      dao.upsert(SavedServer(host: '10.0.0.6', port: 45678, name: 'B', createdAt: now)),
    ]);

    expect(ids[0], ids[1]);
    final rows = await dao.listAll();
    expect(rows, hasLength(1));
    expect(rows.single.name, anyOf('A', 'B'));
  });

  test('deleteByHostPort menghapus baris sesuai kunci', () async {
    final now = DateTime.now();
    await dao.upsert(SavedServer(host: 'h1', port: 1, createdAt: now));
    await dao.upsert(SavedServer(host: 'h2', port: 2, createdAt: now));

    await dao.deleteByHostPort('h1', 1);
    final rows = await dao.listAll();
    expect(rows, hasLength(1));
    expect(rows.first.host, 'h2');
  });

  test('markConnected memperbarui last_connected_at dan token', () async {
    final now = DateTime.now();
    final id = await dao.upsert(SavedServer(host: 'h', port: 1, createdAt: now));
    await dao.markConnected(id, sessionToken: 'tok-123');

    final row = await dao.findByHostPort('h', 1);
    expect(row!.sessionToken, 'tok-123');
    expect(row.lastConnectedAt, isNotNull);
  });

  test('listAll mengurutkan berdasarkan last_connected_at desc', () async {
    final now = DateTime.now();
    final idA = await dao.upsert(SavedServer(host: 'a', port: 1, createdAt: now));
    final idB = await dao.upsert(SavedServer(host: 'b', port: 1, createdAt: now));
    // B terhubung belakangan, jadi harus di atas.
    await dao.markConnected(idA);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await dao.markConnected(idB);

    final rows = await dao.listAll();
    expect(rows.first.host, 'b');
    expect(rows.last.host, 'a');
  });
}
