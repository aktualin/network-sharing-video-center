import 'package:fluent_ui/fluent_ui.dart';

import '../theme/app_theme.dart';

/// Kartu gelap dengan hover effect Fluent (100 ms). Dipakai oleh StatCard,
/// kartu Konten, baris Perangkat, dsb.
class HoverCard extends StatefulWidget {
  const HoverCard({
    super.key,
    required this.child,
    this.onTap,
    this.onDoubleTap,
    this.onSecondaryTapDown,
    this.padding = const EdgeInsets.all(AppSpacing.m),
    this.borderColor,
    this.borderWidth = 1,
    this.radius = AppRadius.card,
    this.color,
    this.hoverColor,
    this.selected = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final EdgeInsets padding;
  final Color? borderColor;
  final double borderWidth;
  final double radius;
  final Color? color;
  final Color? hoverColor;
  final bool selected;

  @override
  State<HoverCard> createState() => _HoverCardState();
}

class _HoverCardState extends State<HoverCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final accent = FluentTheme.of(context).accentColor;
    final interactive = widget.onTap != null || widget.onDoubleTap != null;
    final bg = _hover && interactive
        ? (widget.hoverColor ?? AppColors.cardHover)
        : (widget.color ?? AppColors.card);
    final border = widget.selected ? accent : (widget.borderColor ?? AppColors.border);

    return MouseRegion(
      cursor: interactive ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        onSecondaryTapDown: widget.onSecondaryTapDown,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          padding: widget.padding,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(widget.radius),
            border: Border.all(color: border, width: widget.selected ? 2 : widget.borderWidth),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
