import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// PIN pairing 4 digit; dibuat acak saat start, bisa digenerate ulang.
class PinController extends Notifier<String> {
  static final _rng = Random.secure();

  @override
  String build() {
    ref.keepAlive();
    return _generate();
  }

  static String _generate() => (_rng.nextInt(9000) + 1000).toString();

  void regenerate() => state = _generate();

  /// Tetapkan PIN tertentu (dipakai test dan opsi operator).
  void set(String pin) {
    assert(RegExp(r'^\d{4}$').hasMatch(pin));
    state = pin;
  }
}

final pinProvider = NotifierProvider<PinController, String>(PinController.new);

/// Alamat IPv4 LAN yang paling mungkin dipakai HP untuk terhubung.
final lanAddressProvider = FutureProvider<String>((ref) async {
  ref.keepAlive();
  try {
    final ifaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    final candidates = <String>[];
    for (final i in ifaces) {
      for (final a in i.addresses) {
        candidates.add(a.address);
      }
    }
    if (candidates.isEmpty) return '127.0.0.1';
    // Utamakan rentang privat umum; hindari adapter virtual (172.17.x docker dsb.)
    int score(String ip) {
      if (ip.startsWith('192.168.')) return 3;
      if (ip.startsWith('10.')) return 2;
      if (ip.startsWith('172.')) return 1;
      return 0;
    }
    candidates.sort((a, b) => score(b).compareTo(score(a)));
    return candidates.first;
  } catch (_) {
    return '127.0.0.1';
  }
});
