/// Keputusan capture mikrofon saat berbagi layar — logika **murni**.
///
/// Android `getDisplayMedia` **tidak pernah** mengembalikan track audio
/// (`flutter_webrtc` → `GetUserMediaImpl.getDisplayMedia` selalu mengisi
/// array `audioTracks` kosong), jadi flag `audio: true` diabaikan. Mikrofon
/// harus dicapture terpisah lewat `getUserMedia` lalu track-nya digabung ke
/// stream yang sama.
///
/// Modul ini memisahkan *keputusan* (harus capture mic atau tidak) dari
/// *eksekusi* (panggilan `getUserMedia`), supaya keputusannya bisa diuji
/// tanpa perangkat nyata — lewat `flutter test`.
library;

/// Rencana capture mikrofon.
enum MicCapturePlan {
  /// Stream sudah punya track audio — tidak perlu capture apa pun.
  alreadyHasAudio,

  /// Mikrofon harus dicapture terpisah lalu track-nya digabung ke stream.
  captureAndAttach,

  /// Mikrofon tidak dipakai — stream tetap video-only.
  skip,
}

/// Susun rencana capture mikrofon.
///
/// [wantMic] = pengguna mengaktifkan mikrofon (pengaturan / parameter
/// `withMic`), [existingAudioTracks] = jumlah track audio yang sudah ada di
/// stream hasil capture.
MicCapturePlan planMicCapture({
  required bool wantMic,
  required int existingAudioTracks,
}) {
  if (existingAudioTracks > 0) return MicCapturePlan.alreadyHasAudio;
  if (!wantMic) return MicCapturePlan.skip;
  return MicCapturePlan.captureAndAttach;
}

/// Keterangan singkat rencana (untuk log).
String describeMicCapturePlan(MicCapturePlan plan) => switch (plan) {
  MicCapturePlan.alreadyHasAudio => 'stream sudah punya track audio',
  MicCapturePlan.captureAndAttach =>
    'mikrofon dicapture terpisah lalu digabung ke stream',
  MicCapturePlan.skip => 'tanpa mikrofon (diminta tidak ada atau ditolak)',
};
