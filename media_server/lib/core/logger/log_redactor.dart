/// Penyaring rahasia sebelum pesan masuk log (CLAUDE.md: jangan pernah
/// menulis PIN, token, atau kredensial ke log). Lapisan pengaman terakhir;
/// kode pemanggil tetap tidak boleh sengaja memasukkan rahasia.
class LogRedactor {
  const LogRedactor._();

  static const mask = '***';

  static final List<(RegExp, String Function(Match))> _rules = [
    // Authorization: Bearer <token>
    (RegExp(r'(bearer\s+)[A-Za-z0-9._~+/=-]+', caseSensitive: false), (m) => '${m[1]}$mask'),
    // "pin": "1234" / pin=1234 / PIN 1234
    (
      RegExp(r'''(["']?\bpin["']?\s*[:=]?\s*["']?)\d{4,8}''', caseSensitive: false),
      (m) => '${m[1]}$mask'
    ),
    // sessionToken / token / credential / password = nilai
    (
      RegExp(r'''(["']?\b(?:sessionToken|token|credential|password|passwd)["']?\s*[:=]\s*["']?)[^"'\s,}]+''',
          caseSensitive: false),
      (m) => '${m[1]}$mask'
    ),
    // turn:user:pass@host (bentuk URL lama)
    (RegExp(r'(turns?:)[^:@\s]+:[^@\s]+@'), (m) => '${m[1]}$mask@'),
  ];

  static String redact(String message) {
    var out = message;
    for (final (re, fn) in _rules) {
      out = out.replaceAllMapped(re, fn);
    }
    return out;
  }
}
