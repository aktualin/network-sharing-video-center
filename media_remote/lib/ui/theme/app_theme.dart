import 'package:flutter/material.dart';

/// Token warna remote — samakan dengan server (Fluent dark).
class AppColors {
  static const background = Color(0xFF202020);
  static const surface = Color(0xFF2B2B2B);
  static const surfaceAlt = Color(0xFF3A3A3A);
  static const accent = Color(0xFF0078D4);
  static const onAir = Color(0xFFD13438);
  static const preview = Color(0xFFF7630C);
  static const success = Color(0xFF107C10);
  static const warning = Color(0xFFFFB900);
  static const text = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFFBFBFBF);

  /// Garis pemisah tipis (kartu, input, divider).
  static const border = Color(0xFF3A3A3A);

  /// Garis yang lebih tegas, untuk elemen terfokus/terpilih.
  static const borderStrong = Color(0xFF4A4A4A);
}

class AppSpacing {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
}

/// Sudut membulat yang konsisten di seluruh aplikasi.
class AppRadius {
  static const chip = 6.0;
  static const control = 8.0;
  static const card = 12.0;
}

ThemeData buildDarkTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  final cardShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppRadius.card),
    side: const BorderSide(color: AppColors.border),
  );
  final controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppRadius.control),
  );
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.background,
    colorScheme: base.colorScheme.copyWith(
      primary: AppColors.accent,
      secondary: AppColors.accent,
      surface: AppColors.surface,
      error: AppColors.onAir,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.surface,
      foregroundColor: AppColors.text,
      elevation: 0,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      elevation: 0,
      shape: cardShape,
      margin: EdgeInsets.zero,
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.border,
      thickness: 1,
      space: 1,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surfaceAlt,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.control),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.control),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.control),
        borderSide: const BorderSide(color: AppColors.accent, width: 2),
      ),
      labelStyle: const TextStyle(color: AppColors.textSecondary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.accent,
        foregroundColor: Colors.white,
        shape: controlShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.text,
        side: const BorderSide(color: AppColors.borderStrong),
        shape: controlShape,
      ),
    ),
    // Navigasi: bottom bar di HP, rail di tablet/monitor.
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.surface,
      indicatorColor: AppColors.accent.withValues(alpha: 0.25),
      labelTextStyle: WidgetStateProperty.all(
        const TextStyle(fontSize: 12, color: AppColors.textSecondary),
      ),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        return IconThemeData(
          size: 22,
          color: states.contains(WidgetState.selected)
              ? AppColors.accent
              : AppColors.textSecondary,
        );
      }),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: AppColors.surface,
      indicatorColor: AppColors.accent.withValues(alpha: 0.25),
      selectedIconTheme: const IconThemeData(color: AppColors.accent, size: 22),
      unselectedIconTheme: const IconThemeData(
        color: AppColors.textSecondary,
        size: 22,
      ),
      selectedLabelTextStyle: const TextStyle(color: AppColors.text),
      unselectedLabelTextStyle: const TextStyle(color: AppColors.textSecondary),
    ),
    textTheme: base.textTheme.apply(
      bodyColor: AppColors.text,
      displayColor: AppColors.text,
    ),
  );
}
