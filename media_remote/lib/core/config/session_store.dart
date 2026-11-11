import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Backend penyimpanan untuk [SessionStore], memudahkan pengujian tanpa plugin.
abstract class SessionBackend {
  Future<String?> getString(String key);
  Future<int?> getInt(String key);
  Future<bool?> getBool(String key);
  Future<void> setString(String key, String value);
  Future<void> setInt(String key, int value);
  Future<void> setBool(String key, bool value);
  Future<void> remove(String key);
}

/// Backend production: shared_preferences.
class PrefsSessionBackend implements SessionBackend {
  SharedPreferencesAsync? _prefs;

  SharedPreferencesAsync get _p => _prefs ??= SharedPreferencesAsync();

  @override
  Future<String?> getString(String key) => _p.getString(key);

  @override
  Future<int?> getInt(String key) => _p.getInt(key);

  @override
  Future<bool?> getBool(String key) => _p.getBool(key);

  @override
  Future<void> setString(String key, String value) => _p.setString(key, value);

  @override
  Future<void> setInt(String key, int value) => _p.setInt(key, value);

  @override
  Future<void> setBool(String key, bool value) => _p.setBool(key, value);

  @override
  Future<void> remove(String key) => _p.remove(key);
}

/// Backend in-memory untuk unit test.
class MemorySessionBackend implements SessionBackend {
  MemorySessionBackend([Map<String, Object>? initial]) : data = {...?initial};

  final Map<String, Object> data;

  @override
  Future<String?> getString(String key) async {
    final v = data[key];
    return v is String ? v : null;
  }

  @override
  Future<int?> getInt(String key) async {
    final v = data[key];
    return v is int ? v : null;
  }

  @override
  Future<bool?> getBool(String key) async {
    final v = data[key];
    return v is bool ? v : null;
  }

  @override
  Future<void> setString(String key, String value) async => data[key] = value;

  @override
  Future<void> setInt(String key, int value) async => data[key] = value;

  @override
  Future<void> setBool(String key, bool value) async => data[key] = value;

  @override
  Future<void> remove(String key) async => data.remove(key);
}

/// Penyimpanan lokal perangkat remote (shared_preferences).
///
/// Menyimpan: deviceId (tetap antar aplikasi), nama tampilan yang bisa
/// diubah user, alamat server terakhir + PIN terakhir, dan status pairing.
class SessionStore {
  SessionStore(this._backend);

  final SessionBackend _backend;

  static const _kDeviceId = 'device_id';
  static const _kName = 'display_name';
  static const _kLastHost = 'last_host';
  static const _kLastPort = 'last_port';
  static const _kLastPin = 'last_pin';
  static const _kPaired = 'paired';

  /// Device id permanen. Dibuat sekali lalu disimpan.
  Future<String> deviceId() async {
    var id = await _backend.getString(_kDeviceId);
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
      await _backend.setString(_kDeviceId, id);
    }
    return id;
  }

  Future<String> displayName() async {
    final name = await _backend.getString(_kName);
    return (name == null || name.isEmpty) ? '' : name;
  }

  Future<void> setDisplayName(String value) async {
    await _backend.setString(_kName, value.trim());
  }

  Future<String?> lastHost() => _backend.getString(_kLastHost);
  Future<int?> lastPort() => _backend.getInt(_kLastPort);
  Future<String?> lastPin() => _backend.getString(_kLastPin);

  /// Server terakhir + PIN terakhir disimpan agar pairing ulang lebih mudah.
  Future<void> saveServer({
    required String host,
    required int port,
    String? pin,
  }) async {
    await _backend.setString(_kLastHost, host);
    await _backend.setInt(_kLastPort, port);
    if (pin != null && pin.isNotEmpty) {
      await _backend.setString(_kLastPin, pin);
    }
  }

  Future<void> clearServer() async {
    await _backend.remove(_kLastHost);
    await _backend.remove(_kLastPort);
    await _backend.remove(_kLastPin);
    await _backend.setBool(_kPaired, false);
  }

  /// True bila perangkat ini pernah berhasil pairing (server mengingatnya).
  Future<bool> isPaired() async => await _backend.getBool(_kPaired) ?? false;

  Future<void> setPaired(bool value) => _backend.setBool(_kPaired, value);

  // -- Penyimpanan umum (mis. pengaturan kiriman) ---------------------------

  /// Baca nilai string apa pun. `null` bila belum pernah disimpan.
  Future<String?> getString(String key) => _backend.getString(key);

  Future<void> setString(String key, String value) =>
      _backend.setString(key, value);

  Future<bool?> getBool(String key) => _backend.getBool(key);

  Future<void> setBool(String key, bool value) => _backend.setBool(key, value);
}

final sessionStoreProvider = Provider<SessionStore>(
  (ref) => SessionStore(PrefsSessionBackend()),
);

/// Device id perangkat ini (dibuat sekali lalu disimpan).
final deviceIdProvider = FutureProvider<String>(
  (ref) => ref.read(sessionStoreProvider).deviceId(),
);
