import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logger/app_logger.dart';

/// Identitas server untuk pesan `server_info` (OS, nama host, MAC address).
///
/// Semua bersifat best-effort: bila OS tidak menyediakan atau perintah gagal,
/// field yang tidak bisa diambil dikosongkan — pesan tetap dikirim.
class ServerIdentity {
  ServerIdentity(this._log);

  final AppLogger _log;

  String? _macCache;
  bool _macResolved = false;

  /// Deskripsi OS, mis. `Windows 10.0.19045` atau `macos Version 26.5.1`.
  String osDescription() =>
      '${Platform.operatingSystem} ${Platform.operatingSystemVersion}'.trim();

  /// Nama host. `COMPUTERNAME` (Windows), `HOSTNAME`/`NAME` (macOS/Linux).
  String hostName(String fallback) {
    final fromEnv = Platform.environment['COMPUTERNAME'] ??
        Platform.environment['HOSTNAME'] ??
        Platform.environment['NAME'] ??
        '';
    if (fromEnv.trim().isNotEmpty) return fromEnv.trim();
    try {
      final h = Platform.localHostname;
      if (h.trim().isNotEmpty) return h.trim();
    } catch (_) {
      // Platform tidak menyediakan hostname.
    }
    return fallback;
  }

  /// MAC address interface utama, mis. `A4:83:E7:11:22:33`.
  ///
  /// Di-cache: hanya dibaca sekali per proses karena tidak berubah saat aplikasi
  /// berjalan, dan `getmac`/`ifconfig` memang mahal.
  Future<String?> macAddress() async {
    if (_macResolved) return _macCache;
    _macResolved = true;
    try {
      _macCache = await _readMac();
    } catch (e) {
      _log.debug(LogSource.server, 'MAC address tidak terbaca: $e');
      _macCache = null;
    }
    return _macCache;
  }

  /// MAC address yang sudah dibaca — sinkron, tanpa menunggu proses OS.
  ///
  /// `null` berarti belum sempat dibaca (mis. belum ada handshake yang
  /// menyelesaikannya). Dipakai di jalur handshake supaya tidak menunda
  /// pendaftaran perangkat.
  String? get cachedMacAddress => _macCache;

  /// Baca MAC address sekali di muka, sebelum perangkat mana pun tersambung.
  ///
  /// Dipanggil saat server start — setelah itu pembacaan handshake cukup
  /// mengambil nilai cache.
  Future<void> warmUp() async {
    await macAddress();
  }

  Future<String?> _readMac() async {
    if (Platform.isWindows) {
      final out = await Process.run('getmac', []);
      return _parseGetMac(out.stdout.toString());
    }
    if (Platform.isMacOS) {
      final out = await Process.run('ifconfig', ['-a']);
      return _parseIfconfig(out.stdout.toString());
    }
    if (Platform.isLinux) {
      return _parseLinuxSysfs();
    }
    return null;
  }

  /// `getmac` menghasilkan baris seperti:
  /// `3C:52:82:AA:BB:CC   \Device\Tcpip_{...}`
  String? _parseGetMac(String output) {
    final re = RegExp(r'([0-9A-Fa-f]{2}(?:[:-][0-9A-Fa-f]{2}){5})');
    for (final line in output.split('\n')) {
      final m = re.firstMatch(line);
      if (m != null) return m.group(1)!.toUpperCase();
    }
    return null;
  }

  /// `ifconfig` menghasilkan `ether aa:bb:cc:dd:ee:ff`.
  String? _parseIfconfig(String output) {
    final re = RegExp(r'ether\s+([0-9a-f]{2}(?::[0-9a-f]{2}){5})');
    final m = re.firstMatch(output);
    if (m != null) return m.group(1)!.toUpperCase();
    return null;
  }

  /// Linux: baca `/sys/class/net/<iface>/address`.
  Future<String?> _parseLinuxSysfs() async {
    final dir = Directory('/sys/class/net');
    if (!dir.existsSync()) return null;
    // Urutan nama interface: pilih yang bukan loopback.
    final names = dir
        .listSync()
        .map((e) => e.path.split('/').last)
        .where((n) => n != 'lo')
        .toList()
      ..sort();
    for (final name in names) {
      final f = File('/sys/class/net/$name/address');
      if (!f.existsSync()) continue;
      final value = f.readAsStringSync().trim();
      if (value.isNotEmpty && value.contains(':')) return value.toUpperCase();
    }
    return null;
  }
}

/// Identitas server sebagai singleton — MAC address hanya dibaca sekali
/// per proses lalu di-cache.
final serverIdentityProvider = Provider<ServerIdentity>((ref) {
  return ServerIdentity(ref.read(loggerProvider.notifier));
});
