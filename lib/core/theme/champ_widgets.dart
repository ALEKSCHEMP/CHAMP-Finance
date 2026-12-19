import 'package:material_ui/material_ui.dart';

import 'champ_theme.dart';

/// Monochrome card with subtle 1px border and hover elevation highlight (macOS/Web).
class ChampCard extends StatefulWidget {
  const ChampCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.onTap,
    this.backgroundColor,
    this.borderRadius = 10,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? backgroundColor;
  final double borderRadius;

  @override
  State<ChampCard> createState() => _ChampCardState();
}

class _ChampCardState extends State<ChampCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final borderColor =
        (_hovered && widget.onTap != null) ? c.borderStrong : c.border;

    final card = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      padding: widget.padding,
      decoration: BoxDecoration(
        color: widget.backgroundColor ?? c.bgPrimary,
        borderRadius: BorderRadius.circular(widget.borderRadius),
        border: Border.all(color: borderColor),
      ),
      child: widget.child,
    );

    if (widget.onTap == null) {
      return MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: card,
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: card,
      ),
    );
  }
}

/// High-contrast inverted monochrome primary button (white on OLED dark, black on Crisp light).
class ChampPrimaryButton extends StatelessWidget {
  const ChampPrimaryButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.minHeight = 44,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Material(
      color: onPressed == null
          ? c.accentBg.withValues(alpha: 0.4)
          : c.accentBg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: BoxConstraints(minHeight: minHeight),
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: c.borderStrong),
          ),
          alignment: Alignment.center,
          child: DefaultTextStyle(
            style: TextStyle(
              color: c.accentText,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
            child: IconTheme(
              data: IconThemeData(color: c.accentText, size: 16),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Minimalist outline monochrome button with crisp 1px border.
class ChampOutlineButton extends StatefulWidget {
  const ChampOutlineButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    this.minHeight = 44,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double minHeight;

  @override
  State<ChampOutlineButton> createState() => _ChampOutlineButtonState();
}

class _ChampOutlineButtonState extends State<ChampOutlineButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return MouseRegion(
      cursor: widget.onPressed != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: widget.onPressed,
          borderRadius: BorderRadius.circular(8),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            constraints: BoxConstraints(minHeight: widget.minHeight),
            padding: widget.padding,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _hovered ? c.borderStrong : c.border,
              ),
            ),
            alignment: Alignment.center,
            child: DefaultTextStyle(
              style: TextStyle(
                color: c.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
              child: IconTheme(
                data: IconThemeData(color: c.textPrimary, size: 16),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Monospace badge (outlined or inverted).
class ChampBadge extends StatelessWidget {
  const ChampBadge({
    super.key,
    required this.label,
    this.inverted = false,
  });

  final String label;
  final bool inverted;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: inverted ? c.accentBg : Colors.transparent,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: inverted ? c.borderStrong : c.border,
        ),
      ),
      child: Text(
        label,
        style: ChampTypography.mono(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: inverted ? c.accentText : c.textSecondary,
        ),
      ),
    );
  }
}

/// Segmented control used for currency switcher and analytics tabs.
class ChampSegmentedControl<T> extends StatelessWidget {
  const ChampSegmentedControl({
    super.key,
    required this.items,
    required this.selected,
    required this.labelBuilder,
    required this.onSelected,
  });

  final List<T> items;
  final T selected;
  final String Function(T value) labelBuilder;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: c.border),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: items.map((item) {
            final isActive = item == selected;
            return GestureDetector(
              onTap: () => onSelected(item),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: isActive ? c.accentBg : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  labelBuilder(item),
                  style: ChampTypography.mono(
                    fontSize: 11,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                    color: isActive ? c.accentText : c.textSecondary,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}
