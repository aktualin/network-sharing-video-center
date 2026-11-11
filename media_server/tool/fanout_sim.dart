/// Simulasi timeline fan-out chunked — **tanpa menjalankan aplikasi**.
///
/// Memakai modul yang sama dengan server (`RelayChunkPump`), jadi yang
/// ditampilkan di sini adalah perilaku nyata fan-out chunked: anak
/// dilayani per chunk dengan jeda `chunkInterval` di antaranya.
///
/// Jalankan:
///   cd media_server && dart run tool/fanout_sim.dart
///   cd media_server && dart run tool/fanout_sim.dart --children 20 \
///       --chunk-size 4 --interval-ms 500
library;

import 'dart:async';
import 'dart:io';

import 'package:media_server/features/relay/relay_fanout.dart';

Future<void> main(List<String> args) async {
  var children = 20;
  var chunkSize = 4;
  var intervalMs = 500;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--children':
        children = int.parse(args[++i]);
      case '--chunk-size':
        chunkSize = int.parse(args[++i]);
      case '--interval-ms':
        intervalMs = int.parse(args[++i]);
      default:
        stderr.writeln('opsi tidak dikenal: ${args[i]}');
        exitCode = 64;
        return;
    }
  }

  final ids = List.generate(children, (i) => 'anak-$i');
  final started = DateTime.now();
  final timeline = <String>[];

  late final RelayChunkPump pump;
  pump = RelayChunkPump(
    policy: RelayFanoutPolicy(
      chunkSize: chunkSize,
      chunkInterval: Duration(milliseconds: intervalMs),
    ),
    desiredProvider: () => ids,
    onChunk: (chunk) async {
      final ms = DateTime.now().difference(started).inMilliseconds;
      timeline.add(
        't=${ms.toString().padLeft(5)} ms  chunk: '
        '${chunk.length} anak  [${chunk.first} … ${chunk.last}]',
      );
      for (final id in chunk) {
        pump.fanout.markAdmitted(id);
      }
    },
  );

  await pump.pump();
  // Tunggu sampai semua anak terlayani (maks 1 menit).
  final deadline = DateTime.now().add(const Duration(minutes: 1));
  while (!pump.isComplete && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  stdout.writeln('Simulasi fan-out chunked (tanpa aplikasi)');
  stdout.writeln('  anak            : $children');
  stdout.writeln('  ukuran chunk    : $chunkSize');
  stdout.writeln('  jeda antar chunk: $intervalMs ms');
  stdout.writeln('');
  for (final line in timeline) {
    stdout.writeln('  $line');
  }
  stdout.writeln('');
  stdout.writeln('  total chunk     : ${timeline.length}');
  stdout.writeln(
    '  ramp            : ${DateTime.now().difference(started).inMilliseconds} ms',
  );
  stdout.writeln('  status          : ${pump.fanout.state}');
  stdout.writeln('');
  stdout.writeln('  Tanpa chunking, $children link dibuat dalam satu hembusan');
  stdout.writeln('  ($children encoder aktif bersamaan + $children offer/ICE');
  stdout.writeln(
    '  lewat satu HP). Dengan chunking: maksimum $chunkSize encoder',
  );
  stdout.writeln('  aktif bersamaan, sisanya menyusul tiap $intervalMs ms.');
}
