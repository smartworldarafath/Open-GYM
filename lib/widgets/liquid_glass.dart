import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'glass.dart' show blurEffects;
import 'svg_icon.dart';

export 'liquid_glass_controls.dart';

/// Real GPU-shader Flutter port of bilalgursen/liquid-glass
/// (https://liquidglass.onemorethink.dev/docs | github.com/bilalgursen/liquid-glass)
///
/// Runs `assets/shaders/liquid_glass.frag` directly via Impeller `ui.ImageFilter.shader`
/// inside `BackdropFilter` so every glass surface gets:
/// - True per-pixel Snell's-law bezel refraction warping live pixels behind it
/// - True spectral chromatic dispersion (RGB prism color split along curved rims)
/// - Exact capsule/rounded-rect SDF normal + inner bevel shading
/// - Exact Rec.709 tone/vibrancy lift + `HYBRID`/`LIQUID` specular rim & echo reflection
/// - Subtle warm bottom caustic (`vec3(1.0, 0.92, 0.86)`) + outer flanking hairline
/// - Interactive pointer-originated press `GLOW` + `LIGHT` + wobbly gel spring
/// - Clean Skia/Web & `blurEffects == false` fallback.

enum LiquidGlassSurface { hybrid, frosted, liquid, clear }

class _LiquidGlassShaderCache {
  static Future<ui.FragmentProgram?>? _loading;
  static ui.FragmentProgram? program;
  static final _listeners = <VoidCallback>{};

  static bool get supported => ui.ImageFilter.isShaderFilterSupported;

  static void ensureLoaded(VoidCallback onReady) {
    if (program != null || !supported) return;
    _listeners.add(onReady);
    _loading ??= ui.FragmentProgram.fromAsset('assets/shaders/liquid_glass.frag').then<ui.FragmentProgram?>((p) {
      program = p;
      for (final fn in List<VoidCallback>.from(_listeners)) {
        fn();
      }
      _listeners.clear();
      return p;
    }, onError: (_) {
      _listeners.clear();
      return null;
    });
  }

  static void removeListener(VoidCallback fn) => _listeners.remove(fn);
}

class _GlassTokens {
  static const double frostSigma = 10.0;
  static const double lightShine = 0.198;
  static const double darkShine = 0.275;
  static const double lightSheen = 0.099;
  static const double darkSheen = 0.0825;
  static const double lightHairline = 0.38;
  static const double darkHairline = 0.46;
  static const double hybridShineMul = 1.5;
}

/// GPU BackdropFilter powered by `assets/shaders/liquid_glass.frag`.
class _LiquidGlassShaderBackdrop extends StatefulWidget {
  const _LiquidGlassShaderBackdrop({
    required this.radius,
    required this.shape,
    required this.dark,
    required this.tinted,
    required this.tint,
    required this.surface,
    required this.pointer,
    required this.glowAmount,
    required this.blur,
  });

  final double radius;
  final BoxShape shape;
  final bool dark;
  final bool tinted;
  final Color? tint;
  final LiquidGlassSurface surface;
  final Offset pointer;
  final double glowAmount;
  final double blur;

  @override
  State<_LiquidGlassShaderBackdrop> createState() => _LiquidGlassShaderBackdropState();
}

class _LiquidGlassShaderBackdropState extends State<_LiquidGlassShaderBackdrop> {
  ui.FragmentShader? _shader;
  ScrollPosition? _scrollPos;

  @override
  void initState() {
    super.initState();
    _LiquidGlassShaderCache.ensureLoaded(_onReady);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = Scrollable.maybeOf(context)?.position;
    if (next != _scrollPos) {
      _scrollPos = next;
    }
  }

  void _onReady() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _LiquidGlassShaderCache.removeListener(_onReady);
    _shader?.dispose();
    _shader = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final useBlur = blurEffects && widget.blur > 0;
    final prog = _LiquidGlassShaderCache.program;
    final dpr = MediaQuery.devicePixelRatioOf(context);

    // Fallback path when shaders unavailable (Web/Skia) or Performance Saver mode (`blurEffects == false`)
    if (!useBlur || !_LiquidGlassShaderCache.supported || prog == null) {
      final fallbackColor = widget.tint ??
          (widget.tinted
              ? (widget.dark ? Colors.white.withValues(alpha: 0.90) : const Color(0xFF1A1713))
              : (widget.dark
                  ? Colors.white.withValues(alpha: useBlur ? 0.11 : 0.15)
                  : Colors.white.withValues(alpha: useBlur ? 0.44 : 0.86)));
      final child = DecoratedBox(
        decoration: BoxDecoration(
          shape: widget.shape,
          borderRadius: widget.shape == BoxShape.circle ? null : BorderRadius.circular(widget.radius),
          color: fallbackColor,
        ),
        child: const SizedBox.expand(),
      );
      if (!useBlur) return child;
      return BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: widget.blur, sigmaY: widget.blur),
        child: child,
      );
    }

    _shader ??= prog.fragmentShader();
    final shader = _shader!;

    final c = widget.tint;
    final hasTint = c != null || widget.tinted;
    final tintColor = c ?? (widget.dark ? Colors.white : const Color(0xFF1A1713));
    final tintAlpha = c != null ? c.a : (widget.tinted ? 0.88 : 0.0);

    final (frost, refract, split) = switch (widget.surface) {
      LiquidGlassSurface.clear => (0.0, 1.38, 0.26),
      LiquidGlassSurface.liquid => (0.02, 1.28, 0.24),
      LiquidGlassSurface.hybrid => (0.08, 1.08, 0.20),
      LiquidGlassSurface.frosted => (0.52, 0.72, 0.14),
    };

    return _ShaderBackdropRenderObjectWidget(
      shader: shader,
      scrollPosition: _scrollPos,
      radius: widget.radius,
      isCircle: widget.shape == BoxShape.circle,
      dpr: dpr,
      dark: widget.dark,
      tinted: widget.tinted,
      tintR: hasTint ? tintColor.r : 0.0,
      tintG: hasTint ? tintColor.g : 0.0,
      tintB: hasTint ? tintColor.b : 0.0,
      tintA: hasTint ? tintAlpha : 0.0,
      pointer: widget.pointer,
      glowAmount: widget.glowAmount,
      refract: refract,
      frost: frost,
      split: split,
      child: const SizedBox.expand(),
    );
  }
}

/// Custom RenderProxyBox that binds exact screen-space `uRect` (in physical px)
/// directly inside `paint()` on every frame (including 120Hz/144Hz scrolling and springs)
/// with zero `setState` overhead.
class _ShaderBackdropRenderObjectWidget extends SingleChildRenderObjectWidget {
  const _ShaderBackdropRenderObjectWidget({
    required this.shader,
    required this.scrollPosition,
    required this.radius,
    required this.isCircle,
    required this.dpr,
    required this.dark,
    required this.tinted,
    required this.tintR,
    required this.tintG,
    required this.tintB,
    required this.tintA,
    required this.pointer,
    required this.glowAmount,
    required this.refract,
    required this.frost,
    required this.split,
    super.child,
  });

  final ui.FragmentShader shader;
  final ScrollPosition? scrollPosition;
  final double radius;
  final bool isCircle;
  final double dpr;
  final bool dark;
  final bool tinted;
  final double tintR;
  final double tintG;
  final double tintB;
  final double tintA;
  final Offset pointer;
  final double glowAmount;
  final double refract;
  final double frost;
  final double split;

  @override
  _RenderLiquidGlassBackdrop createRenderObject(BuildContext context) {
    return _RenderLiquidGlassBackdrop(
      shader: shader,
      scrollPosition: scrollPosition,
      radius: radius,
      isCircle: isCircle,
      dpr: dpr,
      dark: dark,
      tinted: tinted,
      tintR: tintR,
      tintG: tintG,
      tintB: tintB,
      tintA: tintA,
      pointer: pointer,
      glowAmount: glowAmount,
      refract: refract,
      frost: frost,
      split: split,
    );
  }

  @override
  void updateRenderObject(BuildContext context, _RenderLiquidGlassBackdrop ro) {
    ro.update(
      shader: shader,
      scrollPosition: scrollPosition,
      radius: radius,
      isCircle: isCircle,
      dpr: dpr,
      dark: dark,
      tinted: tinted,
      tintR: tintR,
      tintG: tintG,
      tintB: tintB,
      tintA: tintA,
      pointer: pointer,
      glowAmount: glowAmount,
      refract: refract,
      frost: frost,
      split: split,
    );
  }
}

class _RenderLiquidGlassBackdrop extends RenderProxyBox {
  _RenderLiquidGlassBackdrop({
    required ui.FragmentShader shader,
    required ScrollPosition? scrollPosition,
    required double radius,
    required bool isCircle,
    required double dpr,
    required bool dark,
    required bool tinted,
    required double tintR,
    required double tintG,
    required double tintB,
    required double tintA,
    required Offset pointer,
    required double glowAmount,
    required double refract,
    required double frost,
    required double split,
  })  : _shader = shader,
        _scrollPosition = scrollPosition,
        _radius = radius,
        _isCircle = isCircle,
        _dpr = dpr,
        _dark = dark,
        _tinted = tinted,
        _tintR = tintR,
        _tintG = tintG,
        _tintB = tintB,
        _tintA = tintA,
        _pointer = pointer,
        _glowAmount = glowAmount,
        _refract = refract,
        _frost = frost,
        _split = split;

  ui.FragmentShader _shader;
  ScrollPosition? _scrollPosition;
  double _radius;
  bool _isCircle;
  double _dpr;
  bool _dark;
  bool _tinted;
  double _tintR;
  double _tintG;
  double _tintB;
  double _tintA;
  Offset _pointer;
  double _glowAmount;
  double _refract;
  double _frost;
  double _split;

  Rect? _lastGlobalRect;
  bool _trackingScheduled = false;
  int _settleFramesLeft = 0;

  void _onScroll() {
    if (attached) {
      _armTracker(12);
      markNeedsPaint();
    }
  }

  void _armTracker(int frames) {
    if (frames > _settleFramesLeft) _settleFramesLeft = frames;
    if (_trackingScheduled || !attached) return;
    _trackingScheduled = true;
    // Runs in Transient Callbacks BEFORE build/layout/paint on the CURRENT frame = 0-frame lag!
    SchedulerBinding.instance.scheduleFrameCallback(_checkTransform);
  }

  void _checkTransform(Duration _) {
    _trackingScheduled = false;
    if (!attached || !hasSize || size.isEmpty) return;
    final raw = MatrixUtils.transformRect(getTransformTo(null), Offset.zero & size);
    final rect = Rect.fromLTWH(
      (raw.left * _dpr).roundToDouble() / _dpr,
      (raw.top * _dpr).roundToDouble() / _dpr,
      (raw.width * _dpr).roundToDouble() / _dpr,
      (raw.height * _dpr).roundToDouble() / _dpr,
    );
    final prev = _lastGlobalRect;
    final moved = prev == null ||
        (rect.left - prev.left).abs() > 0.2 ||
        (rect.top - prev.top).abs() > 0.2 ||
        (rect.width - prev.width).abs() > 0.2 ||
        (rect.height - prev.height).abs() > 0.2;
    if (moved) {
      _settleFramesLeft = 4;
      markNeedsPaint();
    } else if (_settleFramesLeft > 0) {
      _settleFramesLeft--;
    }
    if (_settleFramesLeft > 0 && attached) {
      _trackingScheduled = true;
      SchedulerBinding.instance.scheduleFrameCallback(_checkTransform);
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _scrollPosition?.addListener(_onScroll);
    // Track ancestor Entrance / SlideTransition / Tab transitions until settled (0 CPU at rest!).
    _armTracker(36);
  }

  @override
  void detach() {
    _scrollPosition?.removeListener(_onScroll);
    _settleFramesLeft = 0;
    super.detach();
  }

  void update({
    required ui.FragmentShader shader,
    required ScrollPosition? scrollPosition,
    required double radius,
    required bool isCircle,
    required double dpr,
    required bool dark,
    required bool tinted,
    required double tintR,
    required double tintG,
    required double tintB,
    required double tintA,
    required Offset pointer,
    required double glowAmount,
    required double refract,
    required double frost,
    required double split,
  }) {
    if (_scrollPosition != scrollPosition) {
      if (attached) _scrollPosition?.removeListener(_onScroll);
      _scrollPosition = scrollPosition;
      if (attached) _scrollPosition?.addListener(_onScroll);
    }
    final changed = !identical(_shader, shader) ||
        _radius != radius ||
        _isCircle != isCircle ||
        _dpr != dpr ||
        _dark != dark ||
        _tinted != tinted ||
        _tintR != tintR ||
        _tintG != tintG ||
        _tintB != tintB ||
        _tintA != tintA ||
        _pointer != pointer ||
        _glowAmount != glowAmount ||
        _refract != refract ||
        _frost != frost ||
        _split != split;
    _shader = shader;
    _radius = radius;
    _isCircle = isCircle;
    _dpr = dpr;
    _dark = dark;
    _tinted = tinted;
    _tintR = tintR;
    _tintG = tintG;
    _tintB = tintB;
    _tintA = tintA;
    _pointer = pointer;
    _glowAmount = glowAmount;
    _refract = refract;
    _frost = frost;
    _split = split;
    if (changed) markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) {
      super.paint(context, offset);
      return;
    }

    // Exact global screen rect snapped to physical pixels (zero shimmer/jitter at 120Hz!)
    final Matrix4 xform = getTransformTo(null);
    final Rect raw = MatrixUtils.transformRect(xform, Offset.zero & size);
    final double pxLeft = (raw.left * _dpr).roundToDouble();
    final double pxTop = (raw.top * _dpr).roundToDouble();
    final double pxW = math.max((raw.width * _dpr).roundToDouble(), 1.0);
    final double pxH = math.max((raw.height * _dpr).roundToDouble(), 1.0);
    final Rect snapped = Rect.fromLTWH(pxLeft / _dpr, pxTop / _dpr, pxW / _dpr, pxH / _dpr);
    final prev = _lastGlobalRect;
    final moved = prev != null &&
        ((snapped.left - prev.left).abs() > 0.2 ||
            (snapped.top - prev.top).abs() > 0.2 ||
            (snapped.width - prev.width).abs() > 0.2 ||
            (snapped.height - prev.height).abs() > 0.2);
    _lastGlobalRect = snapped;
    if (moved) _armTracker(4);

    final double maxR = math.min(pxW, pxH) * 0.5;
    final double rPx = _isCircle ? maxR : math.min(_radius * _dpr, maxR);

    // Float indices 0..1 are auto-bound to `uTexSize` by Flutter Impeller.
    _shader
      ..setFloat(2, pxLeft)
      ..setFloat(3, pxTop)
      ..setFloat(4, pxW)
      ..setFloat(5, pxH)
      ..setFloat(6, rPx)
      ..setFloat(7, _dpr)
      ..setFloat(8, _dark ? 1.0 : 0.0)
      ..setFloat(9, _tinted ? 1.0 : 0.0)
      ..setFloat(10, _tintR)
      ..setFloat(11, _tintG)
      ..setFloat(12, _tintB)
      ..setFloat(13, _tintA)
      ..setFloat(14, _pointer.dx.clamp(0.0, 1.0))
      ..setFloat(15, _pointer.dy.clamp(0.0, 1.0))
      ..setFloat(16, _glowAmount.clamp(0.0, 1.0))
      ..setFloat(17, _refract)
      ..setFloat(18, _frost)
      ..setFloat(19, _split);

    final filterLayer = (layer as BackdropFilterLayer?) ?? BackdropFilterLayer();
    filterLayer.filter = ui.ImageFilter.shader(_shader);
    layer = filterLayer;
    context.pushLayer(filterLayer, super.paint, offset);
  }
}

/// Interactive wrapper implementing bilalgursen/liquid-glass spring press swell,
/// elastic PULL drag-stretch, and pointer-originated normalized GLOW coordinates.
class _GlassPressable extends StatefulWidget {
  const _GlassPressable({
    required this.builder,
    required this.onTap,
    this.onLongPress,
    this.scale = 1.045,
  });

  final Widget Function(BuildContext context, bool pressed, Offset normPointer, double glowAmount) builder;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;

  @override
  State<_GlassPressable> createState() => _GlassPressableState();
}

class _GlassPressableState extends State<_GlassPressable> with SingleTickerProviderStateMixin {
  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    reverseDuration: const Duration(milliseconds: 420),
  );
  bool _pressed = false;
  Offset _normPos = const Offset(0.5, 0.5);
  Offset _pull = Offset.zero;
  Offset? _downGlobal;

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  void _updateNorm(Offset local) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || box.size.isEmpty) return;
    _normPos = Offset(
      (local.dx / box.size.width).clamp(0.0, 1.0),
      (local.dy / box.size.height).clamp(0.0, 1.0),
    );
  }

  void _down(PointerDownEvent e) {
    if (widget.onTap == null) return;
    _downGlobal = e.position;
    _updateNorm(e.localPosition);
    setState(() {
      _pressed = true;
      _pull = Offset.zero;
    });
    _glow.forward(from: 0);
  }

  void _move(PointerMoveEvent e) {
    if (!_pressed || _downGlobal == null) return;
    _updateNorm(e.localPosition);
    final d = e.position - _downGlobal!;
    // Release press cleanly if user starts scrolling instead of fighting ScrollView!
    if (d.distance > 12.0) {
      _up();
      return;
    }
    final pullX = (d.dx * 0.08).clamp(-1.8, 1.8);
    final pullY = (d.dy * 0.08).clamp(-1.8, 1.8);
    if ((pullX - _pull.dx).abs() > 0.25 || (pullY - _pull.dy).abs() > 0.25) {
      setState(() => _pull = Offset(pullX, pullY));
    }
  }

  void _up() {
    if (!_pressed && _pull == Offset.zero) return;
    _downGlobal = null;
    if (mounted) {
      setState(() {
        _pressed = false;
        _pull = Offset.zero;
      });
    }
    _glow.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.onTap != null;
    final body = AnimatedBuilder(
      animation: _glow,
      builder: (context, _) {
        final glowAmount = Curves.easeOutCubic.transform(_glow.value);
        final sx = _pressed ? widget.scale + (_pull.dx.abs() * 0.008) - (_pull.dy.abs() * 0.003) : 1.0;
        final sy = _pressed ? widget.scale + (_pull.dy.abs() * 0.008) - (_pull.dx.abs() * 0.003) : 1.0;
        final mat = Matrix4.translationValues(_pull.dx, _pull.dy, 0)
          ..scaleByDouble(sx, sy, 1.0, 1.0);
        return AnimatedContainer(
          duration: Duration(milliseconds: _pressed ? 85 : 380),
          curve: _pressed ? Curves.easeOutCubic : const Cubic(0.22, 1.44, 0.36, 1.0),
          transform: mat,
          transformAlignment: Alignment.center,
          child: widget.builder(context, _pressed, _normPos, glowAmount),
        );
      },
    );

    if (!active) return body;

    final listener = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: (_) => _up(),
      onPointerCancel: (_) => _up(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: body,
      ),
    );

    return kIsWeb ? MouseRegion(cursor: SystemMouseCursors.click, child: listener) : listener;
  }
}

/// Core optical glass surface renderer backed by `assets/shaders/liquid_glass.frag`.
Widget _buildGlassBody({
  required BuildContext context,
  required Widget? child,
  required BoxShape shape,
  required double radius,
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
  Offset normPointer = const Offset(0.5, 0.5),
  double glowAmount = 0,
}) {
  final gc = context.gc;
  final dark = gc.bg.computeLuminance() < 0.5;
  final shaderActive = blurEffects && blur > 0 && _LiquidGlassShaderCache.supported && _LiquidGlassShaderCache.program != null;

  // Keep prominent buttons as true translucent tinted glass (never blinding white in dark / pitch black in light!)
  final isMonoEmber = gc.ember.computeLuminance() > 0.88 || gc.ember.computeLuminance() < 0.12;
  final resolvedTint = tint ??
      (tintedMaterial
          ? (isMonoEmber
              ? (dark ? Colors.white.withValues(alpha: 0.16) : Colors.black.withValues(alpha: 0.08))
              : gc.ember.withValues(alpha: 0.78))
          : null);
  final effectiveTinted = tintedMaterial && !isMonoEmber;

  final innerStack = Stack(
    fit: StackFit.passthrough,
    children: [
      // 1. REAL GPU Snell Refraction + Chromatic Dispersion + Bevel Specular Shader
      Positioned.fill(
        child: _LiquidGlassShaderBackdrop(
          radius: radius,
          shape: shape,
          dark: dark,
          tinted: effectiveTinted,
          tint: resolvedTint,
          surface: surface,
          pointer: normPointer,
          glowAmount: glowAmount,
          blur: blur,
        ),
      ),

      // 2. Fallback sheen & rim painter ONLY when shader isn't active (Skia/Web or blur off)
      if (!shaderActive && meniscus)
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
                          ? (dark ? 0.24 : 0.20)
                          : (dark ? _GlassTokens.darkSheen * 1.8 : _GlassTokens.lightSheen * 4.2),
                    ),
                    Colors.white.withValues(
                      alpha: tintedMaterial
                          ? 0.04
                          : (dark ? _GlassTokens.darkSheen * 0.4 : _GlassTokens.lightSheen),
                    ),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.36, 0.78],
                ),
              ),
            ),
          ),
        ),

      if (!shaderActive && specular)
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _FallbackRimPainter(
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

      // 3. Crisp locked outer hairline rim (always geometrically aligned to ClipRRect/ClipOval — zero dark line seam!)
      if (hairline && !effectiveTinted)
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: shape,
                borderRadius: shape == BoxShape.circle ? null : borderRadius,
                border: Border.all(
                  color: dark
                      ? Colors.white.withValues(alpha: 0.18)
                      : Colors.black.withValues(alpha: 0.08),
                  width: 0.75,
                ),
              ),
            ),
          ),
        ),

      // 4. Content Layer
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
            color: Colors.black.withValues(alpha: dark ? 0.42 : 0.14),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ]
      : [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.28 : 0.06),
            blurRadius: dark ? 14 : 10,
            offset: const Offset(0, 4),
          ),
        ];

  // No RepaintBoundary here: Impeller BackdropFilter inside RepaintBoundary samples empty alpha (0,0,0,0) on fade/scroll!
  return DecoratedBox(
    decoration: BoxDecoration(
      shape: shape,
      borderRadius: shape == BoxShape.circle ? null : borderRadius,
      boxShadow: shadow,
    ),
    child: clipped,
  );
}

/// Real GPU-Refracting Liquid Glass Container / Card / Pill / Badge.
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
    final resolvedAlign = alignment ?? (height != null ? Alignment.center : null);

    Widget wrap(Offset normPointer, double glowAmount) {
      Widget body = _buildGlassBody(
        context: context,
        child: child,
        shape: shape,
        radius: radius,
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
        normPointer: normPointer,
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
        scale: 1.045,
        builder: (context, _, normPointer, glowAmount) => wrap(normPointer, glowAmount),
      );
    }

    return wrap(const Offset(0.5, 0.5), 0);
  }
}

/// Real GPU-Refracting Liquid Glass Action Button (port of `GlassButton`).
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

    final isMonoEmber = gc.ember.computeLuminance() > 0.88 || gc.ember.computeLuminance() < 0.12;
  final fg = textColor ?? (isTinted && !isMonoEmber ? gc.onEmber : (dark ? Colors.white : gc.text));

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
        scale: 1.04,
        builder: (context, _, normPointer, glowAmount) => _buildGlassBody(
          context: context,
          child: content,
          shape: BoxShape.rectangle,
          radius: 100,
          borderRadius: br,
          blur: _GlassTokens.frostSigma,
          surface: surface,
          tint: tint,
          tintedMaterial: isTinted,
          specular: true,
          meniscus: true,
          hairline: true,
          normPointer: normPointer,
          glowAmount: glowAmount,
        ),
      ),
    );
  }
}

/// Real GPU-Refracting Circular Liquid Glass Action Button.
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
      scale: 1.08,
      builder: (context, _, normPointer, glowAmount) => SizedBox(
        width: size,
        height: size,
        child: _buildGlassBody(
          context: context,
          child: Center(child: child),
          shape: BoxShape.circle,
          radius: size * 0.5,
          borderRadius: BorderRadius.circular(size),
          blur: _GlassTokens.frostSigma,
          surface: surface,
          tint: tint,
          tintedMaterial: filled && tint == null,
          specular: true,
          meniscus: true,
          hairline: true,
          normPointer: normPointer,
          glowAmount: glowAmount,
        ),
      ),
    );
    return label == null ? btn : Semantics(button: true, label: label, child: btn);
  }
}

/// Real GPU-Refracting Liquid Glass Pill Chip.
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
    final isMonoEmber = gc.ember.computeLuminance() > 0.88 || gc.ember.computeLuminance() < 0.12;
    final color = fg ??
        (selected
            ? (isMonoEmber ? (dark ? Colors.white : gc.text) : gc.onEmber)
            : gc.text);

    Widget buildBody(Offset normPointer, double glowAmount) => SizedBox(
          height: height,
          child: _buildGlassBody(
            context: context,
            shape: BoxShape.rectangle,
            radius: 100,
            borderRadius: BorderRadius.circular(100),
            blur: 10,
            surface: LiquidGlassSurface.hybrid,
            tint: tint ??
                (selected
                    ? (isMonoEmber
                        ? (dark ? Colors.white.withValues(alpha: 0.18) : Colors.black.withValues(alpha: 0.10))
                        : gc.ember.withValues(alpha: 0.78))
                    : null),
            tintedMaterial: selected && tint == null && !isMonoEmber,
            specular: true,
            meniscus: true,
            hairline: true,
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: hPad),
            normPointer: normPointer,
            glowAmount: glowAmount,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: fontSize + 1.5, color: selected ? color : gc.textSecondary),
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

    if (onTap == null) return buildBody(const Offset(0.5, 0.5), 0);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: _GlassPressable(
        onTap: onTap,
        onLongPress: onLongPress,
        scale: 1.055,
        builder: (context, _, normPointer, glowAmount) => buildBody(normPointer, glowAmount),
      ),
    );
  }
}

/// Floating Liquid Glass Dock Container.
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
        radius: 100,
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

/// Authentic GPU-Refracting bilalgursen/liquid-glass Switch!
/// Resting frosted white pill knob swells into a **clear refracting lens** while sliding!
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
    duration: const Duration(milliseconds: 290),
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
    final knobW = math.min(widget.height * (81.0 / 60.0), widget.width * 0.60);
    final travel = widget.width - knobW - pad * 2;

    final trackOff = dark ? const Color(0xFF34353B) : const Color(0xFFC6C5C9);
    final trackOn = widget.accent ?? (dark ? Colors.white.withValues(alpha: 0.90) : gc.ember);

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final raw = _ctrl.value;
          final pos = const Cubic(0.22, 1.18, 0.36, 1.0).transform(raw).clamp(-0.04, 1.04);
          final mid = math.sin(raw * math.pi).clamp(0.0, 1.0);
          final lensScale = 1.0 + 0.24 * mid;
          final curTrack = Color.lerp(trackOff, trackOn, raw.clamp(0.0, 1.0))!;
          final left = pad + travel * pos;

          return SizedBox(
            width: widget.width,
            height: widget.height,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.centerLeft,
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: curTrack,
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(
                        color: dark
                            ? Colors.white.withValues(alpha: widget.on ? 0.36 : 0.16)
                            : Colors.black.withValues(alpha: 0.10),
                        width: 0.85,
                      ),
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(100),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: dark ? 0.26 : 0.10),
                            Colors.transparent,
                            Colors.white.withValues(alpha: dark ? 0.08 : 0.24),
                          ],
                          stops: const [0.0, 0.45, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),

                Positioned(
                  left: left,
                  child: Transform.scale(
                    scale: lensScale,
                    child: mid > 0.06
                        // Crystal translucent glass lens knob while sliding (never turns black inside RepaintBoundary!)
                        ? Container(
                            width: knobW,
                            height: knobH,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(100),
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Colors.white.withValues(alpha: (0.92 - mid * 0.42).clamp(0.42, 0.92)),
                                  Colors.white.withValues(alpha: (0.72 - mid * 0.46).clamp(0.22, 0.72)),
                                  Colors.white.withValues(alpha: (0.88 - mid * 0.36).clamp(0.46, 0.88)),
                                ],
                              ),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.92),
                                width: 1.15,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: dark ? 0.30 : 0.16),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                          )
                        : Container(
                            width: knobW,
                            height: knobH,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(100),
                              gradient: const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.white, Color(0xFFE9EBEF)],
                              ),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.80),
                                width: 0.85,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: dark ? 0.34 : 0.18),
                                  blurRadius: 5,
                                  offset: const Offset(0, 1.5),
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

/// Fallback rim painter used only when Impeller shader filters are unavailable.
class _FallbackRimPainter extends CustomPainter {
  const _FallbackRimPainter({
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

    if (hairline && !tinted) {
      final hairPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..color = Colors.black.withValues(alpha: dark ? _GlassTokens.darkHairline * 0.45 : _GlassTokens.lightHairline * 0.35);
      _stroke(canvas, rect, size, 0.42, hairPaint);
    }

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15
      ..shader = ui.Gradient.linear(
        Offset(size.width * 0.12, 0),
        Offset(size.width * 0.88, size.height),
        [
          Colors.white.withValues(alpha: rimAlpha),
          Colors.white.withValues(alpha: rimAlpha * 0.35),
          Colors.white.withValues(alpha: rimAlpha * 0.10),
          Colors.white.withValues(alpha: echoAlpha),
        ],
        const [0.0, 0.32, 0.68, 1.0],
      );
    _stroke(canvas, rect, size, 0.85, rimPaint);
  }

  void _stroke(Canvas canvas, Rect rect, Size size, double inset, Paint paint) {
    if (shape == BoxShape.circle) {
      canvas.drawCircle(rect.center, math.max(0.5, size.shortestSide / 2 - inset), paint);
    } else {
      canvas.drawRRect(borderRadius.toRRect(rect).deflate(inset), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _FallbackRimPainter old) =>
      old.shape != shape ||
      old.borderRadius != borderRadius ||
      old.dark != dark ||
      old.surface != surface ||
      old.tinted != tinted ||
      old.hairline != hairline ||
      old.glowAmount != glowAmount;
}
