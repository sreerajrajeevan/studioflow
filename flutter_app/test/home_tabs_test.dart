import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/main.dart';
import 'test_database.dart';

void main() {
  late Override dbOverride;
  setUpAll(() async { dbOverride = await seededTestDatabase(); });
  Future<void> pumpApp(WidgetTester tester, Size size, {AppRole role = AppRole.owner}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(overrides: [
      dbOverride, roleProvider.overrideWith((ref) => role),
    ], child: const StudioFlowApp()));
    await tester.pumpAndSettle();
  }

  testWidgets('phone home names everyday tasks and keeps four tabs', (tester) async {
    await pumpApp(tester, const Size(390, 844));
    expect(find.byKey(const ValueKey('home_new_bill_button')), findsOneWidget);
    expect(find.text('Mark attendance'), findsOneWidget);
    expect(find.text('Manage team'), findsOneWidget);
    expect(find.text('Services & prices'), findsOneWidget);
    expect(find.text('Pay salaries'), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Attendance'), findsOneWidget);
    expect(find.text('Bills'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    expect(find.text("Who's billing?"), findsNothing);
  });

  testWidgets('New Bill keeps the existing billing entry and Home returns', (tester) async {
    await pumpApp(tester, const Size(390, 844));
    await startNewBill(tester);
    expect(find.text("Who's billing?"), findsOneWidget);
    expect(find.text('Arun Kumar'), findsOneWidget);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home_new_bill_button')), findsOneWidget);
  });

  testWidgets('home actions open attendance, bills and business totals', (tester) async {
    await pumpApp(tester, const Size(390, 844));
    await tester.tap(find.byKey(const ValueKey('home_link_attendance')));
    await tester.pumpAndSettle();
    expect(find.text('Today'), findsOneWidget);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home_link_history')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('history_search')), findsOneWidget);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('home_link_dashboard')));
    await tester.tap(find.byKey(const ValueKey('home_link_dashboard')));
    await tester.pumpAndSettle();
    expect(find.text('Business overview'), findsOneWidget);
  });

  testWidgets('More explains every owner destination', (tester) async {
    await pumpApp(tester, const Size(390, 844));
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    expect(find.text('PEOPLE'), findsOneWidget);
    expect(find.text('MONEY'), findsOneWidget);
    expect(find.text('STUDIO'), findsOneWidget);
    expect(find.text('Employees'), findsOneWidget);
    expect(find.text('Salary'), findsOneWidget);
    expect(find.text('Advances'), findsOneWidget);
    expect(find.text('Add services and update prices'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('My pay'), findsNothing);
  });

  testWidgets('staff home and More keep owner actions private', (tester) async {
    await pumpApp(tester, const Size(390, 844), role: AppRole.staff);
    expect(find.text('Manage team'), findsNothing);
    expect(find.text('Pay salaries'), findsNothing);
    expect(find.byKey(const ValueKey('home_settings')), findsNothing);
    expect(find.text('My pay & advances'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    expect(find.text('PEOPLE'), findsNothing);
    expect(find.text('My pay'), findsOneWidget);
    expect(find.text('Salary'), findsNothing);
    expect(find.text('Settings'), findsNothing);
  });

  testWidgets('tablet keeps the same routes', (tester) async {
    await pumpApp(tester, const Size(1280, 800));
    expect(find.byKey(const ValueKey('home_new_bill_button')), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    expect(find.text('Bills'), findsOneWidget);
  });
}
