/// Review renders of the advance screens (not part of the suite):
///   flutter test --update-goldens tool/advances_shots_test.dart
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/providers.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/domain/models.dart';
import 'package:studioflow/core/studio_time.dart';
import 'package:studioflow/data/people_repository.dart';
import 'package:studioflow/main.dart';

void main() {
  setUpAll(() async {
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    if (flutterRoot == null) return;
    final fontsDir = '$flutterRoot/bin/cache/artifacts/material_fonts';
    Future<void> load(String family, String file) async {
      final f = File('$fontsDir/$file');
      if (await f.exists()) {
        final loader = FontLoader(family)
          ..addFont(
              Future.value(ByteData.view((await f.readAsBytes()).buffer)));
        await loader.load();
      }
    }

    // Buttons and chips use theme text styles without a family, which
    // the test engine renders in its block font; give that default
    // family real glyphs so the film reads like the device.
    for (final family in ['FlutterTest', 'Ahem']) {
      await load(family, 'Roboto-Regular.ttf');
      await load(family, 'Roboto-Medium.ttf');
      await load(family, 'Roboto-Bold.ttf');
    }
    await load('Roboto', 'Roboto-Regular.ttf');
    await load('Roboto', 'Roboto-Medium.ttf');
    await load('Roboto', 'Roboto-Bold.ttf');
    await load('MaterialIcons', 'MaterialIcons-Regular.otf');
  });

  final salon = genericStudioBranding.copyWith(
    businessName: 'Urban Edge Salon',
    tagline: 'Hair · Beauty · Spa',
    businessType: BusinessType.unisexParlour,
    staffTerm: 'Stylist',
    customerTerm: 'Client',
  );

  testWidgets('advance screens', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await seedSampleDataIfEmpty(db);
    final attendance = DriftAttendanceRepository(db);
    final today = StudioTime.todayKey();
    final (y, m, d) = StudioTime.parseKey(today);
    for (var day = 1; day <= d; day++) {
      await attendance.mark(
        employeeId: 'emp_1',
        dateKey: '$y-${m.toString().padLeft(2, '0')}-'
            '${day.toString().padLeft(2, '0')}',
        status: AttendanceStatus.present,
        actor: 'Owner',
      );
    }
    final employee = (await DriftEmployeeRepository(db).listActive()).first;

    Future<void> shot(String name) => expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('advance_shots/$name.png'),
        );

    Future<void> pumpAs(AppRole role) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            brandingProvider.overrideWith((ref) => salon),
            setupRequiredProvider.overrideWith((ref) => false),
            lockEnabledProvider.overrideWith((ref) => true),
            unlockedProvider.overrideWith((ref) => true),
            roleProvider.overrideWith((ref) => role),
            activeStaffProvider.overrideWith(
              (ref) => role == AppRole.staff
                  ? ActiveUser(employeeId: employee.id, name: employee.name)
                  : null,
            ),
          ],
          child: const StudioFlowApp(),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> more(String label) async {
      await tester.tap(find.byIcon(Icons.more_horiz));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    // Staff: My pay.
    await pumpAs(AppRole.staff);
    await more('My pay');
    await shot('1_my_pay');
    await tester.enterText(
        find.byKey(const ValueKey('my_advance_amount')), '1500');
    await tester.enterText(
        find.byKey(const ValueKey('my_advance_note')), 'Rent this week');
    await tester.pumpAndSettle();
    final swipe = find.byKey(const ValueKey('take_advance_button'));
    await tester.scrollUntilVisible(
      swipe,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('my_pay_list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(swipe);
    await tester.pumpAndSettle();
    await shot('2_my_pay_form');
    final g = await tester.startGesture(tester.getTopLeft(swipe) +
        const Offset(32, 32));
    for (var i = 0; i < 8; i++) {
      await g.moveBy(const Offset(30, 0));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await shot('3_swiping');
    await g.moveBy(const Offset(400, 0));
    await g.up();
    await tester.pump(const Duration(milliseconds: 500));
    await shot('4_sent');
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('my_pay_list')),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    await shot('5_my_pay_list');

    // Owner.
    await pumpAs(AppRole.owner);
    await tester.tap(find.text('Dashboard').first);
    await tester.pumpAndSettle();
    await shot('6_owner_dashboard');
    await tester.tap(find.byKey(const ValueKey('dashboard_advance_requests')));
    await tester.pumpAndSettle();
    await shot('7_owner_advances');
    final request = (await DriftAdvanceRepository(db).listAll()).first;
    await tester.tap(find.byKey(ValueKey('approve_${request.id}')));
    await tester.pumpAndSettle();
    await shot('8_approve_sheet');
    await tester.tap(find.byKey(const ValueKey('confirm_approve')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('advances_list')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    await shot('9_ledger');
    await tester.drag(
      find.byKey(const ValueKey('advances_list')),
      const Offset(0, -900),
    );
    await tester.pumpAndSettle();
    await shot('10_rules');
    tester.view.reset();
    await db.close();
  });
}
