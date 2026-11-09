import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:window_manager/legacy.dart';

import '../theme/app_theme.dart';

/// Title bar kustom: area drag + tombol caption Windows (di macOS tombol
/// lampu lalu lintas asli tetap dipakai, jadi hanya area drag).
class AppTitleBar extends StatelessWidget {
  const AppTitleBar({super.key, required this.title});

  final String title;

  static const double height = 32;

  @override
  Widget build(BuildContext context) {
    if (Platform.isMacOS) {
      return SizedBox(
        height: height,
        child: DragToMoveArea(
          child: Padding(
            padding: const EdgeInsets.only(left: 76),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(title,
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: height,
      child: WindowCaption(
        backgroundColor: Colors.transparent,
        brightness: Brightness.dark,
        title: Text(title,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
      ),
    );
  }
}
