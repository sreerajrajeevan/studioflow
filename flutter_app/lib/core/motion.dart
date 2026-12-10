import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

/// StudioFlow motion system (Task 5.2).
///
/// One animation language for the whole app — restrained, fast, and
/// never blocking input:
///
/// - [fast] (120ms): pressed states, selection acknowledgement, badges.
/// - [standard] (200ms): page transitions, state changes, indicators.
/// - [emphasis] (300ms): the rare moment that deserves weight (sheets).
///
/// Every duration resolves through [Motion.durationOf], which returns
/// [Duration.zero] when the user has enabled reduced motion
/// (MediaQuery.disableAnimations) — motion is decoration, never a
/// requirement, and no interaction ever waits on an animation.
abstract final class Motion {
  static const fast = Duration(milliseconds: 120);
  static const standard = Duration(milliseconds: 200);
  static const emphasis = Duration(milliseconds: 300);

  // Choreography tokens (see motion_kit.dart).
  /// Delay between consecutive items of a staggered entrance.
  static const stagger = Duration(milliseconds: 55);

  /// One item's entrance (fade + rise + settle).
  static const reveal = Duration(milliseconds: 420);

  /// Spring-back after a press or a cancelled drag.
  static const release = Duration(milliseconds: 280);

  /// A badge / counter "pop".
  static const pop = Duration(milliseconds: 380);

  /// An item thrown into the bill.
  static const flight = Duration(milliseconds: 640);

  /// Page fade-through (out, brief rest, in).
  static const page = Duration(milliseconds: 380);

  /// A card growing into its detail screen.
  static const expand = Duration(milliseconds: 460);

  /// Ease-out for things arriving; things should start quick and settle.
  static const curve = Curves.easeOutCubic;
  static const curveEmphasis = Curves.easeInOutCubic;

  /// The token duration, or zero under reduced motion.
  static Duration durationOf(BuildContext context, Duration token) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : token;

  /// Subtle selection haptic where the platform supports it.
  /// Fire-and-forget: a POS tap must never wait on, or fail because of,
  /// the vibrator.
  static void selectionHaptic() {
    try {
      HapticFeedback.selectionClick();
    } catch (_) {
      // Unsupported platform — feedback is optional by design.
    }
  }
}

/// Page transition for the whole app — a fade-through: the outgoing
/// page dissolves quickly, there is a short beat of empty canvas, then
/// the incoming page fades in while settling from a hair below full
/// size. Screens then build their own content in with [Reveal]
/// (motion_kit.dart), so the eye follows the new page top to bottom.
/// Under reduced motion the page simply appears.
Widget fadeThroughTransition(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child,
) {
  if (MediaQuery.disableAnimationsOf(context)) return child;
  final enter = CurvedAnimation(
    parent: animation,
    curve: const Interval(0.35, 1, curve: Curves.easeOutCubic),
    reverseCurve: const Interval(0.6, 1, curve: Curves.easeInCubic),
  );
  // Covered by a newer page: leave fast, in the first third.
  final leave = ReverseAnimation(
    CurvedAnimation(
      parent: secondaryAnimation,
      curve: const Interval(0, 0.35, curve: Curves.easeInCubic),
      reverseCurve: const Interval(0.6, 1, curve: Curves.easeOutCubic),
    ),
  );
  return FadeTransition(
    opacity: leave,
    child: FadeTransition(
      opacity: enter,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.985, end: 1).animate(enter),
        child: child,
      ),
    ),
  );
}

class FadeSlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const FadeSlidePageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      fadeThroughTransition(context, animation, secondaryAnimation, child);
}

/// A go_router page that uses the fade-through. Shell destinations use
/// it so switching tabs dissolves the content while the navigation bar
/// stays put.
CustomTransitionPage<T> fadeThroughPage<T>({
  required LocalKey key,
  required Widget child,
}) =>
    CustomTransitionPage<T>(
      key: key,
      child: child,
      transitionDuration: Motion.page,
      reverseTransitionDuration: Motion.page,
      transitionsBuilder: fadeThroughTransition,
    );

/// The transitions theme applied by both the light and dark themes.
const appPageTransitionsTheme = PageTransitionsTheme(
  builders: <TargetPlatform, PageTransitionsBuilder>{
    TargetPlatform.android: FadeSlidePageTransitionsBuilder(),
    TargetPlatform.iOS: FadeSlidePageTransitionsBuilder(),
    TargetPlatform.macOS: FadeSlidePageTransitionsBuilder(),
    TargetPlatform.linux: FadeSlidePageTransitionsBuilder(),
    TargetPlatform.windows: FadeSlidePageTransitionsBuilder(),
  },
);
