import 'package:fluent_ui/fluent_ui.dart';

import '../theme/app_theme.dart';

/// Bar vertikal animasi; `level` 0..1. Hijau → kuning (>0.7) → merah (>0.9).
class VuMeter extends StatelessWidget {
  const VuMeter({
    super.key,
    required this.level,
    this.width = 8,
    this.height = 120,
    this.segments = 20,
  });

  final double level;
  final double width;
  final double height;
  final int segments;

  @override
  Widget build(BuildContext context) {
    final lit = (level.clamp(0.0, 1.0) * segments).round();
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: AppColors.border),
      ),
      padding: const EdgeInsets.all(1),
      child: Column(
        children: [
          for (var i = segments - 1; i >= 0; i--)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 0.5),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 80),
                  decoration: BoxDecoration(
                    color: i < lit ? _segmentColor(i / segments) : AppColors.border.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Color _segmentColor(double pos) {
    if (pos > 0.9) return AppColors.err;
    if (pos > 0.7) return AppColors.warn;
    return AppColors.ok;
  }
}
