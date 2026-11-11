import 'package:fluent_ui/fluent_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_theme.dart';

class DeviceAvatar extends StatelessWidget {
  const DeviceAvatar({
    super.key,
    required this.name,
    this.online = true,
    this.size = 32,
    this.icon = LucideIcons.smartphone,
  });

  final String name;
  final bool online;
  final double size;
  final IconData icon;

  Color _colorFor(String s) {
    final h = s.codeUnits.fold<int>(0, (a, c) => (a * 31 + c) & 0x7fffffff);
    return HSLColor.fromAHSL(1, (h % 360).toDouble(), 0.45, 0.40).toColor();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: _colorFor(name),
              borderRadius: BorderRadius.circular(size * 0.25),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: size * 0.5, color: Colors.white),
          ),
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: size * 0.32,
              height: size * 0.32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: online ? AppColors.ok : AppColors.standby,
                border: Border.all(color: AppColors.bg, width: 2),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
