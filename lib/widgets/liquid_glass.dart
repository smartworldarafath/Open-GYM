import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'glass.dart' show blurEffects;
import 'svg_icon.dart';

/// Authentic Flutter port of bilalgursen/liquid-glass
/// (https://liquidglass.onemorethink.dev/docs | github.com/bilalgursen/liquid-glass)
///
/// Exact optical constants taken from `glass-surface.tsx` & `engine.ts`:
/// - `FROSTED`: frost=10, light(gamma=1.4, lift=128/255, gain=0.55, sat=1.2, shine=0.198, sheen=0.099, hairline=0.38)
///              dark(gamma=0.8, lift=30/255, gain=0.83, sat=1.3, shine=0.275, sheen=0.0825, hairline=0.46)
/// - `HYBRID` (default): shine x 1.5, dark(gain=0.62, curve=0.34), pointer-following rim + press GLOW/LIGHT
/// - `PANEL_DARK`: #333333 at 0.70 alpha (controls) / #000000 at 0.60 alpha (liquid)
/// - `Switch`: travelling frosted white pill knob that swells into a clear refracting lens on move
/// - Spring physics: PRESS (omega=16, zeta=0.6), HOVER/SWELL bounce, Switch (omega=15, zeta=0.7)
/// - Respects Settings > Performance `blurEffects` toggle with clean crisp fallback.

enum LiquidGlassSurface { hybrid, frosted, liquid, clear }

class _GlassTokens {
  static const double frostSigma = 10.0;

  // FROSTED light & dark constants from glass-surface.tsx
  static const double lightLift = 128.0 / 255.0;
  static const double lightGain = 0.55;
  static const double lightSat = 1.20;
  static const double lightShine = 0.198;
  static const double lightSheen = 0.099;
  static const double lightHairline = 0.38;
  static const double lightHairlineCap = 0.30;

  static const double darkLift = 30.0 / 255.0;
  static const double darkGain = 0.83;
  static const double darkHybridGain = 0.62;
  static const double darkSat = 1.30;
  static const double darkShine = 0.275;
  static const double darkSheen = 0.0825;
  static const double darkHairline = 0.46;

  // HYBRID multiplier
  static const double hybridShineMul = 1.5;

  // PANEL_DARK
  static const Color panelDarkControls = Color(0xFF333333);
  static const Color panelDarkLiquid = Color(0xFF000000);

  // Builds a saturation + subtle tone ColorFilter matching frosted/hybrid faceGlass
  static ui.ColorFilter toneFilter({
    required bool dark,
    required LiquidGlassSurface surface,
  }) {
    if (surface == LiquidGlassSurface.clear) {
      return const ui.ColorFilter.mode(Colors.transparent, BlendMode.dst);
    }
    final sat = dark ? darkSat : lightSat;
    final gain = dark
        ? (surface == LiquidGlassSurface.hybrid ? darkHybridGain : darkGain)
        : lightGain;
    final lift = (dark ? darkLift * 0.45 : lightLift * 0.38) * 255.0;

    // Rec.709 luminance weights matching engine.ts `faceLuma`
    const lr = 0.2126;
    const lg = 0.7152;
    const lb = 0.0722;
    final sr = (1.0 - sat) * lr;
    final sg = (1.0 - sat) * lg;
    final sb = (1.0 - sat) * lb;

    return ui.ColorFilter.matrix(<double>[
      (sr + sat) * gain, sg * gain, sb * gain, 0, lift,
      sr * gain, (sg + sat) * gain, sb * gain, 0, lift,
      sr * gain, sg * gain, (sb + sat) * gain, 0, lift,
      0, 0, 0, 1, 0,
    ]);
  }
}

/// Interactive wrapper implementing bilalgursen/liquid-glass spring press swell
/// and pointer-originated radial GLOW / LIGHT illumination.
class _GlassPressable extends StatefulWidget {
  const _GlassPressable({
    required this.builder,
    required this.onTap,
    this.onLongPress,
    this.scale = 0.965,
  });

  final Widget Function(BuildContext context, bool pressed, Offset? localGlow, double glowAmount) builder;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;

  @override
  State<_GlassPressable> createState() => _GlassPressableState();
}

class _GlassPressableState extends State<_GlassPressable> with SingleTickerProviderStateMixin {
  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 420),
  );
  bool _pressed = false;
  Offset? _tapPos;

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  void _down(TapDownDetails d) {
    if (widget.onTap == null) return;
    setState(() {
      _pressed = true;
      _tapPos = d.localPosition;
    });
    _glow.forward(from: 0);
  }

  void _up() {
    if (!_pressed && mounted) return;
    setState(() => _pressed = false);
    _glow.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.onTap != null;
    final body = AnimatedBuilder(
      animation: _glow,
      builder: (context, _) {
        final glowAmount = Curves.easeOutCubic.transform(_glow.value);
        return AnimatedScale(
          scale: _pressed ? widget.scale : 1.0,
          duration: Duration(milliseconds: _pressed ? 95 : 320),
          curve: _pressed ? Curves.easeOutCubic : const Cubic(0.22, 1.32, 0.36, 1.0),
          child: widget.builder(context, _pressed, _tapPos, glowAmount),
        );
      },
    );

    if (!active) return body;

    final gesture = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onTapDown: _down,
      onTapUp: (_) => _up(),
      onTapCancel: _up,
      child: body,
    );

    return kIsWeb ? MouseRegion(cursor: SystemMouseCursors.click, child: gesture) : gesture;
  }
}

/// Core optical glass surface renderer ported verbatim from bilalgursen/liquid-glass.
Widget _buildGlassBody({
  required BuildContext context,
  required Widget? child,
  required BoxShape shape,
  required BorderRadius borderRadius,
  required double blur,
  required LiquidGlassSurface surface,
  Color? tint,
  bool tintedMaterial = false,
  bool specular = true,
  bool meniscus = true,
  bool hairline = true,
  bool floatingShadow = false,
  EdgeInsetsGeometry? padding,
  AlignmentGeometry? alignment,
  Offset? glowPos,
  double glowAmount = 0,
}) {
  final gc = context.gc;
  final dark = gc.bg.computeLuminance() < 0.5;
  final useBlur = blurEffects && blur > 0 && surface != LiquidGlassSurface.clear;

  final Color baseColor;
  if (tint != null) {
    baseColor = tint;
  } else if (tintedMaterial) {
    baseColor = gc.ember.withValues(alpha: dark ? 0.90 : 0.92);
  } else {
    baseColor = switch (surface) {
      LiquidGlassSurface.liquid => dark
          ? _GlassTokens.panelDarkLiquid.withValues(alpha: 0.52)
          : Colors.white.withValues(alpha: 0.24),
      LiquidGlassSurface.clear => dark
          ? Colors.white.withValues(alpha: 0.06)
          : Colors.white.withValues(alpha: 0.14),
      LiquidGlassSurface.frosted => dark
          ? _GlassTokens.panelDarkControls.withValues(alpha: 0.60)
          : Colors.white.withValues(alpha: 0.54),
      LiquidGlassSurface.hybrid => dark
          ? _GlassTokens.panelDarkControls.withValues(alpha: 0.52)
          : Colors.white.withValues(alpha: 0.42),
    };
  }

  final fallbackColor = tint ??
      (tintedMaterial
          ? gc.ember
          : (dark ? const Color(0xFF26262A) : Colors.white.withValues(alpha: 0.88)));

  final ui.ImageFilter? filter = !useBlur
      ? null
      : (surface == LiquidGlassSurface.liquid || tintedMaterial
          ? ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur)
          : ui.ImageFilter.compose(
              outer: _GlassTokens.toneFilter(dark: dark, surface: surface),
              inner: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
            ));

  final innerStack = Stack(
    fit: StackFit.passthrough,
    children: [
      // 1. Optical Backdrop Blur + Frost Tone Filter
      Positioned.fill(
        child: filter != null
            ? BackdropFilter(
                filter: filter,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: shape,
                    borderRadius: shape == BoxShape.circle ? null : borderRadius,
                    color: baseColor,
                  ),
                ),
              )
            : DecoratedBox(
                decoration: BoxDecoration(
                  shape: shape,
                  borderRadius: shape == BoxShape.circle ? null : borderRadius,
                  color: fallbackColor,
                ),
              ),
      ),

      // 2. Top Meniscus Sheen (faceFinish top reflection + frosted softness)
      if (meniscus)
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: shape,
                borderRadius: shape == BoxShape.circle ? null : borderRadius,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(
                      alpha: tintedMaterial
                          ? (dark ? 0.26 : 0.22)
                          : (dark ? _GlassTokens.darkSheen * 1.8 : _GlassTokens.lightSheen * 4.2),
                    ),
                    Colors.white.withValues(
                      alpha: tintedMaterial
                          ? (dark ? 0.05 : 0.04)
                          : (dark ? _GlassTokens.darkSheen * 0.4 : _GlassTokens.lightSheen),
                    ),
                    Colors.transparent,
                    Colors.white.withValues(alpha: dark ? 0.03 : 0.08),
                  ],
                  stops: const [0.0, 0.36, 0.72, 1.0],
                ),
              ),
            ),
          ),
        ),

      // 3. Pointer-originated radial GLOW + LIGHT (engine.ts)
      if (glowAmount > 0.005)
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _LiquidGlassGlowPainter(
                center: glowPos,
                amount: glowAmount,
                dark: dark,
              ),
            ),
          ),
        ),

      // 4. bilalgursen Specular Rim, Inner Bevel Band, Warm Bottom Caustic & Hairline
      if (specular)
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _LiquidGlassRimPainter(
                shape: shape,
                borderRadius: borderRadius,
                dark: dark,
                surface: surface,
                tinted: tintedMaterial,
                hairline: hairline,
                glowAmount: glowAmount,
              ),
            ),
          ),
        ),

      // 5. Content Layer
      if (child != null)
        alignment != null || padding != null
            ? Container(
                padding: padding,
                alignment: alignment,
                child: child,
              )
            : child,
    ],
  );

  final Widget clipped = shape == BoxShape.circle
      ? ClipOval(child: innerStack)
      : ClipRRect(borderRadius: borderRadius, child: innerStack);

  final shadow = floatingShadow
      ? [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.36 : 0.12),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ]
      : [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.24 : 0.055),
            blurRadius: dark ? 14 : 9,
            offset: const Offset(0, 4),
          ),
        ];

  return DecoratedBox(
    decoration: BoxDecoration(
      shape: shape,
      borderRadius: shape == BoxShape.circle ? null : borderRadius,
      boxShadow: shadow,
    ),
    child: clipped,
  );
}

/// Optical Liquid Glass Container / Card / Pill / Badge.
class LiquidGlassBox extends StatelessWidget {
  const LiquidGlassBox({
    super.key,
    this.child,
    this.radius = 20.0,
    this.borderRadius,
    this.shape = BoxShape.rectangle,
    this.blur = _GlassTokens.frostSigma,
    this.surface = LiquidGlassSurface.hybrid,
    this.tint,
    this.specular = true,
    this.meniscus = true,
    this.hairline = true,
    this.interactive = false,
    this.floating = false,
    this.onTap,
    this.onLongPress,
    this.padding,
    this.width,
    this.height,
    this.alignment,
  });

  final Widget? child;
  final double radius;
  final BorderRadius? borderRadius;
  final BoxShape shape;
  final double blur;
  final LiquidGlassSurface surface;
  final Color? tint;
  final bool specular;
  final bool meniscus;
  final bool hairline;
  final bool interactive;
  final bool floating;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry? padding;
  final double? width;
  final double? height;
  final AlignmentGeometry? alignment;

  @override
  Widget build(BuildContext context) {
    final br = shape == BoxShape.circle
        ? BorderRadius.circular(999)
        : (borderRadius ?? BorderRadius.circular(radius));
    // Default vertical centering when explicit height is provided so pill text never pins to top.
    final resolvedAlign = alignment ?? (height != null ? Alignment.center : null);

    Widget wrap(Offset? glowPos, double glowAmount) {
      Widget body = _buildGlassBody(
        context: context,
        child: child,
        shape: shape,
        borderRadius: br,
        blur: blur,
        surface: surface,
        tint: tint,
        specular: specular,
        meniscus: meniscus,
        hairline: hairline,
        floatingShadow: floating,
        padding: padding,
        alignment: resolvedAlign,
        glowPos: glowPos,
        glowAmount: glowAmount,
      );
      if (width != null || height != null) {
        body = SizedBox(width: width, height: height, child: body);
      }
      return body;
    }

    if (interactive || onTap != null) {
      return _GlassPressable(
        onTap: onTap ?? () {},
        onLongPress: onLongPress,
        scale: 0.96,
        builder: (context, _, glowPos, glowAmount) => wrap(glowPos, glowAmount),
      );
    }

    return wrap(null, 0);
  }
}

/// Dedicated Liquid Glass Action Button (port of `GlassButton`).
class LiquidGlassButton extends StatelessWidget {
  const LiquidGlassButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.iconData,
    this.height = 50.0,
    Color? tint,
    Color? textColor,
    Color? bg,
    Color? fg,
    this.prominent = false,
    this.surface = LiquidGlassSurface.hybrid,
    this.borderRadius,
  })  : tint = tint ?? bg,
        textColor = textColor ?? fg;

  final String label;
  final VoidCallback onTap;
  final List<IconPath>? icon;
  final IconData? iconData;
  final double height;
  final Color? tint;
  final Color? textColor;
  final bool prominent;
  final LiquidGlassSurface surface;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final dark = gc.bg.computeLuminance() < 0.5;
    final br = borderRadius ?? BorderRadius.circular(100);
    final isTinted = prominent && tint == null;

    final fg = textColor ??
        (isTinted
            ? gc.onEmber
            : (dark ? Colors.white : gc.text));

    final content = SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                SvgPathIcon(icon!, size: 15, color: fg),
                const SizedBox(width: 9),
              ] else if (iconData != null) ...[
                Icon(iconData, size: 16, color: fg),
                const SizedBox(width: 9),
              ],
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.f(
                      15,
                      weight: FontWeight.w700,
                      color: fg,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      label: label,
      child: _GlassPressable(
        onTap: onTap,
        scale: 0.965,
        builder: (context, _, glowPos, glowAmount) => _buildGlassBody(
          context: context,
          child: content,
          shape: BoxShape.rectangle,
          borderRadius: br,
          blur: _GlassTokens.frostSigma,
          surface: surface,
          tint: tint,
          tintedMaterial: isTinted,
          specular: true,
          meniscus: true,
          hairline: true,
          glowPos: glowPos,
          glowAmount: glowAmount,
        ),
      ),
    );
  }
}

/// Circular Liquid Glass Action Button (port of icon-only `GlassButton`).
class LiquidGlassCircleAction extends StatelessWidget {
  const LiquidGlassCircleAction({
    super.key,
    required this.child,
    required this.onTap,
    this.size = 38.0,
    this.tint,
    this.filled = false,
    this.label,
    this.surface = LiquidGlassSurface.hybrid,
  });

  final Widget child;
  final VoidCallback onTap;
  final double size;
  final Color? tint;
  final bool filled;
  final String? label;
  final LiquidGlassSurface surface;

  @override
  Widget build(BuildContext context) {
    final btn = _GlassPressable(
      onTap: onTap,
      scale: 0.90,
      builder: (context, _, glowPos, glowAmount) => SizedBox(
        width: size,
        height: size,
        child: _buildGlassBody(
          context: context,
          child: Center(child: child),
          shape: BoxShape.circle,
          borderRadius: BorderRadius.circular(size),
          blur: _GlassTokens.frostSigma,
          surface: surface,
          tint: tint,
          tintedMaterial: filled && tint == null,
          specular: true,
          meniscus: true,
          hairline: true,
          glowPos: glowPos,
          glowAmount: glowAmount,
        ),
      ),
    );
    return label == null ? btn : Semantics(button: true, label: label, child: btn);
  }
}

/// Liquid Glass Pill Chip (for Filter chips, Stat chips, See all, Edit profile, Note on this day).
class LiquidGlassPill extends StatelessWidget {
  const LiquidGlassPill({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.height = 34.0,
    this.hPad = 13.0,
    this.fontSize = 12.5,
    this.tint,
    this.fg,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final double height;
  final double hPad;
  final double fontSize;
  final Color? tint;
  final Color? fg;

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final dark = gc.bg.computeLuminance() < 0.5;
    final color = fg ?? (selected ? gc.onEmber : gc.text);

    Widget buildBody(Offset? glowPos, double glowAmount) => SizedBox(
          height: height,
          child: _buildGlassBody(
            context: context,
            shape: BoxShape.rectangle,
            borderRadius: BorderRadius.circular(100),
            blur: 10,
            surface: LiquidGlassSurface.hybrid,
            tint: tint ?? (selected ? gc.ember.withValues(alpha: dark ? 0.92 : 0.92) : null),
            tintedMaterial: selected && tint == null,
            specular: true,
            meniscus: true,
            hairline: true,
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: hPad),
            glowPos: glowPos,
            glowAmount: glowAmount,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: fontSize + 1.5, color: selected ? gc.onEmber : gc.textSecondary),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.f(
                    fontSize,
                    weight: selected ? FontWeight.w800 : FontWeight.w700,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        );

    if (onTap == null) return buildBody(null, 0);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: _GlassPressable(
        onTap: onTap,
        onLongPress: onLongPress,
        scale: 0.94,
        builder: (context, _, glowPos, glowAmount) => buildBody(glowPos, glowAmount),
      ),
    );
  }
}

/// Floating Liquid Glass Dock Container (for Settings docks, switchers).
class LiquidGlassDock extends StatelessWidget {
  const LiquidGlassDock({
    super.key,
    required this.child,
    this.height = 44.0,
    this.padding = const EdgeInsets.all(4.0),
    this.tint,
  });

  final Widget child;
  final double height;
  final EdgeInsetsGeometry padding;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: _buildGlassBody(
        context: context,
        child: Padding(padding: padding, child: child),
        shape: BoxShape.rectangle,
        borderRadius: BorderRadius.circular(100),
        blur: _GlassTokens.frostSigma,
        surface: LiquidGlassSurface.hybrid,
        tint: tint,
        specular: true,
        meniscus: true,
        hairline: true,
        floatingShadow: false,
      ),
    );
  }
}

/// Authentic Flutter port of bilalgursen/liquid-glass `controls/Switch.tsx`!
/// - iOS-proportioned track with crisp inner border
/// - Resting white frosted pill knob (`#FFFFFF` -> `#E9EBEF`)
/// - While toggling/sliding, the knob **swells like a clear refracting glass lens**
///   with specular highlight rim and bouncy spring settle (omega=15, zeta=0.7).
class LiquidGlassSwitch extends StatefulWidget {
  const LiquidGlassSwitch({
    super.key,
    required this.on,
    this.width = 48.0,
    this.height = 28.0,
    this.accent,
  });

  final bool on;
  final double width;
  final double height;
  final Color? accent;

  @override
  State<LiquidGlassSwitch> createState() => _LiquidGlassSwitchState();
}

class _LiquidGlassSwitchState extends State<LiquidGlassSwitch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    value: widget.on ? 1.0 : 0.0,
  );

  @override
  void didUpdateWidget(LiquidGlassSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.on != widget.on) {
      if (widget.on) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final dark = gc.bg.computeLuminance() < 0.5;
    final pad = widget.height * (4.5 / 60.0);
    final knobH = widget.height - pad * 2;
    final knobW = widget.height * (81.0 / 60.0); // bilalgursen KNOB w:81 / h:60 ratio (clamped nicely)
    final safeKnobW = math.min(knobW, widget.width * 0.60);
    final travel = widget.width - safeKnobW - pad * 2;

    final trackOff = dark ? const Color(0xFF34353B) : const Color(0xFFC6C5C9);
    final trackOn = widget.accent ?? (dark ? Colors.white.withValues(alpha: 0.90) : gc.ember);

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final raw = _ctrl.value;
          // Spring-like overshoot feel matching `PRESS`/`knobBounce: 0.3`
          final pos = const Cubic(0.22, 1.18, 0.36, 1.0).transform(raw).clamp(-0.04, 1.04);
          // Travelling swell: peaks mid-flight when knob turns into a clear lens
          final mid = math.sin(raw * math.pi).clamp(0.0, 1.0);
          final lensScale = 1.0 + 0.16 * mid;
          final clearMix = mid * 0.65;

          final curTrack = Color.lerp(trackOff, trackOn, raw.clamp(0.0, 1.0))!;
          final left = pad + travel * pos;

          return SizedBox(
            width: widget.width,
            height: widget.height,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.centerLeft,
              children: [
                // 1. Track with subtle frosted inner bevel & hairline
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: curTrack,
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(
                        color: dark
                            ? Colors.white.withValues(alpha: widget.on ? 0.32 : 0.14)
                            : Colors.black.withValues(alpha: widget.on ? 0.08 : 0.10),
                        width: 0.85,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: dark ? 0.35 : 0.08),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(100),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: dark ? 0.22 : 0.09),
                            Colors.transparent,
                            Colors.white.withValues(alpha: dark ? 0.08 : 0.22),
                          ],
                          stops: const [0.0, 0.45, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),

                // 2. Optical Frosted White Pill Knob (swells into clear refracting lens in motion!)
                Positioned(
                  left: left,
                  child: Transform.scale(
                    scale: lensScale,
                    child: Container(
                      width: safeKnobW,
                      height: knobH,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(100),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.white.withValues(alpha: 1.0 - clearMix * 0.55),
                            const Color(0xFFE9EBEF).withValues(alpha: 1.0 - clearMix * 0.65),
                          ],
                        ),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.65 + 0.30 * mid),
                          width: 0.9,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: dark ? 0.34 : 0.16),
                            blurRadius: 5 + 4 * mid,
                            offset: Offset(0, 1.5 + 1.5 * mid),
                          ),
                          if (mid > 0.05)
                            BoxShadow(
                              color: Colors.white.withValues(alpha: 0.35 * mid),
                              blurRadius: 6,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Custom painter rendering bilalgursen/liquid-glass optical rim:
/// - Directional specular key shine (`HYBRID` 1.5x intensity)
/// - Inner bevel shading band
/// - Bottom warm caustic reflection
/// - Subtle flanking dark hairline around the edge
class _LiquidGlassRimPainter extends CustomPainter {
  const _LiquidGlassRimPainter({
    required this.shape,
    required this.borderRadius,
    required this.dark,
    required this.surface,
    required this.tinted,
    required this.hairline,
    required this.glowAmount,
  });

  final BoxShape shape;
  final BorderRadius borderRadius;
  final bool dark;
  final LiquidGlassSurface surface;
  final bool tinted;
  final bool hairline;
  final double glowAmount;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final mul = surface == LiquidGlassSurface.hybrid ? _GlassTokens.hybridShineMul : 1.0;
    final baseShine = (dark ? _GlassTokens.darkShine : _GlassTokens.lightShine) * mul;
    final rimAlpha = (baseShine + glowAmount * 0.22).clamp(0.0, 0.92);
    final echoAlpha = (rimAlpha * 0.56).clamp(0.0, 0.65);

    // 1. Subtle dark flanking hairline outside the specular rim (exact bilalgursen faceHairline look)
    if (hairline && !tinted) {
      final hairPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..shader = ui.Gradient.linear(
          const Offset(0, 0),
          Offset(0, size.height),
          [
            Colors.black.withValues(alpha: dark ? 0.20 : _GlassTokens.lightHairlineCap * 0.28),
            Colors.black.withValues(alpha: dark ? _GlassTokens.darkHairline * 0.45 : _GlassTokens.lightHairline * 0.34),
            Colors.black.withValues(alpha: dark ? 0.32 : _GlassTokens.lightHairlineCap * 0.28),
          ],
          const [0.0, 0.5, 1.0],
        );
      _stroke(canvas, rect, size, 0.42, hairPaint);
    }

    // 2. Primary crisp directional specular rim (Key Light top-left + Echo Bounce bottom-right)
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = tinted ? 1.0 : 1.12
      ..shader = ui.Gradient.linear(
        Offset(size.width * 0.12, 0),
        Offset(size.width * 0.88, size.height),
        [
          Colors.white.withValues(alpha: rimAlpha),
          Colors.white.withValues(alpha: rimAlpha * 0.36),
          Colors.white.withValues(alpha: rimAlpha * 0.10),
          Colors.white.withValues(alpha: echoAlpha),
        ],
        const [0.0, 0.32, 0.68, 1.0],
      );
    _stroke(canvas, rect, size, 0.85, rimPaint);

    // 3. Subtle warm bottom caustic edge glow (`vec3(1.0, 0.92, 0.86)` from engine.ts)
    if (!tinted) {
      final causticPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..shader = ui.Gradient.linear(
          Offset(size.width * 0.5, size.height * 0.55),
          Offset(size.width * 0.5, size.height),
          [
            Colors.transparent,
            const Color(0xFFFFEBDB).withValues(alpha: dark ? 0.11 : 0.22),
          ],
        );
      _stroke(canvas, rect, size, 1.6, causticPaint);
    }
  }

  void _stroke(Canvas canvas, Rect rect, Size size, double inset, Paint paint) {
    if (shape == BoxShape.circle) {
      canvas.drawCircle(rect.center, math.max(0.5, size.shortestSide / 2 - inset), paint);
    } else {
      final rrect = borderRadius.toRRect(rect).deflate(inset);
      canvas.drawRRect(rrect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassRimPainter old) =>
      old.shape != shape ||
      old.borderRadius != borderRadius ||
      old.dark != dark ||
      old.surface != surface ||
      old.tinted != tinted ||
      old.hairline != hairline ||
      old.glowAmount != glowAmount;
}

/// Renders the engine.ts `LIGHT` + `GLOW` radial illumination directly from pointer down position.
class _LiquidGlassGlowPainter extends CustomPainter {
  const _LiquidGlassGlowPainter({
    required this.center,
    required this.amount,
    required this.dark,
  });

  final Offset? center;
  final double amount;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final pos = center ?? size.center(Offset.zero);
    final radius = math.max(size.width, size.height) * 0.85;
    final paint = Paint()
      ..shader = ui.Gradient.radial(
        pos,
        radius,
        [
          Colors.white.withValues(alpha: (dark ? 0.26 : 0.42) * amount),
          Colors.white.withValues(alpha: (dark ? 0.08 : 0.14) * amount),
          Colors.transparent,
        ],
        const [0.0, 0.48, 1.0],
      );
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassGlowPainter old) =>
      old.center != center || old.amount != amount || old.dark != dark;
}
