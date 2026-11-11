import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';

/// Token warna — lihat docs/09-ui-design.md.
abstract final class AppColors {
  static const bg = Color(0xFF202020);
  static const card = Color(0xFF2B2B2B);
  static const cardHover = Color(0xFF323232);
  static const border = Color(0xFF3A3A3A);
  static const text = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFFA0A0A0);
  static const onAir = Color(0xFFD13438);
  static const preview = Color(0xFFF7630C);
  static const standby = Color(0xFF6E6E6E);
  static const ok = Color(0xFF107C10);
  static const warn = Color(0xFFFCE100);
  static const err = Color(0xFFD13438);
}

abstract final class AppSpacing {
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 12.0;
  static const l = 16.0;
  static const xl = 24.0;
}

abstract final class AppRadius {
  static const chip = 4.0;
  static const control = 6.0;
  static const card = 8.0;
  static const panel = 12.0;
}

const _fontFallback = <String>[
  'Segoe UI Variable',
  'Segoe UI',
  'SF Pro Text',
  'Roboto',
];

/// Pilihan aksen yang ditawarkan di Pengaturan.
const accentSwatches = <int>[
  0xFF0078D4, // Windows blue
  0xFF0099BC,
  0xFF00B294,
  0xFF107C10,
  0xFFCA5010,
  0xFFD13438,
  0xFFC239B3,
  0xFF6B69D6,
];

AccentColor buildAccent(int argb) {
  final base = Color(argb);
  final hsl = HSLColor.fromColor(base);
  Color shift(double dl) =>
      hsl.withLightness((hsl.lightness + dl).clamp(0.0, 1.0)).toColor();
  return AccentColor.swatch({
    'darkest': shift(-0.30),
    'darker': shift(-0.20),
    'dark': shift(-0.10),
    'normal': base,
    'light': shift(0.10),
    'lighter': shift(0.20),
    'lightest': shift(0.30),
  });
}

FluentThemeData buildDarkTheme(int accentArgb) {
  final accent = buildAccent(accentArgb);
  final base = FluentThemeData.dark();
  return base.copyWith(
    accentColor: accent,
    scaffoldBackgroundColor: AppColors.bg,
    micaBackgroundColor: AppColors.bg,
    acrylicBackgroundColor: AppColors.bg.withValues(alpha: 0.6),
    cardColor: AppColors.card,
    // Segoe UI Variable hanya ada di Windows; di OS lain biarkan font sistem.
    typography: Platform.isWindows
        ? base.typography.apply(fontFamily: _fontFallback.first)
        : base.typography,
    navigationPaneTheme: base.navigationPaneTheme.merge(
      NavigationPaneThemeData(
        backgroundColor: Colors.transparent,
        overlayBackgroundColor: AppColors.card,
        highlightColor: accent,
        selectedIconColor: WidgetStateProperty.all(accent),
        unselectedIconColor: WidgetStateProperty.all(AppColors.textSecondary),
        selectedTextStyle: WidgetStateProperty.all(
          const TextStyle(color: AppColors.text, fontSize: 14),
        ),
        unselectedTextStyle: WidgetStateProperty.all(
          const TextStyle(color: AppColors.textSecondary, fontSize: 14),
        ),
      ),
    ),
  );
}
