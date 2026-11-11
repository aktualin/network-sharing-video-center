import 'package:flutter/material.dart';

/// Lebar jendela (dalam piksel logis) yang dipakai sebagai titik potong
/// layout. Nilai-nilai ini mengikuti breakpoint Fluent/Windows:
///
/// - `compact`  — < 760 px: satu kolom, panel disusun vertikal.
/// - `medium`   — 760–1199 px: dua kolom.
/// - `expanded` — ≥ 1200 px: tiga kolom atau lebih.
///
/// HP dalam potret biasanya < 760 px, tablet/HP potret lebar masuk
/// `medium`, dan tablet landscape atau monitor masuk `expanded`.
enum Breakpoint { compact, medium, expanded }

/// Utilitas responsif untuk UI remote (Material).
abstract final class Responsive {
  /// Lebar minimum untuk mode `compact` (di bawah ini = compact).
  static const double compactMax = 760;

  /// Lebar minimum untuk mode `medium` (di bawah ini = medium).
  static const double mediumMax = 1200;

  /// Hitung breakpoint dari lebar jendela.
  static Breakpoint ofWidth(double width) {
    if (width < compactMax) return Breakpoint.compact;
    if (width < mediumMax) return Breakpoint.medium;
    return Breakpoint.expanded;
  }

  /// Hitung breakpoint dari context.
  static Breakpoint of(BuildContext context) =>
      ofWidth(MediaQuery.sizeOf(context).width);

  /// Jumlah kolom ideal untuk grid aksi pada lebar tertentu.
  static int actionColumns(double width) {
    if (width < 420) return 1;
    if (width < compactMax) return 2;
    if (width < mediumMax) return 3;
    return 4;
  }

  /// Batasi lebar konten di layar lebar dan pusatkan agar tidak
  /// terlalu meregang.
  static Widget constrain(Widget child, {double maxWidth = 720}) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }

  /// Padding halaman yang menyesuaikan lebar.
  static EdgeInsets pagePadding(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    if (w < compactMax) return const EdgeInsets.all(12);
    if (w < mediumMax) return const EdgeInsets.all(16);
    return const EdgeInsets.all(24);
  }
}

extension ResponsiveContext on BuildContext {
  /// Breakpoint untuk context ini.
  Breakpoint get breakpoint => Responsive.of(this);

  /// `true` bila layout harus satu kolom / vertikal.
  bool get isCompact => breakpoint == Breakpoint.compact;

  /// `true` bila layout boleh dua kolom.
  bool get isMedium => breakpoint == Breakpoint.medium;

  /// `true` bila layout boleh tiga kolom atau lebih.
  bool get isExpanded => breakpoint == Breakpoint.expanded;

  /// Lebar jendela logical.
  double get screenWidth => MediaQuery.sizeOf(this).width;
}

/// Bungkus konten halaman agar lebarnya tidak melebar tanpa batas di
/// tablet/monitor, dan memakai padding yang menyesuaikan lebar.
class ResponsiveBody extends StatelessWidget {
  const ResponsiveBody({super.key, required this.child, this.maxWidth = 720});

  final Widget child;

  /// Lebar maksimum konten (piksel logis).
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(padding: Responsive.pagePadding(context), child: child),
      ),
    );
  }
}
