import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/main.dart';
import 'test_database.dart';

/// Simple home + four tabs (approved 2026-12-27): the app lands on a
/// one-button home, the bar/rail hold exactly Home, Attendance,
/// History and More, and the More sheet is grouped People / Money /
/// Studio with role filtering intact.
void main() {
  late Override dbOverride;

  setUpAll(() async {
    dbOverride = await seededTestDatabase();
  });

  Future<void> pumpApp(
    WidgetTester tester,
    Size size, {
    AppRole role = AppRole.owner,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbOverride,
          roleProvider.overrideWith((ref) => role),
        ],
        child: const StudioFlowApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('phone: lands on one-button home with four tabs', (tester) async {
    await pumpApp(tester, const Size(390, 844));

    // Home: studio identity, one big New Bill button, quiet links —
    // no employee list, no cards.
    expect(find.byKey(const ValueKey('home_new_bill_button')), findsOneWidget);
    expect(find.text('New Bill'), findsOneWidget);
    expect(find.byKey(const ValueKey('home_link_attendance')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_link_history')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_link_dashboard')), findsOneWidget);
    expect(find.text("Who's billing?"), findsNothing);
    expect(find.text('Arun Kumar'), findsNothing);

    // Exactly four tabs, icon + text; Dashboard is not a tab (the
    // only 'Dashboard' text is the quiet home link).
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Attendance'), findsNWidgets(2)); // link + tab
    expect(find.text('History'), findsNWidgets(2)); // link + tab
    expect(find.text('More'), findsOneWidget);
    expect(find.text('Dashboard'), findsOneWidget); // link only
    expect(find.byIcon(Icons.home_rounded), findsOneWidget);
    expect(find.byIcon(Icons.event_available_outlined), findsOneWidget);
    expect(find.byIcon(Icons.receipt_long_outlined), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz), findsOneWidget);
  });

  testWidgets('New Bill opens Who\'s billing; Home tab returns',
      (tester) async {
    await pumpApp(tester, const Size(390, 844));
    await startNewBill(tester);
    expect(find.text("Who's billing?"), findsOneWidget);
    expect(find.text('Arun Kumar'), findsOneWidget);

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home_new_bill_button')), findsOneWidget);
    expect(find.text("Who's billing?"), findsNothing);
  });

  testWidgets('home links reach Attendance, History and Dashboard',
      (tester) async {
    await pumpApp(tester, const Size(390, 844));

    await tester.tap(find.byKey(const ValueKey('home_link_attendance')));
    await tester.pumpAndSettle();
    expect(find.text('Daily marking'), findsOneWidget);

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home_link_history')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home_new_bill_button')), findsNothing);
    expect(find.text('Daily marking'), findsNothing);

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home_link_dashboard')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home_new_bill_button')), findsNothing);
    expect(find.text('Daily marking'), findsNothing);
  });

  testWidgets('More sheet is grouped People / Money / Studio (owner)',
      (tester) async {
    await pumpApp(tester, const Size(390, 844));
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();

    expect(find.text('PEOPLE'), findsOneWidget);
    expect(find.text('MONEY'), findsOneWidget);
    expect(find.text('STUDIO'), findsOneWidget);
    expect(find.text('Employees'), findsOneWidget);
    expect(find.text('Salary'), findsOneWidget);
    expect(find.text('Advances'), findsOneWidget);
    expect(find.text('Services'), findsOneWidget);
    expect(find.text('Dashboard & Reports'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    // My pay is the staff member's own page, not the owner's.
    expect(find.text('My pay'), findsNothing);
  });

  testWidgets('More sheet keeps role filtering (staff)', (tester) async {
    await pumpApp(tester, const Size(390, 844), role: AppRole.staff);
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();

    // No People group for staff; Money holds only My pay.
    expect(find.text('PEOPLE'), findsNothing);
    expect(find.text('MONEY'), findsOneWidget);
    expect(find.text('My pay'), findsOneWidget);
    expect(find.text('Salary'), findsNothing);
    expect(find.text('Advances'), findsNothing);
    expect(find.text('Employees'), findsNothing);
    expect(find.text('Settings'), findsNothing);
    expect(find.text('Dashboard & Reports'), findsOneWidget);
  });

  testWidgets('tablet rail holds the same four destinations', (tester) async {
    await pumpApp(tester, const Size(1280, 800));
    expect(find.byKey(const ValueKey('home_new_bill_button')), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    expect(find.byIcon(Icons.home_rounded), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz), findsOneWidget);
    // No Dashboard tab on the rail either.
    expect(find.byIcon(Icons.space_dashboard_outlined), findsNothing);
    expect(find.byIcon(Icons.space_dashboard_rounded), findsNothing);
  });
}
