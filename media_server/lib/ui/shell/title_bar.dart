import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:window_manager/legacy.dart';

import '../theme/app_theme.dart';

/// Title bar kustom: area drag + tombol caption Windows (di macOS tombol
/// lampu lalu lintas asli tetap dipakai, jadi hanya area drag).
class AppTitleBar extends StatelessWidget {
  const AppTitleBar({super.key, required this.title, this.onMenu, this.menuOpen = false});

  final String title;

  /// Tombol ☰ buka/tutup sidebar; selalu terlihat di title bar.
  final VoidCallback? onMenu;
  final bool menuOpen;

  static const double height = 32;

  Widget _menuButton() => Tooltip(
        message: menuOpen ? 'Tutup sidebar' : 'Buka sidebar',
        child: IconButton(
          icon: const Icon(FluentIcons.global_nav_button, size: 14),
          onPressed: onMenu,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final label = Text(title,
        style: const TextStyle(color: AppColors.textSecondary, fontSize: 12));
    if (Platform.isMacOS) {
      return SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.only(left: 76),
          child: Row(
            children: [
              if (onMenu != null) _menuButton(),
              const SizedBox(width: 8),
              Expanded(
                child: DragToMoveArea(
                  child: Align(alignment: Alignment.centerLeft, child: label),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      height: height,
      child: Row(
        children: [
          if (onMenu != null) ...[const SizedBox(width: 4), _menuButton()],
          Expanded(
            child: WindowCaption(
              backgroundColor: Colors.transparent,
              brightness: Brightness.dark,
              title: label,
            ),
          ),
        ],
      ),
    );
  }
}
