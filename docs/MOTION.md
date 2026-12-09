# Motion

StudioFlow's animation language. It is modelled on a reference video
the owner supplied and applied without changing the colours or layout.
It lives in `flutter_app/lib/core/motion_kit.dart`, with its timing
tokens in `flutter_app/lib/core/motion.dart`.

## Rules

1. Motion explains a change: where something came from, where it went,
   or what just happened. It is never decoration.
2. It never blocks input. No action waits for an animation to finish.
3. Nothing loops forever, so every screen settles. This is also what
   lets widget tests use `pumpAndSettle`.
4. Reduced motion (the system "remove animations" setting) collapses
   every effect to its end state.

## Catalogue

| Moment | Widget / helper | Where it is used |
|---|---|---|
| Page change: the old page dissolves, a short beat passes, the new page fades in and settles | `fadeThroughTransition`, `fadeThroughPage` | every shell tab, pushed pages (theme) |
| Page builds top to bottom | `Reveal`, `revealEach` | screen headers, who's billing, client details, service grid, checkout, invoice, dashboard, history, More sheet |
| Press squeeze and spring-back | `Pressable` | service tiles, staff cards, quick actions, history rows, bottom bar, More tiles |
| Item thrown into the bill; the bill pulses and rings on landing | `FlyToCart`, `FlightToken`, `CartFlightTarget` | service tile tap → phone bill bar / tablet bill total |
| Quantities and totals roll to their new value | `RollingText` | bill line quantity and line total, bill totals |
| Badge pop on change | `PopOnChange` | in-bill quantity badge on service tiles |
| Swipe a bill row left to remove it | `Dismissible` with a red "Remove" background | bill panel rows |
| Bottom action arrives last: slides up, then fills with the brand colour | `CtaEntrance` | phone bill bar, bill panel Checkout, invoice "New Bill" |
| Card grows into its detail screen and shrinks back on close | `openFromCard`, `ExpandFromRectRoute` | history rows and recent bills → invoice |
| Figures count up; bars and tracks grow in | `CountUpText`, `GrowIn` | dashboard KPIs, 7-day revenue, report bars |
| Swipe to finalize, success fill, drawn check, confetti | `SwipeToConfirm`, `ConfettiPainter` | checkout "Swipe to finalize" |

Finalizing an invoice cannot be undone, so it takes a swipe instead of
a tap. A short swipe springs back. Screen readers activate it as a
button, and keyboards with Enter or Space. The success pill reads
"Paid · ₹X" only when the whole bill is confirmed as received.
Otherwise it reads "Saved · payment pending".

## Filming the animations

`flutter_app/tool/motion_frames_test.dart` drives the real app through
a full bill and records every frame:

```sh
cd flutter_app
flutter test --update-goldens tool/motion_frames_test.dart
ffmpeg -f concat -safe 0 -i tool/frames/list.txt \
  -vf "fps=30,format=yuv420p" motion.mp4
```

Any framework error during the film is printed with its frame number
and widget chain. That is how the checkout overflow on 390dp phones
was found and fixed.
