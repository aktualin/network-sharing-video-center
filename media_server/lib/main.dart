// window_manager 0.6 menandai API 0.5 (windowManager/WindowOptions) deprecated,
// tetapi API nativeapi penggantinya belum stabil; tetap pakai legacy dulu.
// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_acrylic/flutter_acrylic.dart' as acrylic;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/legacy.dart';

import 'core/config/config_store.dart';
import 'ui/shell/app_shell.dart';
import 'ui/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Wajib sebelum Player() dibuat (B9.3, pemutar berkas di slot).
  MediaKit.ensureInitialized();
  await _setupWindow();
  runApp(const ProviderScope(child: NsvcApp()));
}

/// Siapkan jendela desktop (ukuran, efek, tampil).
///
/// Setiap langkah dibungkus try/catch: bila `window_manager` atau
/// `flutter_acrylic` gagal (DWM bermasalah di Windows, efek tidak didukung),
/// aplikasi tetap harus tampil — bukan jendela hitam yang tidak bisa dikendalikan.
Future<void> _setupWindow() async {
  if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) return;

  try {
    await windowManager.ensureInitialized();
  } catch (e) {
    _stderr('window_manager gagal diinisialisasi: $e');
    return;
  }

  try {
    await acrylic.Window.initialize();
  } catch (e) {
    _stderr('flutter_acrylic gagal diinisialisasi: $e');
    // Lanjut tanpa efek jendela; jendela tetap bisa ditampilkan.
  }

  const options = WindowOptions(
    size: Size(1280, 800),
    minimumSize: Size(1100, 680),
    center: true,
    backgroundColor: Colors.transparent,
    skipTaskbar: false,
    titleBarStyle: TitleBarStyle.hidden,
    title: 'NSVC Server',
  );
  try {
    await windowManager.waitUntilReadyToShow(options, () async {
      await _applyWindowEffect();
      await windowManager.show();
      await windowManager.focus();
    });
  } catch (e) {
    _stderr('gagal menyiapkan jendela: $e');
    // Tanpa `waitUntilReadyToShow` jendela tetap perlu shown manual.
    try {
      await windowManager.show();
    } catch (_) {
      // Tidak ada yang bisa dilakukan; Flutter tetap akan merender.
    }
  }
}

void _stderr(String message) {
  // ignore: avoid_print
  print('[NSVC] $message');
}

/// Acrylic di Windows 10, Mica di Windows 11, solid di macOS/Linux.
Future<void> _applyWindowEffect() async {
  try {
    if (Platform.isWindows) {
      await _applyWindowsEffect();
    } else if (Platform.isMacOS) {
      await acrylic.Window.setEffect(
        effect: acrylic.WindowEffect.solid,
        color: AppColors.bg,
        dark: true,
      );
      await acrylic.Window.makeTitlebarTransparent();
      await acrylic.Window.enableFullSizeContentView();
    } else {
      await acrylic.Window.setEffect(
        effect: acrylic.WindowEffect.solid,
        color: AppColors.bg,
        dark: true,
      );
    }
  } catch (_) {
    // Efek jendela opsional; abaikan bila platform tidak mendukung.
  }
}

int _windowsBuildNumber() {
  // "Windows 10 Pro" 10.0 (Build 22631) → 22631
  final m = RegExp(r'Build (\d+)').firstMatch(Platform.operatingSystemVersion);
  return int.tryParse(m?.group(1) ?? '') ?? 0;
}

/// Efek jendela Windows dengan fallback bertingkat.
///
/// Mica hanya ada di Windows 11 (build ≥ 22000); acrylic butuh Windows 10
/// 1803+ dan DWM yang aktif. Di VM/RDP atau driver GPU bermasalah keduanya
/// bisa gagal — kegagalan **tidak boleh** meninggalkan jendela transparan
/// (yang tampak hitam), jadi selalu jatuh ke efek `solid`.
Future<void> _applyWindowsEffect() async {
  final build = _windowsBuildNumber();
  final candidates = <acrylic.WindowEffect>[
    if (build >= 22000) acrylic.WindowEffect.mica,
    acrylic.WindowEffect.acrylic,
    acrylic.WindowEffect.solid,
  ];

  for (final effect in candidates) {
    try {
      await acrylic.Window.setEffect(
        effect: effect,
        color: effect == acrylic.WindowEffect.solid
            ? AppColors.bg
            : AppColors.bg.withValues(alpha: 0.6),
        dark: true,
      );
      return;
    } catch (e) {
      _stderr('efek jendela ${effect.name} gagal: $e');
    }
  }
  _stderr('semua efek jendela gagal; memakai warna latar aplikasi');
}

class NsvcApp extends ConsumerWidget {
  const NsvcApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cfg = ref.watch(configValueProvider);
    return FluentApp(
      title: 'NSVC Server',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: buildDarkTheme(cfg.accentColor),
      theme: buildDarkTheme(cfg.accentColor),
      home: const AppShell(),
    );
  }
}
