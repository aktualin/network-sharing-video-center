// Server NSVC tanpa UI — dipakai untuk pengujian end-to-end dan skrip.
//
// Menjalankan signaling + HTTP + mDNS persis seperti aplikasi desktop, tetapi
// tanpa jendela. Berguna untuk:
//   - menguji remote Android terhadap beberapa server sekaligus
//   - mengulang skenario multi-PC tanpa harus membuka beberapa jendela
//
// Contoh:
//   dart run tool/headless_server.dart --port 45678 --name "Studio PC"
//
// Isle lalu tekan Ctrl+C untuk berhenti.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_server/core/config/config_store.dart';
import 'package:media_server/core/network/server_service.dart';
import 'package:media_server/features/pairing/pin_controller.dart';
import 'package:media_server/features/server_runtime.dart';

Future<void> main(List<String> args) async {
  final port = _intArg(args, '--port') ?? 45678;
  final name = _stringArg(args, '--name') ?? 'NSVC Headless';
  final dataDir = _stringArg(args, '--data-dir');
  // PIN tetap untuk pengujian; tidak dicetak ke stdout.
  final pin = _stringArg(args, '--pin');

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

  // Tunggu Ctrl+C.
  await ProcessSignal.sigint.watch().first;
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
