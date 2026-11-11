import 'package:fluent_ui/fluent_ui.dart';

/// Utilitas responsif untuk UI server (Fluent).
///
/// Semua angka di bawah ini memakai **lebar area konten** (bukan lebar
/// jendela), karena sidebar memakan 48–240 px. Halaman cukup mengukur
/// lebarnya lewat `LayoutBuilder` lalu memanggil helper statis di sini,
/// sehingga tata letak konsisten di 800×600 sampai 4K.
abstract final class Responsive {
  /// Lebar minimum untuk satu kolom kartu statistik.
  static const double statSingleMax = 480;

  /// Lebar minimum untuk dua kolom kartu statistik.
  static const double statDoubleMax = 820;

  /// Lebar minimum untuk tiga kolom kartu statistik.
  static const double statTripleMax = 1180;

  /// Lebar minimum untuk empat kolom kartu statistik.
  static const double statQuadMax = 1500;

  /// Lebar di bawah ini area konten hanya muat satu kolom utama.
  static const double contentSingleMax = 820;

  /// Lebar di bawah ini tabel perangkat disederhanakan.
  static const double tableCompactMax = 1180;

  /// Lebar di bawah ini detail perangkat pindah ke baris sendiri.
  static const double detailPanelMax = 1320;

  /// Lebar di bawah ini Stage disusun vertikal.
  static const double stageStackMax = 1100;

  /// Hitung breakpoint dari lebar area konten.
  static Breakpoint ofWidth(double width) {
    if (width < 760) return Breakpoint.compact;
    if (width < 1200) return Breakpoint.medium;
    return Breakpoint.expanded;
  }

  /// Jumlah kolom ideal untuk kartu statistik pada lebar tertentu.
  static int statColumns(double width) {
    if (width < statSingleMax) return 1;
    if (width < statDoubleMax) return 2;
    if (width < statTripleMax) return 3;
    if (width < statQuadMax) return 4;
    return 5;
  }

  /// Jumlah kolom ideal untuk blok konten utama (QR, daftar HP, program).
  static int contentColumns(double width) {
    if (width < contentSingleMax) return 1;
    if (width < 1320) return 2;
    return 3;
  }

  /// Lebar satu kartu statistik untuk [columns] kolom pada [width].
  static double cardWidth(double width, int columns, double gap) {
    if (columns <= 1) return width;
    return (width - gap * (columns - 1)) / columns;
  }

  /// Padding halaman yang menyesuaikan lebar.
  static EdgeInsets pagePadding(double width) {
    if (width < 700) return const EdgeInsets.all(12);
    if (width < 1200) return const EdgeInsets.all(16);
    return const EdgeInsets.all(24);
  }
}

/// Titik potong layout yang dipakai bersama seluruh halaman server.
enum Breakpoint { compact, medium, expanded }

extension ResponsiveContext on BuildContext {
  /// Lebar jendela logical.
  double get screenWidth => MediaQuery.sizeOf(this).width;

  /// Breakpoint berdasarkan lebar jendela.
  Breakpoint get breakpoint => Responsive.ofWidth(screenWidth);

  /// `true` bila layout harus satu kolom / vertikal.
  bool get isCompact => breakpoint == Breakpoint.compact;

  /// `true` bila layout boleh dua kolom.
  bool get isMedium => breakpoint == Breakpoint.medium;

  /// `true` bila layout boleh tiga kolom atau lebih.
  bool get isExpanded => breakpoint == Breakpoint.expanded;
}
