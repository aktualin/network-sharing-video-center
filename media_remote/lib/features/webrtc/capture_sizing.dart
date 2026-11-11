import '../../core/protocol/protocol.dart';

/// Lebar video standar untuk preset (atau adaptif bila `auto`).
///
/// `auto` menurunkan resolusi seiring bertambahnya jumlah PC yang menerima
/// stream supaya total bitrate tetap wajar di jaringan lokal.
int adaptiveWidth(int pcCount, ResolutionPreset preset) {
  if (preset != ResolutionPreset.auto) return preset.width;
  if (pcCount <= 2) return 1280; // 720p
  if (pcCount <= 4) return 960; // ~540p
  return 640; // 480p (5+ PC)
}

/// Tinggi video standar untuk preset (atau adaptif bila `auto`).
int adaptiveHeight(int pcCount, ResolutionPreset preset) {
  if (preset != ResolutionPreset.auto) return preset.height;
  if (pcCount <= 2) return 720;
  if (pcCount <= 4) return 540;
  return 480;
}

/// Jumlah target encode yang benar-benar dipakai HP.
///
/// Saat relay aktif (ada hub), HP hanya membuka **satu** `PeerSession` — ke
/// hub — jadi resolusi adaptif tidak boleh turun karena jumlah PC tujuan.
/// Fungsi ini yang dipakai semua perhitungan ukuran capture supaya HP tidak
/// mengirim 480p hanya karena 8 PC terhubung padahal ia cuma encode 1×.
int effectiveEncodeTargets({required bool relayActive, required int pcCount}) {
  if (relayActive) return 1;
  return pcCount < 0 ? 0 : pcCount;
}

/// Skala output yang diminta user di HP (encoder downscale).
///
/// Ini "zoom" tambahan: 100% = ukuran preset apa adanya, 75% = tiga perempat,
/// 50% = setengah. Berlaku untuk semua mode share.
enum CaptureScale {
  full(1.0),
  threeQuarter(0.75),
  half(0.5);

  const CaptureScale(this.percent);

  /// Persentase ukuran terhadap target preset.
  final double percent;

  /// Faktor `scaleResolutionDownBy` untuk encoder (selalu ≥ 1).
  ///
  /// Encoder hanya bisa memperkecil, jadi 75% berarti turunkan 1/0.75.
  double get scaleDownBy => 1.0 / percent;

  /// Label untuk UI.
  String get label => '${(percent * 100).round()}%';

  static CaptureScale fromWire(String? s) =>
      values.firstWhere((e) => e.name == s, orElse: () => CaptureScale.full);
}

/// Tinggi referensi 1080p — dipakai server untuk menghitung `scaleDown`.
const referenceHeight = 1080;

/// Faktor downscale encoder untuk preset, relatif terhadap 1080p.
///
/// Sama dengan `QualityAssignment.scaleDown` di server supaya tidak ada
/// dua konvensi yang berbeda: preset 480p = 1080/480 = 2.25, 720p = 1.5,
/// 1080p = 1.0.
///
/// `auto` tidak mengunci apa pun — server yang memutuskan lewat
/// QualityManager.
double presetScaleDown(ResolutionPreset preset) => switch (preset) {
  ResolutionPreset.p480 => referenceHeight / 480,
  ResolutionPreset.p720 => referenceHeight / 720,
  ResolutionPreset.p1080 => 1.0,
  ResolutionPreset.auto => 1.0,
};

/// Ubah `scaleDown` dari server (relatif terhadap 1080p) menjadi faktor yang
/// relatif terhadap capture lokal HP.
///
/// Server menghitung `scaleDown = 1080 / tinggiProfil`, jadi nilainya
/// relatif terhadap capture 1080p. Padahal capture HP bisa sudah 480p — kalau
/// faktor itu dipakai mentah, hasilnya 480p di-downscale lagi jadi 213p.
///
/// - `captureHeight` null → capture tidak dikontrol (mode layar): faktor
///   server dipakai apa adanya.
/// - `captureHeight` diisi → target server adalah `1080 / serverScaleDown`,
///   jadi faktor yang benar adalah `captureHeight / target`.
double serverScaleToCapture({
  required double serverScaleDown,
  required int? captureHeight,
}) {
  if (captureHeight == null || captureHeight <= 0) return serverScaleDown;
  final targetHeight = referenceHeight / serverScaleDown;
  if (targetHeight <= 0) return serverScaleDown;
  final factor = captureHeight / targetHeight;
  // Encoder tidak bisa memperbesar — minimal 1.0.
  return factor < 1.0 ? 1.0 : factor;
}

/// Gabungkan downscale yang diminta server dengan yang diminta user.
///
/// Keduanya sama-sama "turunkan ukuran" dan sudah relatif terhadap capture
/// lokal, jadi yang lebih agresif menang.
double effectiveScaleDown({
  required double serverScaleDown,
  required double userScaleDown,
}) => serverScaleDown > userScaleDown ? serverScaleDown : userScaleDown;

/// Rencana perubahan ukuran capture untuk satu perangkat.
///
/// Dipisah dari widget dan dari WebRTC supaya seluruh perhitungan bisa diuji
/// tanpa native.
class CapturePlan {
  const CapturePlan({
    required this.preset,
    required this.scale,
    this.reopenCapture = false,
    this.captureWidth,
    this.captureHeight,
    required this.encoderScaleDown,
  });

  final ResolutionPreset preset;
  final CaptureScale scale;

  /// True kalau capture perlu dibuka ulang pada ukuran baru.
  ///
  /// Hanya untuk mode **kamera**: `MediaStreamTrack.applyConstraints` di
  /// flutter_webrtc tidak mengubah ukuran frame, jadi kamera harus
  /// dibuka ulang. Layar (MediaProjection) terkunci ke ukuran layar —
  /// tidak bisa di-resize sama sekali.
  final bool reopenCapture;

  /// Ukuran capture baru (null kalau capture tidak dibuka ulang).
  final int? captureWidth;
  final int? captureHeight;

  /// Faktor `scaleResolutionDownBy` yang harus dipasang di encoder.
  final double encoderScaleDown;
}

/// Susun rencana perubahan ukuran capture.
///
/// - **Kamera**: preset membuka ulang kamera pada ukuran target, lalu zoom
///   user diterapkan lewat encoder.
/// - **Layar**: preset tidak bisa mengubah ukuran MediaProjection, jadi
///   preset dan zoom sama-sama diterapkan lewat encoder.
CapturePlan planCapture({
  required StreamKind kind,
  required ResolutionPreset preset,
  required CaptureScale scale,
  required int pcCount,
}) {
  final w = adaptiveWidth(pcCount, preset);
  final h = adaptiveHeight(pcCount, preset);

  if (kind == StreamKind.camera) {
    return CapturePlan(
      preset: preset,
      scale: scale,
      reopenCapture: true,
      captureWidth: w,
      captureHeight: h,
      encoderScaleDown: scale.scaleDownBy,
    );
  }

  // Layar: capture terkunci di ukuran layar → turunkan lewat encoder.
  return CapturePlan(
    preset: preset,
    scale: scale,
    encoderScaleDown: presetScaleDown(preset) * scale.scaleDownBy,
  );
}

/// Constraint video untuk `getUserMedia`/`getDisplayMedia`.
///
/// Dipisah supaya bisa diuji tanpa WebRTC native.
Map<String, dynamic> videoConstraints({
  required int width,
  required int height,
  int frameRate = 30,
  String? facingMode,
}) => {
  'width': {'ideal': width},
  'height': {'ideal': height},
  'frameRate': {'ideal': frameRate},
  'facingMode': ?facingMode,
};
