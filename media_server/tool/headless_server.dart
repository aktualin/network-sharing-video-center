// Server NSVC tanpa UI — dipakai untuk pengujian end-to-end dan skrip.
//
// Menjalankan signaling + HTTP + mDNS persis seperti aplikasi desktop, tetapi
// tanpa jendela (jadi tidak ada dashboard — PIN dibaca dari sumber di bawah).
// Berguna untuk:
//   - menguji remote Android terhadap beberapa server sekaligus
//   - mengulang skenario multi-PC tanpa harus membuka beberapa jendela
//
// Contoh:
//   flutter run -d macos -t tool/headless_server.dart
//
// Argumen setelah `--` tidak selalu diteruskan oleh `flutter run`, jadi
// opsi di bawah dibaca dari environment atau file:
//   NSVC_PORT=45678 NSVC_NAME="Studio PC" flutter run -d macos -t tool/headless_server.dart
//   echo -n 1234 > "$TMPDIR/nsvc_headless/pin.txt"   # PIN tetap untuk pairing
//
// Hentikan dengan 'q' di `flutter run` (atau SIGTERM).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_server/core/config/config_store.dart';
import 'package:media_server/core/network/server_service.dart';
import 'package:media_server/features/pairing/pin_controller.dart';
import 'package:media_server/features/server_runtime.dart';

Future<void> main(List<String> args) async {
  // Wajib: plugin Flutter (mDNS, ds: ds) butuh binding yang sudah diinisialisasi.
  WidgetsFlutterBinding.ensureInitialized();

  final port = _intArg(args, '--port') ??
      int.tryParse(Platform.environment['NSVC_PORT'] ?? '') ??
      45678;
  final name = _stringArg(args, '--name') ??
      Platform.environment['NSVC_NAME'] ??
      'NSVC Headless';
  final dataDir = _stringArg(args, '--data-dir') ??
      Platform.environment['NSVC_DATA_DIR'];
  // PIN tetap untuk pengujian; tidak dicetak ke stdout.
  // Env var dipakai karena `flutter run` tidak selalu meneruskan argumen.
  final pin = _stringArg(args, '--pin') ??
      Platform.environment['NSVC_PIN'] ??
      _pinFromFile(dataDir);

  final container = ProviderContainer(
    overrides: [
      // `path_provider` adalah plugin Flutter — tidak tersedia di Dart VM.
      // Ganti dengan direktori biasa supaya tool ini bisa jalan tanpa GUI.
      appDirProvider.overrideWith((ref) async {
        final dir = Directory(dataDir ??
            '${Directory.systemTemp.path}${Platform.pathSeparator}nsvc_headless');
        if (!dir.existsSync()) dir.createSync(recursive: true);
        return dir;
      }),
    ],
  );

  await container.read(configProvider.future);

  await container.read(configProvider.notifier).mutate(
        (c) => c.copyWith(serverName: name, port: port),
      );

  // Jalankan seluruh layanan server, lalu tetapkan PIN tetap bila diminta.
  await container.read(serverRuntimeProvider).start();
  if (pin != null && RegExp(r'^\d{4}$').hasMatch(pin)) {
    container.read(pinProvider.notifier).set(pin);
  }

  final activePort = container.read(serverServiceProvider).boundPort ?? port;
  final lan = container.read(lanAddressProvider).value ?? 'localhost';

  stdout
    ..writeln('NSVC headless server siap')
    ..writeln('  nama    : $name')
    ..writeln('  alamat  : $lan:$activePort')
    ..writeln('  mDNS    : _mediaserver._tcp');

  // Tunggu proses dihentikan.
  //
  // SIGINT diabaikan: `flutter run` mengirimnya ke aplikasi saat start, dan
  // tool ini akan langsung mati kalau SIGINT itu yang ditunggu.
  // Berhenti lewat SIGTERM, atau lewat 'q' di `flutter run`.
  ProcessSignal.sigint.watch().listen((_) {});
  await ProcessSignal.sigterm.watch().first;
  stdout.writeln('\nMenghentikan server…');
  await container.read(serverRuntimeProvider).stop();
  container.dispose();
  exit(0);
}

int? _intArg(List<String> args, String key) {
  final i = args.indexOf(key);
  if (i < 0 || i + 1 >= args.length) return null;
  return int.tryParse(args[i + 1]);
}

String? _stringArg(List<String> args, String key) {
  final i = args.indexOf(key);
  if (i < 0 || i + 1 >= args.length) return null;
  return args[i + 1];
}

/// PIN tetap dari file `<dataDir>/pin.txt` — dipakai saat `flutter run` tidak
/// meneruskan argumen ke aplikasi.
String? _pinFromFile(String? dataDir) {
  final dir = dataDir ??
      '${Directory.systemTemp.path}${Platform.pathSeparator}nsvc_headless';
  final file = File('$dir${Platform.pathSeparator}pin.txt');
  if (!file.existsSync()) return null;
  final pin = file.readAsStringSync().trim();
  return RegExp(r'^\d{4}$').hasMatch(pin) ? pin : null;
}
