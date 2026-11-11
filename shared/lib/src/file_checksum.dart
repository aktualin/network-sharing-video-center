import 'dart:io';

import 'sha256_hex.dart';

/// SHA-256 satu berkas, dibaca bertahap (tidak memuat isi ke RAM).
///
/// Dipakai server saat menerima upload dan node saat memverifikasi berkas
/// hasil tarik berantai (Stage 5). Mengembalikan hex huruf kecil.
Future<String> sha256File(File file) async {
  final acc = Sha256Accumulator();
  await for (final chunk in file.openRead()) {
    acc.add(chunk);
  }
  return acc.close();
}

/// SHA-256 dari stream byte, dibaca bertahap.
Future<String> sha256Stream(Stream<List<int>> stream) async {
  final acc = Sha256Accumulator();
  await for (final chunk in stream) {
    acc.add(chunk);
  }
  return acc.close();
}
