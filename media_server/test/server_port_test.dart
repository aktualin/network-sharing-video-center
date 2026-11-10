import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/config/app_config.dart';
import 'package:media_server/core/network/server_service.dart';

import 'helpers.dart';

void main() {
  test('port default bukan port umum dan di luar rentang ephemeral', () {
    // 8080/8000/3000/5000 rawan bentrok dengan aplikasi lain di PC yang sama.
    expect(kDefaultPort, isNot(anyOf(8080, 8000, 3000, 5000, 80, 443)));
    // Di bawah 49152: OS Windows/macOS tidak memakainya sebagai port ephemeral.
    expect(kDefaultPort, lessThan(49152));
    // Di atas 1024: tidak butuh hak admin.
    expect(kDefaultPort, greaterThan(1024));
    // Tidak menabrak rentang relay TURN proyek ini (49160–49200).
    expect(kDefaultPort < 49160 || kDefaultPort > 49200, isTrue);
  });

  test('port terpakai → server memakai port bebas berikutnya', () async {
    final (c1, _) = await testContainer();
    final s1 = c1.read(serverServiceProvider);
    await s1.start(0);
    final taken = s1.boundPort!;

    // Server kedua minta port yang sama; harus geser ke port berikutnya.
    final (c2, _) = await testContainer();
    final s2 = c2.read(serverServiceProvider);
    await s2.start(taken);

    expect(s2.boundPort, isNot(taken));
    expect(s2.boundPort, taken + 1);
    // Status yang dibaca UI/mDNS harus port yang benar-benar dipakai.
    expect(c2.read(serverStatusProvider).port, s2.boundPort);
    expect(c2.read(serverStatusProvider).running, isTrue);

    await s1.stop();
    await s2.stop();
    c1.dispose();
    c2.dispose();
  });
}
