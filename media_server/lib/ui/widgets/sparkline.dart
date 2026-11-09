import 'package:fluent_ui/fluent_ui.dart';

import '../theme/app_theme.dart';

/// Grafik garis mini untuk riwayat ping/bitrate.
class Sparkline extends StatelessWidget {
  const Sparkline({
    super.key,
    required this.values,
    this.color,
    this.height = 40,
    this.maxValue,
    this.fill = true,
    this.threshold,
  });

  final List<double> values;
  final Color? color;
  final double height;
  final double? maxValue;
  final bool fill;

  /// Garis putus-putus horizontal (mis. ambang 150 ms).
  final double? threshold;

  @override
  Widget build(BuildContext context) {
    final c = color ?? FluentTheme.of(context).accentColor;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _SparkPainter(values, c, maxValue, fill, threshold),
      ),
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.color, this.maxValue, this.fill, this.threshold);
  final List<double> values;
  final Color color;
  final double? maxValue;
  final bool fill;
  final double? threshold;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) {
      final p = Paint()..color = AppColors.border;
      canvas.drawLine(Offset(0, size.height / 2), Offset(size.width, size.height / 2), p);
      return;
    }
    final maxV = (maxValue ?? values.reduce((a, b) => a > b ? a : b)).clamp(1e-6, double.infinity);
    final dx = size.width / (values.length - 1);
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = i * dx;
      final y = size.height - (values[i] / maxV).clamp(0.0, 1.0) * size.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    if (fill) {
      final fillPath = Path.from(path)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(
        fillPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withValues(alpha: 0.35), color.withValues(alpha: 0.0)],
          ).createShader(Offset.zero & size),
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
    if (threshold != null) {
      final y = size.height - (threshold! / maxV).clamp(0.0, 1.0) * size.height;
      final p = Paint()
        ..color = AppColors.err.withValues(alpha: 0.6)
        ..strokeWidth = 1;
      for (double x = 0; x < size.width; x += 6) {
        canvas.drawLine(Offset(x, y), Offset(x + 3, y), p);
      }
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      old.values != values || old.color != color || old.maxValue != maxValue || old.threshold != threshold;
}
