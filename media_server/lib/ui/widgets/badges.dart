import 'package:fluent_ui/fluent_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/protocol/protocol.dart';
import '../theme/app_theme.dart';

class _Chip extends StatelessWidget {
  const _Chip({
    required this.text,
    required this.color,
    this.foreground = Colors.white,
    this.icon,
    this.outlined = false,
    this.pulse = false,
  });

  final String text;
  final Color color;
  final Color foreground;
  final IconData? icon;
  final bool outlined;
  final bool pulse;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: outlined ? color : foreground,
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.3,
    );

    // Teks dipotong (ellipsis) bila ruangnya mepet — mis. badge di kolom
    // tabel yang sempit — supaya chip tidak pernah overflow.
    Widget label() => Text(
      text,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: style,
    );

    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: outlined ? Colors.transparent : color,
        borderRadius: BorderRadius.circular(AppRadius.chip),
        border: outlined ? Border.all(color: color) : null,
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          final iconWidget = icon == null
              ? null
              : Icon(icon, size: 10, color: outlined ? color : foreground);
          if (!c.maxWidth.isFinite) {
            // Lebar tak terbatas (mis. di dalam `Wrap`): tanpa widget flex.
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (iconWidget != null) ...[
                  iconWidget,
                  const SizedBox(width: 4),
                ],
                label(),
              ],
            );
          }
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (iconWidget != null) ...[iconWidget, const SizedBox(width: 4)],
              Flexible(child: label()),
            ],
          );
        },
      ),
    );
    return pulse ? _Pulse(child: chip) : chip;
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse({required this.child});
  final Widget child;
  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween(begin: 0.7, end: 1.0).animate(_c),
    child: widget.child,
  );
}

/// Hijau < 50 ms, kuning 50–150, merah > 150. `null` = tidak ada data.
class PingBadge extends StatelessWidget {
  const PingBadge(this.ms, {super.key});
  final int? ms;

  static Color colorFor(int? ms) {
    if (ms == null) return AppColors.standby;
    if (ms < 50) return AppColors.ok;
    if (ms <= 150) return AppColors.warn;
    return AppColors.err;
  }

  @override
  Widget build(BuildContext context) {
    final c = colorFor(ms);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: c),
        ),
        const SizedBox(width: 6),
        Text(
          ms == null ? '—' : '$ms ms',
          style: TextStyle(
            fontFeatures: const [FontFeature.tabularFigures()],
            color: ms == null ? AppColors.textSecondary : null,
          ),
        ),
      ],
    );
  }
}

class TransportChip extends StatelessWidget {
  const TransportChip({super.key, this.protocol, this.relay = false});

  /// "udp" | "tcp" | null
  final String? protocol;
  final bool relay;

  @override
  Widget build(BuildContext context) {
    if (protocol == null) {
      return const _Chip(text: '—', color: AppColors.standby, outlined: true);
    }
    if (relay) {
      return _Chip(
        text: 'RELAY ${protocol!.toUpperCase()}',
        color: AppColors.preview,
        outlined: true,
      );
    }
    final isUdp = protocol!.toLowerCase() == 'udp';
    return _Chip(
      text: protocol!.toUpperCase(),
      color: isUdp ? AppColors.ok : FluentTheme.of(context).accentColor,
      outlined: true,
    );
  }
}

class OnAirBadge extends StatelessWidget {
  const OnAirBadge(this.status, {super.key, this.compact = false});
  final StageStatus status;
  final bool compact;

  @override
  Widget build(BuildContext context) => switch (status) {
    StageStatus.onAir => _Chip(
      text: compact ? 'AIR' : 'ON AIR',
      color: AppColors.onAir,
      icon: LucideIcons.circleDot,
      pulse: true,
    ),
    StageStatus.preview => _Chip(text: 'PREVIEW', color: AppColors.preview),
    StageStatus.standby => const _Chip(
      text: 'STANDBY',
      color: AppColors.standby,
      foreground: AppColors.text,
    ),
  };
}

class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key});
  @override
  Widget build(BuildContext context) => const _Chip(
    text: 'LIVE',
    color: AppColors.onAir,
    icon: LucideIcons.circleDot,
    pulse: true,
  );
}

class RoleBadge extends StatelessWidget {
  const RoleBadge(this.role, {super.key});
  final Role role;
  @override
  Widget build(BuildContext context) => role == Role.operator
      ? _Chip(text: 'OPERATOR', color: FluentTheme.of(context).accentColor)
      : const _Chip(text: 'SOURCE', color: AppColors.standby, outlined: true);
}
