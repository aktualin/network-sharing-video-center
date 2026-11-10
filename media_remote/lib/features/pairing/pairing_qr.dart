// File ini identik di media_server dan media_remote. Ubah keduanya bersamaan.

/// Isi QR pairing: cadangan saat mDNS gagal (CLAUDE.md: QR berisi IP, port,
/// PIN). Format: `nsvc://pair?host=192.168.1.10&port=45678&pin=1234&name=…`.
class PairingQr {
  const PairingQr({required this.host, required this.port, required this.pin, this.name});

  static const scheme = 'nsvc';

  final String host;
  final int port;
  final String pin;
  final String? name;

  String encode() => Uri(
        scheme: scheme,
        host: 'pair',
        queryParameters: {
          'host': host,
          'port': '$port',
          'pin': pin,
          if (name != null && name!.isNotEmpty) 'name': name!,
        },
      ).toString();

  static final _pin = RegExp(r'^\d{4}$');
  static final _hostname = RegExp(r'^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$');

  /// Null kalau teks bukan QR pairing yang valid (QR lain diabaikan).
  static PairingQr? tryParse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != scheme || uri.host != 'pair') return null;
    final q = uri.queryParameters;
    final host = q['host'] ?? '';
    final port = int.tryParse(q['port'] ?? '');
    final pin = q['pin'] ?? '';
    if (!_hostname.hasMatch(host)) return null;
    if (port == null || port < 1 || port > 65535) return null;
    if (!_pin.hasMatch(pin)) return null;
    final name = q['name'];
    return PairingQr(
      host: host,
      port: port,
      pin: pin,
      name: name == null || name.isEmpty ? null : (name.length > 60 ? name.substring(0, 60) : name),
    );
  }
}
