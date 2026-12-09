import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/core/motion_kit.dart';

/// The choreography kit: every effect must settle, end in its rest
/// state, respect reduced motion, and never block the action it
/// decorates.
void main() {
  Widget host(Widget child, {bool reduceMotion = false}) => MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reduceMotion),
            child: Scaffold(body: Center(child: child)),
          ),
        ),
      );

  double opacityOf(WidgetTester tester, Finder child) => tester
      .widget<Opacity>(
        find.ancestor(of: child, matching: find.byType(Opacity)).first,
      )
      .opacity;

  group('Reveal', () {
    testWidgets('starts hidden, staggers, and ends fully shown',
        (tester) async {
      await tester.pumpWidget(host(const Column(
        children: [
          Reveal(index: 0, child: Text('first')),
          Reveal(index: 4, child: Text('fifth')),
        ],
      )));
      expect(opacityOf(tester, find.text('first')), 0);
      await tester.pump(const Duration(milliseconds: 200));
      // The later item is still waiting for its beat.
      expect(
        opacityOf(tester, find.text('first')),
        greaterThan(opacityOf(tester, find.text('fifth'))),
      );
      await tester.pumpAndSettle();
      expect(opacityOf(tester, find.text('first')), 1);
      expect(opacityOf(tester, find.text('fifth')), 1);
    });

    testWidgets('reduced motion shows everything at once', (tester) async {
      await tester.pumpWidget(
        host(const Reveal(index: 3, child: Text('now')), reduceMotion: true),
      );
      expect(opacityOf(tester, find.text('now')), 1);
    });

    testWidgets('revealEach passes spacers through and keeps keys',
        (tester) async {
      final wrapped = revealEach([
        const Text('a', key: ValueKey('a')),
        const SizedBox(height: 8),
        const Text('b'),
      ]);
      expect(wrapped[0], isA<Reveal>());
      expect(wrapped[0].key, const ValueKey<Key>(ValueKey('a')));
      expect(wrapped[1], isA<SizedBox>());
      expect((wrapped[2] as Reveal).index, 1);
    });
  });

  group('SwipeToConfirm', () {
    Future<(List<String>, Finder)> pumpSwipe(
      WidgetTester tester, {
      bool succeed = true,
      bool reduceMotion = false,
    }) async {
      final log = <String>[];
      await tester.pumpWidget(host(
        SizedBox(
          width: 360,
          child: SwipeToConfirm(
            key: const ValueKey('swipe'),
            label: 'Swipe to finalize',
            doneLabel: 'Paid',
            onConfirm: () async {
              log.add('confirm');
              return succeed;
            },
            onCelebrated: () => log.add('celebrated'),
          ),
        ),
        reduceMotion: reduceMotion,
      ));
      return (log, find.byKey(const ValueKey('swipe')));
    }

    testWidgets('a short drag springs back and does nothing', (tester) async {
      final (log, swipe) = await pumpSwipe(tester);
      await tester.drag(swipe, const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(log, isEmpty);
      expect(find.text('Swipe to finalize'), findsOneWidget);
    });

    testWidgets('a full swipe confirms, then celebrates once', (tester) async {
      final (log, swipe) = await pumpSwipe(tester);
      await tester.drag(swipe, const Offset(400, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(log, ['confirm']);
      expect(find.text('Paid'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(log, ['confirm', 'celebrated']);
      // Done is final: another swipe cannot confirm twice.
      await tester.drag(swipe, const Offset(400, 0));
      await tester.pumpAndSettle();
      expect(log, ['confirm', 'celebrated']);
    });

    testWidgets('a failed action resets so it can be retried', (tester) async {
      final (log, swipe) = await pumpSwipe(tester, succeed: false);
      await tester.drag(swipe, const Offset(400, 0));
      await tester.pumpAndSettle();
      expect(log, ['confirm']);
      expect(find.text('Swipe to finalize'), findsOneWidget);
      await tester.drag(swipe, const Offset(400, 0));
      await tester.pumpAndSettle();
      expect(log, ['confirm', 'confirm']);
    });

    testWidgets('screen readers can activate it without dragging',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final (log, _) = await pumpSwipe(tester);
      final node =
          tester.getSemantics(find.bySemanticsLabel('Swipe to finalize'));
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pumpAndSettle();
      expect(log, ['confirm', 'celebrated']);
      semantics.dispose();
    });

    testWidgets('reduced motion still confirms and celebrates', (tester) async {
      final (log, swipe) = await pumpSwipe(tester, reduceMotion: true);
      await tester.drag(swipe, const Offset(400, 0));
      await tester.pumpAndSettle();
      expect(log, ['confirm', 'celebrated']);
    });
  });

  group('FlyToCart', () {
    testWidgets('a token flies into the target and is gone after landing',
        (tester) async {
      await tester.pumpWidget(host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Builder(
              builder: (context) => TextButton(
                onPressed: () => FlyToCart.launch(
                  context,
                  token: const FlightToken(label: 'HC'),
                ),
                child: const Text('add'),
              ),
            ),
            const SizedBox(height: 300),
            const CartFlightTarget(child: Text('bill')),
          ],
        ),
      ));
      await tester.tap(find.text('add'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(FlightToken), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byType(FlightToken), findsNothing);
      expect(find.text('bill'), findsOneWidget);
    });

    testWidgets('without a target nothing is launched', (tester) async {
      await tester.pumpWidget(host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => FlyToCart.launch(
              context,
              token: const FlightToken(label: 'HC'),
            ),
            child: const Text('add'),
          ),
        ),
      ));
      await tester.tap(find.text('add'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(FlightToken), findsNothing);
    });
  });

  testWidgets('RollingText settles on the new value and keeps its key',
      (tester) async {
    Widget roll(int v) => host(RollingText(
          '$v',
          value: v,
          textKey: const ValueKey('qty'),
        ));
    await tester.pumpWidget(roll(1));
    await tester.pumpWidget(roll(2));
    await tester.pump(const Duration(milliseconds: 60));
    // Mid-roll both values are on screen.
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('1'), findsNothing);
    expect(tester.widget<Text>(find.byKey(const ValueKey('qty'))).data, '2');
  });

  testWidgets('CountUpText lands exactly on the value', (tester) async {
    await tester.pumpWidget(host(
      CountUpText(value: 12345, format: (v) => 'Rs $v'),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Rs 12345'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('Rs 12345'), findsOneWidget);
  });

  testWidgets('openFromCard grows the card into a page and back',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: Builder(
            builder: (context) => SizedBox(
              width: 200,
              height: 80,
              child: InkWell(
                onTap: () => openFromCard<void>(
                  context,
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Detail')),
                    body: const Center(child: Text('Invoice body')),
                  ),
                ),
                child: const Text('card'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('card'));
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.text('Invoice body'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Invoice body'), findsNothing);
    expect(find.text('card'), findsOneWidget);
  });
}
