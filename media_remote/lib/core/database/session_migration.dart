import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/session_store.dart';
import 'server_dao.dart';

/// Jalankan sekali saat startup: migrasi data server dari SharedPreferences
/// (v1) ke SQLite `saved_servers` (v2).
///
/// Kalau SQLite sudah punya entri, tidak ada yang dilakukan.
/// Kalau SharedPreferences punya `last_host`, buat satu entri di SQLite.
Future<void> migrateSessionToSqlite(Ref ref) async {
  final saved = await ref.read(savedServersProvider.future);
  if (saved.isNotEmpty) return; // sudah ada data v2, tidak perlu migrasi

  final session = ref.read(sessionStoreProvider);
  final host = await session.lastHost();
  final port = await session.lastPort();

  if (host == null || port == null) return; // tidak ada data v1

  final dao = ref.read(serverDaoProvider);
  await dao.upsert(SavedServer(
    host: host,
    port: port,
    name: null,
    pin: null,
    sessionToken: null,
    lastConnectedAt: null,
    createdAt: DateTime.now(),
  ));
  ref.invalidate(savedServersProvider);
}

/// Provider yang menjalankan migrasi tepat sekali.
final sessionMigrationProvider = FutureProvider<void>((ref) async {
  await migrateSessionToSqlite(ref);
});
