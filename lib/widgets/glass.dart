import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app/desktop.dart';
import '../theme/app_colors.dart';

bool blurEffects = true;
bool fineEffects = false;

final sheetRecede = ValueNotifier<double>(0);

final glassOpen = ValueNotifier<int>(0);
final glassShown = ValueNotifier<int>(0);

mixin _GlassCount<T> on ModalRoute<T> {
  static final _live = <_GlassCount>{};

  bool _open = false;

  static void _recede() {
    var v = 0.0;
    for (final r in _live) {
      final a = r.animation?.value ?? 0;
      if (a > v) v = a;
    }
    sheetRecede.value = Curves.easeOutCubic.transform(v.clamp(0.0, 1.0));
  }

  @override
  void install() {
    super.install();
    _open = true;
    _live.add(this);
    animation?.addListener(_recede);
    glassOpen.value++;
    glassShown.value++;
  }

  void _close() {
    if (!_open) return;
    _open = false;
    glassOpen.value--;
  }

  @override
  bool didPop(T? result) {
    _close();
    return super.didPop(result);
  }

  @override
  void dispose() {
    _close();
    animation?.removeListener(_recede);
    if (_live.remove(this)) glassShown.value--;
    _recede();
    super.dispose();
  }
}

Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  Color? backgroundColor,
  ShapeBorder? shape,
  bool isDismissible = true,
  bool enableDrag = true,
  bool useSafeArea = false,
  double maxWidth = 600,
}) {
  final nav = Navigator.of(context);
  final desk = DesktopScope.wideFor(MediaQuery.sizeOf(context).width);
  final cap = isScrollControlled ? null : 9 / 16;
  Widget lifted(BuildContext c) =>
      desk ? builder(c) : _KeyboardLift(capRatio: cap, child: Builder(builder: builder));
  final WidgetBuilder inner = enableDrag && isDismissible ? (c) => _PullToClose(child: lifted(c)) : lifted;
  return nav.push(_GlassSheetRoute<T>(
    builder: desk ? (c) => ClipRRect(borderRadius: BorderRadius.circular(28), child: inner(c)) : inner,
    isScrollControlled: desk ? isScrollControlled : true,
    backgroundColor: backgroundColor,
    shape: desk ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)) : shape,
    floating: desk,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useSafeArea: useSafeArea,
    constraints: desk ? BoxConstraints(maxWidth: maxWidth) : null,
    modalBarrierColor: Colors.black.withValues(alpha: 0.38),
    capturedThemes: InheritedTheme.capture(from: context, to: nav.context),
    barrierLabel: MaterialLocalizations.of(context).scrimLabel,
  ));
}

class _GlassSheetRoute<T> extends ModalBottomSheetRoute<T> with _GlassCount<T> {
  _GlassSheetRoute({
    this.floating = false,
    required super.builder,
    required super.isScrollControlled,
    super.backgroundColor,
    super.shape,
    super.isDismissible,
    super.enableDrag,
    super.useSafeArea,
    super.constraints,
    super.modalBarrierColor,
    super.capturedThemes,
    super.barrierLabel,
  });

  final bool floating;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final page = super.buildPage(context, animation, secondaryAnimation);
    return floating
        ? _KeyboardLift(child: Padding(padding: const EdgeInsets.only(top: 28, bottom: 28), child: page))
        : page;
  }

  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) => nextRoute is _GlassSheetRoute;

  @override
  Widget buildTransitions(
      BuildContext context, Animation<double> animation, Animation<double> secondary, Widget child) {
    final under = CurvedAnimation(parent: secondary, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return AnimatedBuilder(
      animation: under,
      child: child,
      builder: (_, child) {
        final v = under.value;
        return IgnorePointer(
          ignoring: v > 0.5,
          child: Opacity(
            opacity: 1 - v,
            child: Transform.translate(offset: Offset(0, 36 * v), child: child),
          ),
        );
      },
    );
  }
}

class _KeyboardLift extends StatelessWidget {
  const _KeyboardLift({required this.child, this.capRatio});

  final Widget child;
  final double? capRatio;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final ratio = capRatio;
    final view = View.of(context);
    final statusBar = view.padding.top / view.devicePixelRatio;
    Widget lift(double? maxHeight) => Padding(
          padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
          child: MediaQuery(
            data: media.copyWith(viewInsets: media.viewInsets.copyWith(bottom: 0)),
            child: maxHeight == null
                ? child
                : ConstrainedBox(constraints: BoxConstraints(maxHeight: maxHeight), child: child),
          ),
        );
    return LayoutBuilder(builder: (context, box) {
      final room = box.maxHeight - media.viewInsets.bottom - statusBar - 8;
      return lift(math.max(0, ratio == null ? room : math.min(box.maxHeight * ratio, room)));
    });
  }
}

class _PullToClose extends StatefulWidget {
  const _PullToClose({required this.child});

  final Widget child;

  @override
  State<_PullToClose> createState() => _PullToCloseState();
}

class _PullToCloseState extends State<_PullToClose> {
  static const _limit = 72.0;
  double _pull = 0;
  bool _closing = false;

  void _set(double v) {
    if (v == _pull || _closing) return;
    setState(() => _pull = v);
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).maybePop();
  }

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is OverscrollNotification && n.dragDetails != null && n.overscroll < 0 && n.metrics.extentBefore == 0) {
      final next = _pull - n.overscroll;
      if (next > _limit) {
        _close();
      } else {
        _set(next);
      }
    } else if (n is ScrollUpdateNotification && n.dragDetails != null) {
      if (n.metrics.pixels < -_limit) {
        _close();
      } else if ((n.scrollDelta ?? 0) > 0) {
        _set(0);
      }
    } else if (n is ScrollEndNotification) {
      _set(0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: Transform.translate(offset: Offset(0, _pull * 0.5), child: widget.child),
      );
}

Future<T?> showAppDialog<T>({required BuildContext context, required WidgetBuilder builder}) {
  final nav = Navigator.of(context);
  return nav.push(_GlassDialogRoute<T>(
    context: context,
    builder: builder,
    barrierColor: Colors.black.withValues(alpha: 0.4),
    themes: InheritedTheme.capture(from: context, to: nav.context),
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  ));
}

class _GlassDialogRoute<T> extends DialogRoute<T> with _GlassCount<T> {
  _GlassDialogRoute({
    required super.context,
    required super.builder,
    super.barrierColor,
    super.themes,
    super.barrierLabel,
  });

  @override
  Widget buildTransitions(
      BuildContext context, Animation<double> animation, Animation<double> secondary, Widget child) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutBack, reverseCurve: Curves.easeInCubic);
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: ScaleTransition(scale: Tween<double>(begin: 0.92, end: 1).animate(curved), child: child),
    );
  }
}


final ValueNotifier<double?> edgeBlurRaster = ValueNotifier(null);

class EdgeBlur extends StatefulWidget {
  const EdgeBlur({super.key, required this.height, this.top = true, this.sigma = 16, this.shade = 1, this.hold = 0, this.blur = true});

  final double height;
  final bool top;
  final double sigma;
  final double shade;
  /// Fraction of [height] (0..0.75) that holds strong scrim/blur before feathering out.
  final double hold;
  /// Set `false` to keep the smooth gradient scrim without an overlapping GPU `BackdropFilter` pass.
  final bool blur;

  @override
  State<EdgeBlur> createState() => _EdgeBlurState();
}

class _EdgeBlurState extends State<EdgeBlur> {
  static Future<ui.FragmentProgram>? _loading;
  static ui.FragmentProgram? _program;

  final _shaders = <ui.FragmentShader>[];
  List<ui.ImageFilter>? _filters;
  Object? _filtersFor;

  @override
  void initState() {
    super.initState();
    edgeBlurRaster.addListener(_rerender);
    if (_program != null || !ui.ImageFilter.isShaderFilterSupported) return;
    (_loading ??= ui.FragmentProgram.fromAsset('assets/shaders/edge_fade.frag')).then((p) {
      _program = p;
      if (mounted) setState(() {});
    }, onError: (_) {});
  }

  void _rerender() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    edgeBlurRaster.removeListener(_rerender);
    _dropShaders();
    super.dispose();
  }

  void _dropShaders() {
    for (final s in _shaders) {
      s.dispose();
    }
    _shaders.clear();
  }

  List<ui.ImageFilter> _layers(ui.FragmentProgram program, double dpr) {
    final h = widget.hold.clamp(0.0, 0.75);
    final key = (widget.height, widget.top, widget.sigma, dpr, fineEffects, h);
    if (_filters != null && _filtersFor == key) return _filters!;
    _dropShaders();
    ui.ImageFilter layer(double sigma, double from, double to) {
      final shader = program.fragmentShader()
        ..setFloat(2, widget.height * dpr)
        ..setFloat(3, from)
        ..setFloat(4, to)
        ..setFloat(5, widget.top ? 1 : 0);
      _shaders.add(shader);
      return ui.ImageFilter.compose(
        outer: ui.ImageFilter.shader(shader),
        inner: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
      );
    }

    _filtersFor = key;
    return _filters = fineEffects
        ? [
            layer(math.min(widget.sigma * 0.28, 5.0), math.max(0.2, h), 1),
            layer(math.min(widget.sigma * 0.65, 10.5), math.max(0.08, h * 0.9), math.max(0.66, h + 0.25).clamp(0.0, 1.0)),
          ]
        : [layer(math.min(widget.sigma * 0.55, 8.5), math.max(0.06, h), math.max(0.82, h + 0.28).clamp(0.0, 1.0))];
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final program = _program;
    return IgnorePointer(
      child: SizedBox(
        height: widget.height,
        child: Stack(
          children: [
            if (!blurEffects || !widget.blur)
              const SizedBox.expand()
            else if (program != null)
              for (final f in _layers(program, edgeBlurRaster.value ?? MediaQuery.devicePixelRatioOf(context)))
                Positioned.fill(
                  child: ClipRect(child: BackdropFilter(filter: f, child: const SizedBox.expand())),
                )
            else
              ..._strips(),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: widget.top ? Alignment.topCenter : Alignment.bottomCenter,
                    end: widget.top ? Alignment.bottomCenter : Alignment.topCenter,
                    colors: [
                      for (final a in widget.hold > 0
                          ? const [1.0, 0.98, 0.80, 0.48, 0.16, 0.0]
                          : const [0.82, 0.62, 0.38, 0.17, 0.05, 0.0])
                        gc.bg.withValues(alpha: (a * widget.shade).clamp(0.0, 1.0)),
                    ],
                    stops: widget.hold > 0
                        ? [
                            0,
                            widget.hold.clamp(0.0, 0.75),
                            widget.hold.clamp(0.0, 0.75) + (1 - widget.hold.clamp(0.0, 0.75)) * 0.30,
                            widget.hold.clamp(0.0, 0.75) + (1 - widget.hold.clamp(0.0, 0.75)) * 0.56,
                            widget.hold.clamp(0.0, 0.75) + (1 - widget.hold.clamp(0.0, 0.75)) * 0.80,
                            1,
                          ]
                        : const [0, 0.2, 0.42, 0.64, 0.84, 1],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _strips() {
    const n = 6;
    final strip = widget.height * 0.8 / n;
    return [
      for (var i = 0; i < n; i++)
        Positioned(
          left: 0,
          right: 0,
          top: widget.top ? strip * i : widget.height - strip * (i + 1),
          height: strip + 0.5,
          child: ClipRect(
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(
                sigmaX: widget.sigma * (1 - i / n) * 0.7,
                sigmaY: widget.sigma * (1 - i / n) * 0.7,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
    ];
  }
}

class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 28,
    this.blur = 22,
    this.tint,
    this.padding,
  });

  final Widget child;
  final double radius;
  final double blur;
  final Color? tint;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final dark = gc.bg.computeLuminance() < 0.5;
    final shape = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: shape,
      child: BackdropFilter.grouped(
        enabled: blurEffects,
        filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: shape,
            color: blurEffects ? tint ?? gc.bgRaised.withValues(alpha: dark ? 0.66 : 0.74) : gc.bgRaised,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: shape,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: dark ? 0.07 : 0.3),
                  Colors.white.withValues(alpha: 0),
                ],
                stops: const [0, 0.6],
              ),
              border: Border.all(color: dark ? Colors.white.withValues(alpha: 0.08) : gc.border.withValues(alpha: 0.7), width: 0.8),
            ),
            child: padding == null ? child : Padding(padding: padding!, child: child),
          ),
        ),
      ),
    );
  }
}

class GlassBox extends StatelessWidget {
  const GlassBox({
    super.key,
    this.child,
    this.radius = 20,
    this.borderRadius,
    this.shape = BoxShape.rectangle,
    this.blur = 16,
    this.tint,
    this.borderColor,
    this.borderWidth = 0.9,
    this.width,
    this.height,
    this.padding,
    this.alignment,
    this.hasShine = true,
  });

  final Widget? child;
  final double radius;
  final BorderRadius? borderRadius;
  final BoxShape shape;
  final double blur;
  final Color? tint;
  final Color? borderColor;
  final double borderWidth;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final AlignmentGeometry? alignment;
  final bool hasShine;

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final dark = gc.bg.computeLuminance() < 0.5;
    final br = shape == BoxShape.circle ? null : (borderRadius ?? BorderRadius.circular(radius));

    Widget content = Container(
      width: width,
      height: height,
      padding: padding,
      alignment: alignment,
      decoration: BoxDecoration(
        color: tint ?? gc.bgRaised.withValues(alpha: dark ? 0.40 : 0.55),
        shape: shape,
        borderRadius: br,
        border: Border.all(
          color: borderColor ?? Colors.white.withValues(alpha: dark ? 0.18 : 0.45),
          width: borderWidth,
        ),
      ),
      child: hasShine
          ? DecoratedBox(
              decoration: BoxDecoration(
                shape: shape,
                borderRadius: br,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: dark ? 0.12 : 0.35),
                    Colors.white.withValues(alpha: 0.0),
                  ],
                  stops: const [0, 0.65],
                ),
              ),
              child: child,
            )
          : child,
    );

    if (blur > 0) {
      if (shape == BoxShape.circle) {
        content = ClipOval(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
            child: content,
          ),
        );
      } else {
        content = ClipRRect(
          borderRadius: br ?? BorderRadius.circular(radius),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
            child: content,
          ),
        );
      }
    }

    return content;
  }
}

