import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'motion.dart';
import 'theme.dart';

/// StudioFlow's choreography kit — the motion language of the app.
///
/// Everything here follows four rules:
///
/// 1. Motion explains a change (where a thing came from, where it
///    went, what just happened) — it never decorates.
/// 2. It is fast and interruptible: no widget waits on an animation
///    before it accepts input.
/// 3. Nothing loops forever, so screens settle (and widget tests can
///    `pumpAndSettle`).
/// 4. Under reduced motion (MediaQuery.disableAnimations) every effect
///    collapses to its end state.

// ---------------------------------------------------------------------------
// Staggered entrance
// ---------------------------------------------------------------------------

/// Builds a screen up piece by piece: the child fades in, rises a few
/// pixels and settles from a slight scale, [index] × [Motion.stagger]
/// after it mounts. Plays once per mount.
///
/// Items past [maxIndex] appear immediately, so long lazily-built lists
/// never make the user wait for rows they scroll to.
class Reveal extends StatefulWidget {
  const Reveal({
    super.key,
    required this.child,
    this.index = 0,
    this.delay = Duration.zero,
    this.offset = 18,
    this.fromScale = 0.97,
    this.horizontal = false,
  });

  final Widget child;
  final int index;
  final Duration delay;

  /// Distance travelled, in logical pixels (negative = from above/left).
  final double offset;
  final double fromScale;

  /// Slide in from the side instead of from below.
  final bool horizontal;

  static const maxIndex = 10;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
  );
  Animation<double> _t = kAlwaysCompleteAnimation;
  bool _scheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scheduled) return;
    _scheduled = true;
    if (MediaQuery.disableAnimationsOf(context) ||
        widget.index > Reveal.maxIndex) {
      _controller.value = 1;
      return;
    }
    final delay = widget.delay + Motion.stagger * widget.index;
    final total = delay + Motion.reveal;
    _controller.duration = total;
    final start = delay.inMicroseconds / total.inMicroseconds;
    _t = CurvedAnimation(
      parent: _controller,
      curve: Interval(start, 1, curve: Motion.curve),
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The widget structure is identical at every frame (Opacity +
    // Transform even at rest), so the child's state is never rebuilt
    // when the entrance finishes.
    return AnimatedBuilder(
      animation: _t,
      child: widget.child,
      builder: (context, child) {
        final t = _t.value.clamp(0.0, 1.0);
        final shift = (1 - t) * widget.offset;
        final scale = widget.fromScale + (1 - widget.fromScale) * t;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: widget.horizontal ? Offset(shift, 0) : Offset(0, shift),
            child: Transform.scale(scale: scale, child: child),
          ),
        );
      },
    );
  }
}

/// Wraps each child of a page in a [Reveal], in order, so the page
/// builds top to bottom. Spacers and dividers are passed through and do
/// not take a beat.
List<Widget> revealEach(List<Widget> children, {int startIndex = 0}) {
  var beat = startIndex;
  return [
    for (final child in children)
      if (child is SizedBox && child.child == null || child is Divider)
        child
      else
        Reveal(
          // Carry the child's identity up, so keyed children keep their
          // state when the list around them changes.
          key: child.key == null ? null : ValueKey<Key>(child.key!),
          index: beat++,
          child: child,
        ),
  ];
}

// ---------------------------------------------------------------------------
// Pressed state
// ---------------------------------------------------------------------------

/// Squeezes its child slightly while a finger is down and springs back
/// on release — the tactile "this card heard you" response.
///
/// Uses a raw [Listener], so it never competes with the child's own
/// gestures (taps, long-presses and scrolls behave exactly as before).
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.scale = 0.96});

  final Widget child;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;
  Offset? _origin;

  void _set(bool down) {
    if (_down == down || !mounted) return;
    setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        _origin = e.position;
        _set(true);
      },
      onPointerMove: (e) {
        // A scroll, not a press: release so lists don't feel sticky.
        if (_down && (e.position - (_origin ?? e.position)).distance > 14) {
          _set(false);
        }
      },
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: _down ? Motion.fast : Motion.release,
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Values that change
// ---------------------------------------------------------------------------

/// Text that rolls to its new value: the old value slides out and the
/// new one slides in — upward when [value] grows, downward when it
/// shrinks. Use for quantities and running totals.
///
/// [textKey] is attached to the current [Text] only, so finders and
/// tests that read it keep working.
class RollingText extends StatefulWidget {
  const RollingText(
    this.text, {
    super.key,
    required this.value,
    this.style,
    this.textAlign,
    this.semanticsLabel,
    this.textKey,
    this.alignment = Alignment.center,
  });

  final String text;
  final num value;
  final TextStyle? style;
  final TextAlign? textAlign;
  final String? semanticsLabel;
  final Key? textKey;
  final AlignmentGeometry alignment;

  @override
  State<RollingText> createState() => _RollingTextState();
}

class _RollingTextState extends State<RollingText> {
  bool _up = true;

  @override
  void didUpdateWidget(covariant RollingText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _up = widget.value > oldWidget.value;
  }

  @override
  Widget build(BuildContext context) {
    final current = ValueKey<String>(widget.text);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: Motion.durationOf(context, Motion.standard),
        switchInCurve: Motion.curve,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (currentChild, previous) => Stack(
          alignment: widget.alignment,
          children: [...previous, if (currentChild != null) currentChild],
        ),
        transitionBuilder: (child, animation) {
          final incoming = child.key == current;
          final dir = _up ? 1.0 : -1.0;
          final begin = Offset(0, incoming ? 0.7 * dir : -0.7 * dir);
          return SlideTransition(
            position: Tween(begin: begin, end: Offset.zero).animate(animation),
            child: FadeTransition(opacity: animation, child: child),
          );
        },
        child: KeyedSubtree(
          key: current,
          child: Text(
            widget.text,
            key: widget.textKey,
            style: widget.style,
            textAlign: widget.textAlign,
            semanticsLabel: widget.semanticsLabel,
          ),
        ),
      ),
    );
  }
}

/// Counts up from zero to [value] when first shown (and tweens between
/// values afterwards) — for dashboard figures.
class CountUpText extends StatelessWidget {
  const CountUpText({
    super.key,
    required this.value,
    required this.format,
    this.style,
    this.duration = const Duration(milliseconds: 900),
  });

  final int value;
  final String Function(int value) format;
  final TextStyle? style;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.toDouble()),
      duration: Motion.durationOf(context, duration),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => Text(
        format(v.round()),
        style: style,
        semanticsLabel: format(value),
      ),
    );
  }
}

/// Gives its child a quick "pop" (scale up and settle) whenever [value]
/// changes — badges, counters, the selected chip.
class PopOnChange extends StatefulWidget {
  const PopOnChange({
    super.key,
    required this.value,
    required this.child,
    this.peak = 1.22,
  });

  final Object? value;
  final Widget child;
  final double peak;

  @override
  State<PopOnChange> createState() => _PopOnChangeState();
}

class _PopOnChangeState extends State<PopOnChange>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Motion.pop,
  );
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 1.0, end: widget.peak)
          .chain(CurveTween(curve: Curves.easeOut)),
      weight: 35,
    ),
    TweenSequenceItem(
      tween: Tween(begin: widget.peak, end: 1.0)
          .chain(CurveTween(curve: Curves.easeOutBack)),
      weight: 65,
    ),
  ]).animate(_controller);

  @override
  void didUpdateWidget(covariant PopOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value &&
        !MediaQuery.disableAnimationsOf(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ScaleTransition(scale: _scale, child: widget.child);
}

/// Grows from zero to [fraction] (0..1) when first shown, [index] beats
/// after its siblings — chart bars and progress tracks.
class GrowIn extends StatelessWidget {
  const GrowIn({
    super.key,
    required this.builder,
    this.fraction = 1,
    this.index = 0,
  });

  final double fraction;
  final int index;
  final Widget Function(BuildContext context, double value) builder;

  @override
  Widget build(BuildContext context) {
    final base = const Duration(milliseconds: 650) +
        Motion.stagger * math.min(index, 14);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: fraction),
      duration: Motion.durationOf(context, base),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => builder(context, v),
    );
  }
}

// ---------------------------------------------------------------------------
// Bottom call-to-action entrance
// ---------------------------------------------------------------------------

/// The bottom action arrives last: it slides up from below the screen
/// edge, then fills with the brand colour — the "now you can act" beat.
/// Filled buttons inside are tinted through the theme during the fill,
/// so the child needs no special wiring.
class CtaEntrance extends StatefulWidget {
  const CtaEntrance({
    super.key,
    required this.child,
    this.delay = const Duration(milliseconds: 180),
  });

  final Widget child;
  final Duration delay;

  @override
  State<CtaEntrance> createState() => _CtaEntranceState();
}

class _CtaEntranceState extends State<CtaEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  Animation<double> _slide = kAlwaysCompleteAnimation;
  Animation<double> _fill = kAlwaysCompleteAnimation;
  bool _scheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scheduled) return;
    _scheduled = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      return;
    }
    final total = widget.delay + const Duration(milliseconds: 640);
    _controller.duration = total;
    final start = widget.delay.inMicroseconds / total.inMicroseconds;
    final mid = start + (1 - start) * 0.55;
    _slide = CurvedAnimation(
      parent: _controller,
      curve: Interval(start, mid, curve: Curves.easeOutCubic),
    );
    _fill = CurvedAnimation(
      parent: _controller,
      curve: Interval(mid - 0.08, 1, curve: Curves.easeInOut),
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = theme.filledButtonTheme.style;
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final f = _fill.value;
        final bg =
            Color.lerp(scheme.surfaceContainerHighest, scheme.primary, f)!;
        final fg = Color.lerp(scheme.onSurfaceVariant, scheme.onPrimary, f)!;
        WidgetStateProperty<Color?> enabledOnly(Color c) =>
            WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.disabled) ? null : c,
            );
        return FractionalTranslation(
          translation: Offset(0, 1.1 * (1 - _slide.value)),
          child: Opacity(
            opacity: _slide.value,
            child: Theme(
              data: theme.copyWith(
                filledButtonTheme: FilledButtonThemeData(
                  style: ButtonStyle(
                    backgroundColor: enabledOnly(bg),
                    foregroundColor: enabledOnly(fg),
                    iconColor: enabledOnly(fg),
                  ).merge(base),
                ),
              ),
              child: child!,
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Fly-to-bill
// ---------------------------------------------------------------------------

/// Marks the widget that items fly INTO when added to the bill (the
/// bill button on phones, the bill panel total on tablets). On arrival
/// it pulses and sends out a ring.
class CartFlightTarget extends StatefulWidget {
  const CartFlightTarget({super.key, required this.child});

  final Widget child;

  @override
  State<CartFlightTarget> createState() => CartFlightTargetState();
}

class CartFlightTargetState extends State<CartFlightTarget>
    with SingleTickerProviderStateMixin {
  static final List<CartFlightTargetState> _live = [];

  /// The most recently mounted target that is on screen.
  static CartFlightTargetState? get current {
    for (final s in _live.reversed) {
      if (s.mounted && (s.context.findRenderObject()?.attached ?? false)) {
        return s;
      }
    }
    return null;
  }

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
  );
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(
      tween:
          Tween(begin: 1.0, end: 1.12).chain(CurveTween(curve: Curves.easeOut)),
      weight: 30,
    ),
    TweenSequenceItem(
      tween: Tween(begin: 1.12, end: 1.0)
          .chain(CurveTween(curve: Curves.elasticOut)),
      weight: 70,
    ),
  ]).animate(_controller);

  @override
  void initState() {
    super.initState();
    _live.add(this);
  }

  @override
  void dispose() {
    _live.remove(this);
    _controller.dispose();
    super.dispose();
  }

  void pulse() {
    if (!mounted || MediaQuery.disableAnimationsOf(context)) return;
    _controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final ring = Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final v = _controller.value;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Transform.scale(scale: _scale.value, child: child),
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _RingPainter(
                    progress: _controller.isAnimating ? v : 0,
                    color: ring,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final t = Curves.easeOutCubic.transform(progress);
    final rect = Offset.zero & size;
    final grown = rect.inflate(4 + 14 * t);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5 * (1 - t) + 0.5
      ..color = color.withValues(alpha: 0.45 * (1 - t));
    canvas.drawRRect(
      RRect.fromRectAndRadius(grown, Radius.circular(grown.shortestSide / 2)),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress || old.color != color;
}

/// Launches a small copy of the tapped item from [source] along an arc
/// into the current [CartFlightTarget], which pulses when it lands.
abstract final class FlyToCart {
  static void launch(BuildContext source, {required Widget token}) {
    final target = CartFlightTargetState.current;
    if (target == null) return;
    if (MediaQuery.disableAnimationsOf(source)) {
      target.pulse();
      return;
    }
    final overlay = Overlay.maybeOf(source, rootOverlay: true);
    final overlayBox = overlay?.context.findRenderObject() as RenderBox?;
    final sourceBox = source.findRenderObject() as RenderBox?;
    final targetBox = target.context.findRenderObject() as RenderBox?;
    if (overlay == null ||
        overlayBox == null ||
        sourceBox == null ||
        targetBox == null ||
        !sourceBox.attached ||
        !targetBox.attached) {
      target.pulse();
      return;
    }
    final from = sourceBox.localToGlobal(
      sourceBox.size.center(Offset.zero),
      ancestor: overlayBox,
    );
    final to = targetBox.localToGlobal(
      targetBox.size.center(Offset.zero),
      ancestor: overlayBox,
    );
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _Flight(
        from: from,
        to: to,
        token: token,
        onLanded: () {
          entry.remove();
          target.pulse();
        },
      ),
    );
    overlay.insert(entry);
  }
}

class _Flight extends StatefulWidget {
  const _Flight({
    required this.from,
    required this.to,
    required this.token,
    required this.onLanded,
  });

  final Offset from;
  final Offset to;
  final Widget token;
  final VoidCallback onLanded;

  @override
  State<_Flight> createState() => _FlightState();
}

class _FlightState extends State<_Flight> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Motion.flight,
  );
  bool _landed = false;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_landed) {
        _landed = true;
        widget.onLanded();
      }
    });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.from;
    final b = widget.to;
    // Control point above both ends — the throw arcs up, then drops in.
    final c = Offset((a.dx + b.dx) / 2, math.min(a.dy, b.dy) - 140);
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        child: widget.token,
        builder: (context, child) {
          final raw = _controller.value;
          final t = Curves.easeInOutCubic.transform(raw);
          final u = 1 - t;
          final p = a * (u * u) + c * (2 * u * t) + b * (t * t);
          // Lift first (picked up), then shrink into the target.
          // (Phase fractions are clamped: float error can land a hair
          // outside 0..1, which curves reject.)
          final scale = raw < 0.18
              ? 1 + 0.12 * Curves.easeOut.transform(_unit(raw / 0.18))
              : 1.12 -
                  0.8 * Curves.easeIn.transform(_unit((raw - 0.18) / 0.82));
          final opacity = raw < 0.85 ? 1.0 : (1 - (raw - 0.85) / 0.15);
          return Stack(
            children: [
              Positioned(
                left: p.dx - 28,
                top: p.dy - 28,
                width: 56,
                height: 56,
                child: Opacity(
                  opacity: opacity.clamp(0.0, 1.0),
                  child: Transform.rotate(
                    angle: -0.4 * t,
                    child: Transform.scale(scale: scale, child: child),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

double _unit(double v) => v.clamp(0.0, 1.0);

/// The default flying token: a small card in the brand tint.
class FlightToken extends StatelessWidget {
  const FlightToken({super.key, required this.label});

  /// Short text on the token (the item's initials).
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.35)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.16),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Center(
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(11),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              color: scheme.onPrimaryContainer,
              fontWeight: FontWeight.w800,
              fontSize: 14,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Swipe to confirm
// ---------------------------------------------------------------------------

/// A deliberate, un-fat-fingerable confirm: drag the knob across the
/// track. The success colour follows the knob; on release past the
/// threshold the action runs, the track turns into a "done" pill, a
/// check mark draws itself and confetti bursts. If the action fails,
/// the knob springs back with a short shake.
///
/// Accessible without dragging: screen readers activate it as a button,
/// and keyboards with Enter/Space.
class SwipeToConfirm extends StatefulWidget {
  const SwipeToConfirm({
    super.key,
    required this.label,
    required this.doneLabel,
    required this.onConfirm,
    this.onCelebrated,
    this.enabled = true,
    this.busyLabel = 'Working…',
  });

  final String label;
  final String doneLabel;
  final String busyLabel;
  final bool enabled;

  /// Runs the action. Return true on success.
  final Future<bool> Function() onConfirm;

  /// Called once the success animation has played.
  final VoidCallback? onCelebrated;

  @override
  State<SwipeToConfirm> createState() => _SwipeToConfirmState();
}

enum _SwipePhase { idle, busy, done }

class _SwipeToConfirmState extends State<SwipeToConfirm>
    with TickerProviderStateMixin {
  static const _height = 64.0;
  static const _pad = 6.0;
  static const _knob = _height - _pad * 2;

  late final AnimationController _pos =
      AnimationController(vsync: this, duration: Motion.standard);
  late final AnimationController _celebrate = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  );
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  _SwipePhase _phase = _SwipePhase.idle;
  double _travel = 1;

  @override
  void initState() {
    super.initState();
    _celebrate.addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onCelebrated?.call();
    });
  }

  @override
  void dispose() {
    _pos.dispose();
    _celebrate.dispose();
    _shake.dispose();
    super.dispose();
  }

  bool get _interactive => widget.enabled && _phase == _SwipePhase.idle;

  void _onDrag(DragUpdateDetails d) {
    if (!_interactive) return;
    _pos.value = (_pos.value + d.delta.dx / _travel).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails d) {
    if (!_interactive) return;
    final flung = d.primaryVelocity != null && d.primaryVelocity! > 900;
    if (_pos.value > 0.82 || (flung && _pos.value > 0.4)) {
      _commit();
    } else {
      _pos.animateBack(
        0,
        duration: Motion.release,
        curve: Curves.easeOutBack,
      );
    }
  }

  Future<void> _commit() async {
    if (!_interactive) return;
    final reduce = MediaQuery.disableAnimationsOf(context);
    setState(() => _phase = _SwipePhase.busy);
    await _pos.animateTo(
      1,
      duration: reduce ? Duration.zero : Motion.fast,
      curve: Curves.easeOut,
    );
    bool ok;
    try {
      ok = await widget.onConfirm();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (ok) {
      setState(() => _phase = _SwipePhase.done);
      if (reduce) {
        // Jumping to the end completes the controller, which fires
        // onCelebrated through the status listener.
        _celebrate.value = 1;
      } else {
        _celebrate.forward(from: 0);
      }
    } else {
      setState(() => _phase = _SwipePhase.idle);
      if (!reduce) _shake.forward(from: 0);
      await _pos.animateBack(
        0,
        duration: reduce ? Duration.zero : Motion.release,
        curve: Curves.easeOutBack,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = AppPalette.of(context);
    final enabled = widget.enabled;
    final track = enabled ? scheme.primary : scheme.surfaceContainerHighest;
    final onTrack = enabled ? scheme.onPrimary : scheme.onSurfaceVariant;
    final fill = palette.success;
    final onFill = ThemeConfig.onColorFor(fill);
    final labelStyle = theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
      decoration: TextDecoration.none,
    );

    return Semantics(
      button: true,
      enabled: _interactive,
      label: _phase == _SwipePhase.done ? widget.doneLabel : widget.label,
      onTap: _interactive ? _commit : null,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: _interactive,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _commit();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: _onDrag,
          onHorizontalDragEnd: _onDragEnd,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              _travel = math.max(1, width - _knob - _pad * 2);
              return AnimatedBuilder(
                animation: Listenable.merge([_pos, _celebrate, _shake]),
                builder: (context, _) {
                  final p = _pos.value;
                  final c = _celebrate.value;
                  final done = _phase == _SwipePhase.done;
                  final shakeX = math.sin(_shake.value * math.pi * 6) *
                      8 *
                      (1 - _shake.value);
                  final knobLeft = _pad + _travel * p;
                  final fillWidth = done ? width : knobLeft + _knob + _pad;
                  final knobFade = done ? (1 - (c / 0.2)).clamp(0.0, 1.0) : 1.0;
                  final doneIn = done
                      ? Curves.easeOutBack.transform((c / 0.35).clamp(0.0, 1.0))
                      : 0.0;
                  return Transform.translate(
                    offset: Offset(shakeX, 0),
                    child: SizedBox(
                      height: _height,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // Track.
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: track,
                                borderRadius:
                                    BorderRadius.circular(_height / 2),
                              ),
                            ),
                          ),
                          // Label + chevrons, fading as the knob passes.
                          Positioned.fill(
                            child: Opacity(
                              opacity:
                                  done ? 0.0 : (1 - p * 1.5).clamp(0.0, 1.0),
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  left: _knob + _pad * 2 + 8,
                                  right: 18,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        _phase == _SwipePhase.busy
                                            ? widget.busyLabel
                                            : widget.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: labelStyle?.copyWith(
                                          color: onTrack,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      Icons.keyboard_double_arrow_right_rounded,
                                      size: 20,
                                      color: onTrack.withValues(alpha: 0.6),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // Success fill following the knob.
                          if (enabled)
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: fillWidth.clamp(0.0, width),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: fill,
                                  borderRadius:
                                      BorderRadius.circular(_height / 2),
                                ),
                              ),
                            ),
                          // Done label with a drawn check.
                          if (done)
                            Positioned.fill(
                              child: Opacity(
                                opacity: doneIn.clamp(0.0, 1.0),
                                child: Transform.scale(
                                  scale: 0.85 + 0.15 * doneIn,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CustomPaint(
                                          painter: _CheckPainter(
                                            progress: ((c - 0.1) / 0.35)
                                                .clamp(0.0, 1.0),
                                            color: onFill,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Flexible(
                                        child: Text(
                                          widget.doneLabel,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: labelStyle?.copyWith(
                                            color: onFill,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          // Knob.
                          Positioned(
                            left: knobLeft,
                            top: _pad,
                            width: _knob,
                            height: _knob,
                            child: Opacity(
                              opacity: knobFade,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: enabled
                                      ? Color.lerp(onTrack, fill, p)!
                                      : scheme.surface,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  _phase == _SwipePhase.busy
                                      ? Icons.hourglass_top_rounded
                                      : Icons.arrow_forward_rounded,
                                  color: enabled
                                      ? Color.lerp(track, onFill, p)
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                          // Confetti.
                          if (done && c > 0 && c < 1)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  painter: ConfettiPainter(
                                    progress: c,
                                    colors: [
                                      scheme.primary,
                                      scheme.secondary,
                                      fill,
                                      palette.warning,
                                      scheme.tertiary,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final path = Path()
      ..moveTo(size.width * 0.14, size.height * 0.54)
      ..lineTo(size.width * 0.40, size.height * 0.78)
      ..lineTo(size.width * 0.88, size.height * 0.24);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final metric in path.computeMetrics()) {
      canvas.drawPath(
        metric.extractPath(0, metric.length * progress),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CheckPainter old) =>
      old.progress != progress || old.color != color;
}

/// A one-shot confetti burst from the centre of its box, drawn for
/// [progress] 0..1. Deterministic (seeded), so it is cheap and testable.
class ConfettiPainter extends CustomPainter {
  ConfettiPainter({required this.progress, required this.colors})
      : _pieces = _make(colors.length);

  final double progress;
  final List<Color> colors;
  final List<_Piece> _pieces;

  static List<_Piece> _make(int colorCount) {
    final r = math.Random(7);
    return List.generate(42, (i) {
      // Mostly upward, fanned left and right.
      final angle = -math.pi / 2 + (r.nextDouble() - 0.5) * math.pi * 1.1;
      final speed = 220 + r.nextDouble() * 260;
      return _Piece(
        vx: math.cos(angle) * speed,
        vy: math.sin(angle) * speed,
        spin: (r.nextDouble() - 0.5) * 14,
        size: 4 + r.nextDouble() * 5,
        color: i % math.max(1, colorCount),
        round: r.nextBool(),
        start: (r.nextDouble() - 0.5) * 80,
      );
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final origin = size.center(Offset.zero);
    final t = progress * 1.15; // seconds-ish
    const gravity = 520.0;
    final fade = progress < 0.7 ? 1.0 : (1 - (progress - 0.7) / 0.3);
    final paint = Paint();
    for (final p in _pieces) {
      final x = origin.dx + p.start + p.vx * t;
      final y = origin.dy + p.vy * t + 0.5 * gravity * t * t;
      paint.color = colors[p.color].withValues(alpha: fade.clamp(0.0, 1.0));
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(p.spin * t);
      if (p.round) {
        canvas.drawCircle(Offset.zero, p.size / 2, paint);
      } else {
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset.zero,
            width: p.size,
            height: p.size * 0.55,
          ),
          paint,
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant ConfettiPainter old) => old.progress != progress;
}

class _Piece {
  const _Piece({
    required this.vx,
    required this.vy,
    required this.spin,
    required this.size,
    required this.color,
    required this.round,
    required this.start,
  });

  final double vx;
  final double vy;
  final double spin;
  final double size;
  final int color;
  final bool round;
  final double start;
}

// ---------------------------------------------------------------------------
// Card → detail (container transform)
// ---------------------------------------------------------------------------

/// Opens [builder]'s screen by growing it out of the tapped card: the
/// card's rectangle expands to fill the navigator while the new screen
/// fades in inside it. Popping shrinks it back into the card.
Future<T?> openFromCard<T>(
  BuildContext cardContext, {
  required WidgetBuilder builder,
  double radius = 16,
}) {
  final navigator = Navigator.of(cardContext);
  final navBox = navigator.context.findRenderObject() as RenderBox?;
  final cardBox = cardContext.findRenderObject() as RenderBox?;
  if (navBox == null || cardBox == null || !cardBox.attached) {
    return navigator.push<T>(MaterialPageRoute(builder: builder));
  }
  final origin = cardBox.localToGlobal(Offset.zero, ancestor: navBox);
  return navigator.push<T>(
    ExpandFromRectRoute<T>(
      builder: builder,
      sourceRect: origin & cardBox.size,
      sourceRadius: radius,
      surface: Theme.of(cardContext).colorScheme.surface,
    ),
  );
}

class ExpandFromRectRoute<T> extends PageRoute<T> {
  ExpandFromRectRoute({
    required this.builder,
    required this.sourceRect,
    required this.surface,
    this.sourceRadius = 16,
  });

  final WidgetBuilder builder;
  final Rect sourceRect;
  final double sourceRadius;
  final Color surface;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => Motion.expand;

  @override
  Duration get reverseTransitionDuration => Motion.page;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) =>
      builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return LayoutBuilder(
      builder: (context, constraints) {
        final full = Offset.zero & constraints.biggest;
        return AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, child) {
            final t = Curves.fastOutSlowIn.transform(animation.value);
            final rect = Rect.lerp(sourceRect, full, t)!;
            final content = const Interval(0.3, 0.85, curve: Curves.easeOut)
                .transform(animation.value);
            return Stack(
              children: [
                Positioned.fromRect(
                  rect: rect,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(sourceRadius * (1 - t)),
                    child: ColoredBox(
                      color: surface,
                      child: FittedBox(
                        fit: BoxFit.fitWidth,
                        alignment: Alignment.topCenter,
                        clipBehavior: Clip.hardEdge,
                        child: SizedBox(
                          width: full.width,
                          height: full.height,
                          child: Opacity(opacity: content, child: child),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
