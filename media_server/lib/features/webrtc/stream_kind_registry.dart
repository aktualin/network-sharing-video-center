import '../../core/protocol/protocol.dart';

/// Penyimpan jenis stream (`screen` / `camera` / `mic`) per sumber.
///
/// Remote mengirim `stream_started` **sebelum** `offer`, padahal sesi
/// PeerConnection baru dibuat saat offer ditangani. Kalau jenis disimpan di
/// dalam sesi, jenis=share layar hilang dan `onTrack` keliru menebak
/// `camera`. Penyimpanan di level manager menutup celah itu.
class StreamKindRegistry {
  final Map<String, StreamKind> _kinds = {};

  /// Kunci internal: `$deviceId:$streamId`.
  static String keyOf(String deviceId, String streamId) => '$deviceId:$streamId';

  /// Simpan jenis stream yang dilaporkan remote.
  void record(String deviceId, String streamId, StreamKind kind) {
    _kinds[keyOf(deviceId, streamId)] = kind;
  }

  /// Jenis yang tercatat untuk sumber, atau [fallback] bila belum ada.
  StreamKind kindOf(
    String deviceId,
    String streamId, {
    StreamKind fallback = StreamKind.camera,
  }) {
    return _kinds[keyOf(deviceId, streamId)] ?? fallback;
  }

  /// Whether jenis untuk sumber ini sudah pernah dilaporkan.
  bool has(String deviceId, String streamId) =>
      _kinds.containsKey(keyOf(deviceId, streamId));

  /// Hapus satu sumber (stream berhenti).
  void remove(String deviceId, String streamId) {
    _kinds.remove(keyOf(deviceId, streamId));
  }

  /// Hapus semua sumber milik satu perangkat (perangkat putus).
  void removeDevice(String deviceId) {
    final prefix = '$deviceId:';
    _kinds.removeWhere((key, _) => key.startsWith(prefix));
  }
}
