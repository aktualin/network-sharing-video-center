import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/pairing/pairing_qr.dart';

void main() {
  test('encode → tryParse bolak-balik', () {
    const qr = PairingQr(host: '192.168.1.10', port: 8080, pin: '0427', name: 'MediaServer PC');
    final text = qr.encode();
    expect(text, startsWith('nsvc://pair?'));
    final back = PairingQr.tryParse(text)!;
    expect(back.host, '192.168.1.10');
    expect(back.port, 8080);
    expect(back.pin, '0427');
    expect(back.name, 'MediaServer PC');
  });

  test('QR lain atau isi tidak valid ditolak', () {
    expect(PairingQr.tryParse('https://example.com'), isNull);
    expect(PairingQr.tryParse('nsvc://pair?host=10.0.0.1&port=8080&pin=12'), isNull);
    expect(PairingQr.tryParse('nsvc://pair?host=10.0.0.1&port=99999&pin=1234'), isNull);
    expect(PairingQr.tryParse('nsvc://pair?host=a b&port=8080&pin=1234'), isNull);
    expect(PairingQr.tryParse('nsvc://other?host=10.0.0.1&port=8080&pin=1234'), isNull);
  });
}
