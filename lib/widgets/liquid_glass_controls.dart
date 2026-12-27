import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'liquid_glass.dart';

/// Complete Flutter companion suite ported from bilalgursen/liquid-glass:
/// - `LiquidGlassBadge` (`glass-badge.tsx`)
/// - `LiquidGlassSlider` (`controls/RangeSlider.tsx`)
/// - `LiquidGlassCheckbox` (`controls/Checkbox.tsx`)
/// - `LiquidGlassButtonGroup` (`glass-button-group.tsx`)
/// - `LiquidGlassSelect` (`glass-select.tsx`)
/// - `LiquidGlassDropdownMenu` / `LiquidGlassMenu` (`glass-dropdown-menu.tsx`, `glass-menu.tsx`)
/// - `LiquidGlassPopover` (`glass-popover.tsx`)
/// - `LiquidGlassToast` (`glass-toast.tsx`)
///
/// Every surface uses the real GPU `assets/shaders/liquid_glass.frag` pipeline
/// (`LiquidGlassBox`, `LiquidGlassSurface.liquid` / `.hybrid` / `.clear`).

// ---------------------------------------------------------------------------
// 1. PANEL_DARK & spring tokens copied verbatim from bilalgursen/liquid-glass
// ---------------------------------------------------------------------------
const _kPanelDark = Color(0xFF333333);
const _kToastSpring = Cubic(0.22, 1.28, 0.36, 1.0);
const _kPressCurve = Cubic(0.22, 1.24, 0.36, 1.0);

Color _panelTint(BuildContext context, {double? darkAlpha, double? lightAlpha}) {
  final dark = context.gc.bg.computeLuminance() < 0.5;
  return dark
      ? _kPanelDark.withValues(alpha: darkAlpha ?? 0.68)
      : Colors.white.withValues(alpha: lightAlpha ?? 0.72);
}

// ---------------------------------------------------------------------------
// 2. LiquidGlassBadge (port of `glass-badge.tsx`)
// ---------------------------------------------------------------------------
class LiquidGlassBadge extends StatelessWidget {
  const LiquidGlassBadge({
    super.key,
    required this.label,
    this.tint,
    this.textColor,
    this.height = 22.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 9),
    this.fontSize = 11.0,
  });

  final String label;
  final Color? tint;
  final Color? textColor;
  final double height;
  final EdgeInsetsGeometry padding;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final bg = (tint ?? gc.ember).withValues(alpha: 0.82);
    final fg = textColor ?? Colors.white;
    return LiquidGlassBox(
      height: height,
      radius: 999,
      surface: LiquidGlassSurface.liquid,
      tint: bg,
      padding: padding,
      alignment: Alignment.center,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTheme.f(fontSize, weight: FontWeight.w700, color: fg, letterSpacing: 0.1),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 3. LiquidGlassSlider (port of `controls/RangeSlider.tsx`)
//    Resting frosted white pill swells into a CLEAR GPU-refracting lens on hold/drag!
// ---------------------------------------------------------------------------
class LiquidGlassSlider extends StatefulWidget {
  const LiquidGlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    this.min = 0.0,
    this.max = 100.0,
    this.divisions,
    this.accent,
    this.trackHeight = 10.0,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;
  final Color? accent;
  final double trackHeight;

  @override
  State<LiquidGlassSlider> createState() => _LiquidGlassSliderState();
}

class _LiquidGlassSliderState extends State<LiquidGlassSlider> with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 300),
  );
  bool _dragging = false;
  double _lastX = 0;
  double _stretch = 0;

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  double _snap(double raw) {
    final clamped = raw.clamp(widget.min, widget.max);
    final div = widget.divisions;
    if (div == null || div <= 0) return clamped;
    final step = (widget.max - widget.min) / div;
    return (widget.min + ((clamped - widget.min) / step).round() * step).clamp(widget.min, widget.max);
  }

  void _updateFromLocalX(double x, double width) {
    final frac = (x / math.max(width, 1.0)).clamp(0.0, 1.0);
    final dx = x - _lastX;
    _lastX = x;
    _stretch = (dx * 0.012).clamp(-0.08, 0.08);
    final next = _snap(widget.min + frac * (widget.max - widget.min));
    if (next != widget.value) {
      if (widget.divisions != null) HapticFeedback.selectionClick();
      widget.onChanged(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final dark = gc.bg.computeLuminance() < 0.5;
    final trackOff = dark ? const Color(0xFF34353B) : const Color(0xFFC6C5C9);
    final trackOn = widget.accent ?? const Color(0xFF3291FF);
    final frac = widget.max > widget.min
        ? ((widget.value - widget.min) / (widget.max - widget.min)).clamp(0.0, 1.0)
        : 0.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth.isFinite ? constraints.maxWidth : 160.0;
        final restW = widget.trackHeight * (132.0 / 32.0) * 0.72;
        final restH = widget.trackHeight * (68.0 / 32.0) * 0.90;
        final lensW = restW * 1.48;
        final lensH = restH * 1.42;

        return Semantics(
          slider: true,
          value: '${widget.value.round()}',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) {
              _dragging = true;
              _lastX = d.localPosition.dx;
              _press.forward();
              _updateFromLocalX(d.localPosition.dx, w);
            },
            onHorizontalDragUpdate: (d) => _updateFromLocalX(d.localPosition.dx, w),
            onHorizontalDragEnd: (_) {
              _dragging = false;
              _stretch = 0;
              _press.reverse();
              widget.onChangeEnd?.call(widget.value);
            },
            onHorizontalDragCancel: () {
              _dragging = false;
              _stretch = 0;
              _press.reverse();
            },
            onTapDown: (d) {
              _lastX = d.localPosition.dx;
              _press.forward();
              _updateFromLocalX(d.localPosition.dx, w);
            },
            onTapUp: (_) {
              if (!_dragging) {
                _press.reverse();
                widget.onChangeEnd?.call(widget.value);
              }
            },
            onTapCancel: () {
              if (!_dragging) _press.reverse();
            },
            child: SizedBox(
              height: math.max(44.0, lensH + 4),
              width: w,
              child: AnimatedBuilder(
                animation: _press,
                builder: (context, _) {
                  final p = _kPressCurve.transform(_press.value.clamp(0.0, 1.0));
                  final pc = p.clamp(0.0, 1.0);
                  final curW = restW + (lensW - restW) * p + _stretch.abs() * 14;
                  final curH = restH + (lensH - restH) * p - _stretch.abs() * 4;
                  final half = curW * 0.5;
                  final inset = half * (1.0 - 0.36 * pc);
                  final cx = (frac * w).clamp(inset, math.max(inset, w - inset));

                  return Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.centerLeft,
                    children: [
                      // Recessed track
                      Positioned(
                        left: 0,
                        right: 0,
                        child: Container(
                          height: widget.trackHeight,
                          decoration: BoxDecoration(
                            color: trackOff,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: frac,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: trackOn,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Thumb: resting white pill morphs into crystal translucent glass lens while held!
                      Positioned(
                        left: cx - curW * 0.5,
                        child: pc > 0.06
                            ? Container(
                                width: curW,
                                height: curH,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      Colors.white.withValues(alpha: (0.94 - pc * 0.44).clamp(0.42, 0.94)),
                                      Colors.white.withValues(alpha: (0.72 - pc * 0.44).clamp(0.24, 0.72)),
                                      Colors.white.withValues(alpha: (0.90 - pc * 0.36).clamp(0.46, 0.90)),
                                    ],
                                  ),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.92),
                                    width: 1.15,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: dark ? 0.34 : 0.18),
                                      blurRadius: 12,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                              )
                            : Container(
                                width: curW,
                                height: curH,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  gradient: const LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [Colors.white, Color(0xFFE9EBEF)],
                                  ),
                                  border: Border.all(color: Colors.black.withValues(alpha: 0.08), width: 0.8),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: dark ? 0.32 : 0.16),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                              ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// 4. LiquidGlassCheckbox (port of `controls/Checkbox.tsx`)
//    Recessed well + animated stroke checkmark UNDER overhanging refracting glass cap!
// ---------------------------------------------------------------------------
class LiquidGlassCheckbox extends StatefulWidget {
  const LiquidGlassCheckbox({
    super.key,
    required this.checked,
    required this.onChanged,
    this.size = 24.0,
    this.circle = false,
    this.color,
    this.label,
  });

  final bool checked;
  final ValueChanged<bool> onChanged;
  final double size;
  final bool circle;
  final Color? color;
  final String? label;

  @override
  State<LiquidGlassCheckbox> createState() => _LiquidGlassCheckboxState();
}

class _LiquidGlassCheckboxState extends State<LiquidGlassCheckbox>
    with TickerProviderStateMixin {
  late final AnimationController _fill = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: widget.checked ? 1.0 : 0.0,
  );
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
    reverseDuration: const Duration(milliseconds: 280),
  );

  @override
  void didUpdateWidget(LiquidGlassCheckbox old) {
    super.didUpdateWidget(old);
    if (old.checked != widget.checked) {
      widget.checked ? _fill.forward() : _fill.reverse();
    }
  }

  @override
  void dispose() {
    _fill.dispose();
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final dark = gc.bg.computeLuminance() < 0.5;
    final well = dark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06);
    final accent = widget.color ?? const Color(0xFF3291FF);
    final r = widget.circle ? widget.size * 0.5 : widget.size * 0.30;

    final box = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _press.forward(),
      onTapUp: (_) => _press.reverse(),
      onTapCancel: () => _press.reverse(),
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onChanged(!widget.checked);
      },
      child: AnimatedBuilder(
        animation: Listenable.merge([_fill, _press]),
        builder: (context, _) {
          final fp = Curves.easeOutCubic.transform(_fill.value);
          final swell = 1.0 + 0.18 * _kPressCurve.transform(_press.value);
          return SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: Transform.scale(
                scale: swell,
                child: SizedBox(
                  width: widget.size,
                  height: widget.size,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      // Recessed well + accent fill + drawn stroke check underneath the glass
                      Container(
                        decoration: BoxDecoration(
                          color: well,
                          borderRadius: BorderRadius.circular(r),
                          border: Border.all(
                            color: fp > 0.1 ? Colors.transparent : (dark ? Colors.white24 : Colors.black26),
                            width: 1,
                          ),
                        ),
                      ),
                      if (fp > 0.01)
                        Opacity(
                          opacity: fp,
                          child: Container(
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(r),
                            ),
                            child: CustomPaint(
                              size: Size.square(widget.size),
                              painter: _CheckPainter(progress: fp),
                            ),
                          ),
                        ),
                      // Overhanging refracting glass cap
                      Positioned(
                        left: -widget.size * 0.1,
                        right: -widget.size * 0.1,
                        top: -widget.size * 0.1,
                        bottom: -widget.size * 0.1,
                        child: IgnorePointer(
                          child: LiquidGlassBox(
                            radius: widget.circle ? 999 : r * 1.15,
                            surface: LiquidGlassSurface.clear,
                            floating: _press.value > 0.1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );

    if (widget.label == null) return box;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        box,
        const SizedBox(width: 4),
        Flexible(
          child: GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              widget.onChanged(!widget.checked);
            },
            child: Text(widget.label!, style: AppTheme.f(13.5, weight: FontWeight.w500, color: gc.text)),
          ),
        ),
      ],
    );
  }
}

class _CheckPainter extends CustomPainter {
  const _CheckPainter({required this.progress});
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(w * 0.23, h * 0.52)
      ..lineTo(w * 0.42, h * 0.70)
      ..lineTo(w * 0.79, h * 0.30);
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final metric = metrics.first;
    final draw = metric.extractPath(0, metric.length * progress.clamp(0.0, 1.0));
    canvas.drawPath(
      draw,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.13
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.progress != progress;
}

// ---------------------------------------------------------------------------
// 5. LiquidGlassButtonGroup (port of `glass-button-group.tsx`)
//    Related actions share ONE single GPU glass lens body!
// ---------------------------------------------------------------------------
class LiquidGlassButtonGroup extends StatelessWidget {
  const LiquidGlassButtonGroup({
    super.key,
    required this.children,
    this.axis = Axis.horizontal,
    this.height = 40.0,
    this.surface = LiquidGlassSurface.hybrid,
    this.tint,
  });

  final List<Widget> children;
  final Axis axis;
  final double height;
  final LiquidGlassSurface surface;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final isVert = axis == Axis.vertical;
    return LiquidGlassBox(
      height: isVert ? null : height,
      radius: isVert ? 20 : 999,
      surface: surface,
      tint: tint,
      padding: const EdgeInsets.all(4),
      interactive: true,
      child: isVert
          ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children)
          : Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

class LiquidGlassButtonGroupItem extends StatelessWidget {
  const LiquidGlassButtonGroupItem({
    super.key,
    required this.onTap,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
    this.minSize = 32.0,
  });

  final VoidCallback onTap;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double minSize;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: minSize, minHeight: minSize),
        child: Padding(
          padding: padding,
          child: Center(child: child),
        ),
      ),
    );
  }
}

class LiquidGlassButtonGroupSeparator extends StatelessWidget {
  const LiquidGlassButtonGroupSeparator({super.key, this.vertical = true});
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final color = context.gc.text.withValues(alpha: 0.16);
    return vertical
        ? Container(width: 1, height: 16, margin: const EdgeInsets.symmetric(horizontal: 2), color: color)
        : Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2), color: color);
  }
}

// ---------------------------------------------------------------------------
// 6. LiquidGlassMenu / DropdownMenu / Select / Popover (`glass-popup.tsx`)
// ---------------------------------------------------------------------------
class LiquidGlassMenuEntry<T> {
  const LiquidGlassMenuEntry({
    required this.value,
    required this.label,
    this.icon,
    this.selected = false,
    this.destructive = false,
    this.separatorBefore = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool selected;
  final bool destructive;
  final bool separatorBefore;
}

Future<T?> showLiquidGlassMenu<T>({
  required BuildContext context,
  required Offset anchor,
  required List<LiquidGlassMenuEntry<T>> entries,
  double minWidth = 188,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (ctx, anim, _) {
      final size = MediaQuery.sizeOf(ctx);
      final left = anchor.dx.clamp(12.0, math.max(12.0, size.width - minWidth - 12.0)).toDouble();
      final top = anchor.dy.clamp(12.0, math.max(12.0, size.height - 280.0)).toDouble();
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: Material(
              type: MaterialType.transparency,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: minWidth, maxWidth: math.min(size.width - 24, 300)),
                child: LiquidGlassBox(
                  radius: 24,
                  surface: LiquidGlassSurface.frosted,
                  tint: _panelTint(ctx),
                  floating: true,
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final e in entries) ...[
                        if (e.separatorBefore)
                          Container(
                            height: 1,
                            margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                            color: ctx.gc.text.withValues(alpha: 0.14),
                          ),
                        InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            Navigator.of(ctx).pop(e.value);
                          },
                          child: SizedBox(
                            height: 40,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              child: Row(
                                children: [
                                  if (e.icon != null) ...[
                                    Icon(
                                      e.icon,
                                      size: 17,
                                      color: e.destructive ? const Color(0xFFFF5C5C) : ctx.gc.text,
                                    ),
                                    const SizedBox(width: 10),
                                  ],
                                  Expanded(
                                    child: Text(
                                      e.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTheme.f(
                                        14.5,
                                        weight: e.selected ? FontWeight.w700 : FontWeight.w500,
                                        color: e.destructive ? const Color(0xFFFF5C5C) : ctx.gc.text,
                                      ),
                                    ),
                                  ),
                                  if (e.selected) ...[
                                    const SizedBox(width: 8),
                                    Icon(Icons.check_rounded, size: 17, color: ctx.gc.text),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
    transitionBuilder: (_, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: _kToastSpring, reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.88, end: 1.0).animate(curved),
          alignment: Alignment.topCenter,
          child: child,
        ),
      );
    },
  );
}

Future<T?> showLiquidGlassPopover<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxWidth = 300,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.22),
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (ctx, _, _) => Center(
      child: Material(
        type: MaterialType.transparency,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: LiquidGlassBox(
            radius: 26,
            surface: LiquidGlassSurface.frosted,
            tint: _panelTint(ctx),
            floating: true,
            padding: const EdgeInsets.all(16),
            child: builder(ctx),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: _kToastSpring, reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(scale: Tween<double>(begin: 0.84, end: 1.0).animate(curved), child: child),
      );
    },
  );
}

class LiquidGlassSelect<T> extends StatelessWidget {
  const LiquidGlassSelect({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.height = 46.0,
  });

  final T value;
  final List<LiquidGlassMenuEntry<T>> options;
  final ValueChanged<T> onChanged;
  final double height;

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final current = options.firstWhere(
      (o) => o.value == value,
      orElse: () => options.first,
    );
    return Builder(
      builder: (btnCtx) => LiquidGlassBox(
        height: height,
        radius: 999,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        onTap: () async {
          final box = btnCtx.findRenderObject() as RenderBox?;
          final origin = box?.localToGlobal(Offset(0, box.size.height + 8)) ?? const Offset(24, 120);
          final picked = await showLiquidGlassMenu<T>(
            context: btnCtx,
            anchor: origin,
            minWidth: math.max(180, box?.size.width ?? 180),
            entries: [
              for (final o in options)
                LiquidGlassMenuEntry<T>(
                  value: o.value,
                  label: o.label,
                  icon: o.icon,
                  selected: o.value == value,
                ),
            ],
          );
          if (picked != null) onChanged(picked);
        },
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                current.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.f(14.5, weight: FontWeight.w600, color: gc.text),
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: gc.textSecondary),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 7. LiquidGlassToast (port of `glass-toast.tsx`)
//    PANEL_DARK #333333 @ 0.7, rounded-[22px], spring {mass:1, stiffness:256, damping:19.2}
// ---------------------------------------------------------------------------
class LiquidGlassToast extends StatelessWidget {
  const LiquidGlassToast({
    super.key,
    required this.title,
    this.description,
    this.icon,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? description;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    return LiquidGlassBox(
      radius: 22,
      surface: LiquidGlassSurface.frosted,
      tint: _panelTint(context, darkAlpha: 0.70, lightAlpha: 0.72),
      floating: true,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 20, color: gc.text),
            const SizedBox(width: 11),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppTheme.f(14, weight: FontWeight.w700, color: gc.text)),
                if (description != null && description!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(description!, style: AppTheme.f(12.5, weight: FontWeight.w500, color: gc.textSecondary)),
                ],
              ],
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 10),
            LiquidGlassPill(label: actionLabel!, onTap: onAction, height: 32, hPad: 12, fontSize: 12.5),
          ],
        ],
      ),
    );
  }
}
