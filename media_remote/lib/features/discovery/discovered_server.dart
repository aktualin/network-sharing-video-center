import 'dart:convert';

import 'package:nsd/nsd.dart' as nsd;

/// Port default NSVC Server — harus sama dengan `kDefaultPort` di media_server.
///
/// Bukan port umum (8080/8000/3000) agar tidak bentrok dengan aplikasi lain
/// di PC. Dipakai bila user mengetik alamat tanpa port.
const int kDefaultPort = 45678;

/// Satu server yang ditemukan lewat mDNS atau input manual.
class DiscoveredServer {
  const DiscoveredServer({
    required this.host,
    required this.port,
    required this.name,
    this.version,
  });

  final String host;
  final int port;
  final String name;

  /// Versi protokol dari TXT record.
  final String? version;

  String get wsUrl => 'ws://$host:$port/ws';

  String get displayName => name.isEmpty ? host : name;

  /// Parse dari hasil mDNS (`nsd.Service`).
  ///
  /// Mengembalikan null bila service tidak punya host atau port (belum
  /// ter-resolve) atau port bukan angka.
  static DiscoveredServer? fromService(nsd.Service service) {
    final host = service.host;
    final port = service.port;
    if (host == null || host.isEmpty || port == null || port <= 0) return null;

    String? version;
    final txt = service.txt;
    if (txt != null) {
      final raw = txt['ver'];
      if (raw != null) {
        version = utf8.decode(raw, allowMalformed: true);
      }
    }

    return DiscoveredServer(
      host: host,
      port: port,
      name: service.name ?? host,
      version: version,
    );
  }

  /// Parse alamat manual "192.168.1.10" atau "192.168.1.10:45678".
  static DiscoveredServer? fromManual(String input, {int defaultPort = kDefaultPort}) {
    final text = input.trim();
    if (text.isEmpty) return null;

    var host = text;
    var port = defaultPort;
    final colon = text.lastIndexOf(':');
    if (colon > 0 && colon < text.length - 1) {
      final maybePort = int.tryParse(text.substring(colon + 1));
      if (maybePort != null && maybePort > 0 && maybePort < 65536) {
        host = text.substring(0, colon);
        port = maybePort;
      }
    }
    host = host.trim();
    if (host.isEmpty) return null;
    return DiscoveredServer(host: host, port: port, name: host);
  }

  @override
  bool operator ==(Object other) =>
      other is DiscoveredServer && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);

  @override
  String toString() => 'DiscoveredServer($name @ $host:$port)';
}
