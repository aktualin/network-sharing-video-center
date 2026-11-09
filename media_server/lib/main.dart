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

Future<void> _setupWindow() async {
  if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) return;

  await windowManager.ensureInitialized();
  await acrylic.Window.initialize();

  const options = WindowOptions(
    size: Size(1280, 800),
    minimumSize: Size(1100, 680),
    center: true,
    backgroundColor: Colors.transparent,
    skipTaskbar: false,
    titleBarStyle: TitleBarStyle.hidden,
    title: 'NSVC Server',
  );
  await windowManager.waitUntilReadyToShow(options, () async {
    await _applyWindowEffect();
    await windowManager.show();
    await windowManager.focus();
  });
}

/// Acrylic di Windows 10, Mica di Windows 11, solid di macOS/Linux.
Future<void> _applyWindowEffect() async {
  try {
    if (Platform.isWindows) {
      final build = _windowsBuildNumber();
      final effect = build >= 22000 ? acrylic.WindowEffect.mica : acrylic.WindowEffect.acrylic;
      await acrylic.Window.setEffect(
        effect: effect,
        color: AppColors.bg.withValues(alpha: 0.6),
        dark: true,
      );
    } else if (Platform.isMacOS) {
      await acrylic.Window.setEffect(effect: acrylic.WindowEffect.solid, color: AppColors.bg, dark: true);
      await acrylic.Window.makeTitlebarTransparent();
      await acrylic.Window.enableFullSizeContentView();
    } else {
      await acrylic.Window.setEffect(effect: acrylic.WindowEffect.solid, color: AppColors.bg, dark: true);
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
