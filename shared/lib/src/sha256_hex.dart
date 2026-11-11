import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Panjang checksum SHA-256 dalam bentuk hex huruf kecil.
const int kSha256HexLength = 64;

final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

/// True bila [value] adalah checksum SHA-256 hex huruf kecil (64 karakter).
///
/// Protokol hanya menerima bentuk ini supaya dua checksum yang sama tidak
/// dianggap berbeda karena huruf besar/kecil.
bool isSha256Hex(String? value) =>
    value != null && _sha256Pattern.hasMatch(value);

/// SHA-256 dari potongan byte di memori, sebagai hex huruf kecil.
///
/// Untuk berkas pakai `sha256File` di `file_checksum.dart`; fungsi ini hanya
/// untuk data kecil (test, field protokol).
String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// Penghitung SHA-256 bertahap tanpa memuat seluruh berkas ke memori.
///
/// Satu instance hanya boleh dipakai sekali: setelah [close] dipanggil,
/// [add] melempar [StateError].
class Sha256Accumulator {
  Sha256Accumulator() {
    _sink = sha256.startChunkedConversion(_out);
  }

  final _DigestSink _out = _DigestSink();
  late final ByteConversionSink _sink;
  bool _closed = false;

  /// Tambahkan satu potongan byte. Boleh dipanggil berkali-kali.
  void add(List<int> bytes) {
    if (_closed) {
      throw StateError('Sha256Accumulator sudah ditutup');
    }
    _sink.add(bytes);
  }

  /// Selesaikan perhitungan dan kembalikan hex huruf kecil (64 karakter).
  String close() {
    if (!_closed) {
      _closed = true;
      _sink.close();
    }
    return _out.value ??
        (throw StateError('SHA-256 tidak menghasilkan digest'));
  }
}

class _DigestSink implements Sink<Digest> {
  String? value;

  @override
  void add(Digest data) {
    value = data.toString();
  }

  @override
  void close() {}
}
