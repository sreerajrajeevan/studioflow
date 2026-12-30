import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/main.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/core/payroll_engine.dart';
import 'package:studioflow/core/studio_time.dart';
import 'package:studioflow/data/advance_service.dart';
import 'package:studioflow/data/cloud/sync_service.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/payroll_repository.dart';
import 'package:studioflow/data/people_repository.dart';
import 'package:studioflow/data/providers.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/domain/models.dart';

/// Staff self-service salary advances: the allowance arithmetic, the
/// request → approve/decline flow, and that only money actually given
/// is deducted in payroll.
void main() {
  late AppDatabase db;
  late DriftEmployeeRepository employees;
  late DriftAttendanceRepository attendance;
  late DriftAdvanceRepository advances;
  late DriftPayrollRepository payroll;
  late AdvanceService service;
  final today = StudioTime.todayKey();
  final period = today.substring(0, 7);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    employees = DriftEmployeeRepository(db);
    attendance = DriftAttendanceRepository(db);
    advances = DriftAdvanceRepository(db);
    payroll = DriftPayrollRepository(db);
    service = AdvanceService(advances: advances, payroll: payroll);
    // A daily-wage stylist at ₹1,000 a day who worked today.
    await employees.upsert(
      const Employee(
        id: 'emp_1',
        name: 'Arun',
        role: 'Stylist',
        salaryType: SalaryType.daily,
        monthlySalaryPaise: 100000,
      ),
    );
    await attendance.mark(
      employeeId: 'emp_1',
      dateKey: today,
      status: AttendanceStatus.present,
      actor: 'Owner',
    );
  });

  tearDown(() async => db.close());

  Future<int> earned() async => (await payroll.preview(period))
      .singleWhere((l) => l.employee.id == 'emp_1')
      .computation
      .earningsPaise;

  int halfRoundedDown(int paise) {
    final raw = paise * 50 ~/ 100;
    return raw - raw % 100;
  }

  Future<SalaryAdvance> ask(
    String id,
    int paise, {
    AdvancePolicy policy = AdvancePolicy.standard,
  }) =>
      service.request(
        id: id,
        employeeId: 'emp_1',
        amountPaise: paise,
        policy: policy,
        actor: 'Staff: Arun',
      );

  group('allowance', () {
    test('half of what is earned so far, minus taken and waiting', () async {
      final e = await earned();
      expect(e, greaterThanOrEqualTo(100000), reason: 'worked today');
      final limit = halfRoundedDown(e);

      var a = await service.allowanceFor('emp_1', AdvancePolicy.standard);
      expect(a.earnedPaise, e);
      expect(a.limitPaise, limit);
      expect(a.availablePaise, limit);
      expect(a.canRequest, isTrue);

      await ask('adv_a', 20000);
      a = await service.allowanceFor('emp_1', AdvancePolicy.standard);
      expect(a.pendingPaise, 20000);
      expect(a.takenPaise, 0, reason: 'not given until approved');
      expect(a.availablePaise, limit - 20000);

      await advances.approve('adv_a', actor: 'Owner');
      a = await service.allowanceFor('emp_1', AdvancePolicy.standard);
      expect(a.pendingPaise, 0);
      expect(a.takenPaise, 20000);
      expect(a.availablePaise, limit - 20000);
      expect(a.balancePaise, e - 20000);
    });

    test('the daily cap limits what can be asked today', () async {
      const policy = AdvancePolicy(dailyLimitPaise: 30000);
      await ask('adv_1', 25000, policy: policy);
      final a = await service.allowanceFor('emp_1', policy);
      expect(a.availablePaise, 5000);
      expect(
        () => ask('adv_2', 6000, policy: policy),
        throwsA(isA<AdvanceRequestException>()),
      );
      await ask('adv_3', 5000, policy: policy);
      final after = await service.allowanceFor('emp_1', policy);
      expect(after.canRequest, isFalse);
      expect(after.blockedReason, contains("today's limit"));
    });

    test('over the limit, nothing earned, or switched off is refused',
        () async {
      final limit = halfRoundedDown(await earned());
      expect(
        () => ask('adv_big', limit + 100),
        throwsA(isA<AdvanceRequestException>()),
      );
      const off = AdvancePolicy(staffCanRequest: false);
      expect(
        () => ask('adv_off', 100, policy: off),
        throwsA(isA<AdvanceRequestException>()),
      );
      expect(await advances.listAll(), isEmpty);

      await employees.upsert(
        const Employee(
          id: 'emp_2',
          name: 'Meera',
          role: 'Stylist',
          salaryType: SalaryType.daily,
          monthlySalaryPaise: 100000,
        ),
      );
      final none = await service.allowanceFor('emp_2', AdvancePolicy.standard);
      // Unmarked days may be paid under the studio's rules; either way a
      // request is only possible against money actually earned.
      expect(none.availablePaise <= halfRoundedDown(none.earnedPaise), isTrue);
    });

    test('a request is idempotent on its id (double swipe)', () async {
      await ask('adv_same', 10000);
      await ask('adv_same', 10000);
      expect(await advances.listAll(), hasLength(1));
    });
  });

  group('owner decisions', () {
    test('automatic mode records the advance as given straight away', () async {
      const auto = AdvancePolicy(approval: AdvanceApproval.automatic);
      final a = await ask('adv_auto', 10000, policy: auto);
      expect(a.status, AdvanceStatus.approved);
      expect(a.decidedBy, contains('Automatic'));
      expect(await advances.pendingCount(), 0);
    });

    test('approve or decline exactly once', () async {
      await ask('adv_x', 10000);
      await ask('adv_y', 10000);
      expect(await advances.pendingCount(), 2);

      final approved = await advances.approve(
        'adv_x',
        actor: 'Owner',
        method: AdvanceMethod.upi,
      );
      expect(approved.status, AdvanceStatus.approved);
      expect(approved.method, AdvanceMethod.upi);
      expect(approved.decidedBy, 'Owner');
      // Same outcome twice is harmless; the opposite is refused.
      await advances.approve('adv_x', actor: 'Owner');
      expect(
        () => advances.decline('adv_x', actor: 'Owner'),
        throwsStateError,
      );

      final declined = await advances.decline(
        'adv_y',
        actor: 'Owner',
        reason: 'Took one yesterday',
      );
      expect(declined.status, AdvanceStatus.declined);
      expect(declined.decisionNote, 'Took one yesterday');
      expect(
        () => advances.reverse('adv_y', actor: 'Owner'),
        throwsStateError,
        reason: 'only money given can be reversed',
      );
      expect(await advances.pendingCount(), 0);
    });

    test('payroll deducts only approved advances', () async {
      await ask('adv_wait', 10000);
      await ask('adv_no', 10000);
      await ask('adv_yes', 10000);
      await advances.decline('adv_no', actor: 'Owner');
      await advances.approve('adv_yes', actor: 'Owner');
      final line = (await payroll.preview(period))
          .singleWhere((l) => l.employee.id == 'emp_1');
      expect(line.advancesPaise, 10000);
      expect(
        await advances.totalForPeriod(
          'emp_1',
          fromKey: '$period-01',
          toKey: '$period-31',
        ),
        10000,
      );
    });

    test('approving after the month is paid out moves it to this month',
        () async {
      // A request from a closed month (its payroll is approved).
      await advances.record(
        SalaryAdvance(
          id: 'adv_old',
          employeeId: 'emp_1',
          amountPaise: 10000,
          businessDateKey: '2026-10-15',
          recordedAt: DateTime(2026, 10, 15, 12),
          method: AdvanceMethod.cash,
          recordedBy: 'Staff: Arun',
          status: AdvanceStatus.pending,
        ),
      );
      await payroll.saveSettings(
        const PayrollRules(),
        markReviewed: true,
      );
      final draft = await payroll.getOrCreateDraft('2026-10', 'Owner');
      await payroll.approve(draft.id, 'Owner', acknowledgeIncomplete: true);

      final request =
          (await advances.listAll(status: AdvanceStatus.pending)).single;
      final (approved, moved) = await service.approve(
        request,
        actor: 'Owner',
        method: AdvanceMethod.cash,
      );
      expect(moved, isTrue);
      expect(approved.businessDateKey, today);
      final line = (await payroll.preview(period))
          .singleWhere((l) => l.employee.id == 'emp_1');
      expect(line.advancesPaise, 10000, reason: 'deducted this month');
    });
  });

  group('sync payload', () {
    test("staff-made advances are marked so the owner's phone is told",
        () async {
      await ask('adv_s1', 10000);
      await ask(
        'adv_s2',
        10000,
        policy: const AdvancePolicy(approval: AdvanceApproval.automatic),
      );
      await advances.record(
        SalaryAdvance(
          id: 'adv_o1',
          employeeId: 'emp_1',
          amountPaise: 10000,
          businessDateKey: today,
          recordedAt: DateTime.now(),
          method: AdvanceMethod.cash,
          recordedBy: 'Owner',
        ),
      );
      final rows = {
        for (final r in await db.select(db.salaryAdvances).get()) r.id: r,
      };
      Map<String, Object?> payload(String id) =>
          SyncService.advancePayload(rows[id]!, deviceId: 'dev-1');
      expect(payload('adv_s1')['source'], 'STAFF');
      expect(payload('adv_s2')['source'], 'STAFF');
      expect(payload('adv_o1')['source'], 'OWNER');
      expect(payload('adv_s1')['originDeviceId'], 'dev-1');
      expect(payload('adv_s1')['status'], 'PENDING');
    });
  });

  group('policy', () {
    test('round-trips through the studio settings', () {
      const policy = AdvancePolicy(
        staffCanRequest: true,
        approval: AdvanceApproval.automatic,
        limitPercent: 75,
        dailyLimitPaise: 50000,
      );
      final branding = genericStudioBranding.copyWith(advancePolicy: policy);
      final restored = genericStudioBranding
          .withPreferencesJson(branding.preferencesToJson());
      expect(restored.advancePolicy, policy);
      // Bad values fall back to the defaults.
      expect(
        AdvancePolicy.fromJson({'limitPercent': 400, 'approval': 'x'}),
        AdvancePolicy.standard,
      );
    });
  });

  group('screens', () {
    Future<void> pumpAs(
      WidgetTester tester, {
      required AppRole role,
      AdvancePolicy policy = AdvancePolicy.standard,
    }) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            brandingProvider.overrideWith(
              (ref) => genericStudioBranding.copyWith(advancePolicy: policy),
            ),
            setupRequiredProvider.overrideWith((ref) => false),
            roleProvider.overrideWith((ref) => role),
            activeStaffProvider.overrideWith(
              (ref) => role == AppRole.staff
                  ? const ActiveUser(employeeId: 'emp_1', name: 'Arun')
                  : null,
            ),
          ],
          child: const StudioFlowApp(),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openFromMore(WidgetTester tester, String label) async {
      await tester.tap(find.byIcon(Icons.more_horiz));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    testWidgets('staff ask for an advance from My pay', (tester) async {
      await pumpAs(tester, role: AppRole.staff);
      await openFromMore(tester, 'My pay');
      expect(find.text('My pay'), findsWidgets);
      expect(find.byKey(const ValueKey('my_pay_earned')), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('my_advance_amount')),
        '200',
      );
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
      await tester.drag(swipe, const Offset(600, 0));
      await tester.pumpAndSettle();

      final saved = await advances.listAll();
      expect(saved, hasLength(1));
      expect(saved.single.amountPaise, 20000);
      expect(saved.single.status, AdvanceStatus.pending);
      expect(saved.single.recordedBy, 'Staff: Arun');
      expect(find.text('Waiting for owner'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the owner sees the request and approves it', (tester) async {
      await ask('adv_req', 30000);
      await pumpAs(tester, role: AppRole.owner);
      // The dashboard tells the owner first.
      await tester.ensureVisible(find.byKey(const ValueKey('home_link_dashboard')));
      await tester.tap(find.byKey(const ValueKey('home_link_dashboard')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('dashboard_advance_requests')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('dashboard_advance_requests')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('request_adv_req')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('approve_adv_req')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm_approve')));
      await tester.pumpAndSettle();

      final entry = (await advances.listAll()).single;
      expect(entry.status, AdvanceStatus.approved);
      expect(entry.decidedBy, 'Owner');
      expect(find.byKey(const ValueKey('request_adv_req')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the owner declines with a reason', (tester) async {
      await ask('adv_dec', 30000);
      await pumpAs(tester, role: AppRole.owner);
      await openFromMore(tester, 'Advances');
      await tester.tap(find.byKey(const ValueKey('decline_adv_dec')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('decline_reason')),
        'Ask again next week',
      );
      await tester.tap(find.byKey(const ValueKey('confirm_decline')));
      await tester.pumpAndSettle();
      final entry = (await advances.listAll()).single;
      expect(entry.status, AdvanceStatus.declined);
      expect(entry.decisionNote, 'Ask again next week');
    });

    testWidgets('the owner turns approval off and on', (tester) async {
      await pumpAs(tester, role: AppRole.owner);
      await openFromMore(tester, 'Advances');
      final options = find.byKey(const PageStorageKey('advance_options'));
      await tester.scrollUntilVisible(options, 300,
          scrollable: find.descendant(of: find.byKey(const ValueKey('advances_list')),
              matching: find.byType(Scrollable)).first);
      await tester.tap(find.descendant(of: options, matching: find.text('Advance settings')));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const ValueKey('policy_require_approval'));
      await tester.scrollUntilVisible(
        toggle,
        300,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('advances_list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const ValueKey('advances_list'))),
      );
      expect(
        container.read(brandingProvider).advancePolicy.approval,
        AdvanceApproval.automatic,
      );
      // Without a Firebase project in the build, the phone switch
      // explains why it is off instead of failing.
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey('notify_this_phone')),
            )
            .onChanged,
        isNull,
      );
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        container.read(brandingProvider).advancePolicy.approval,
        AdvanceApproval.ownerApproves,
      );
    });

    testWidgets('My pay is staff-only; Advances is owner-only', (tester) async {
      expect(roleCanSee(AppRole.staff, '/my-pay'), isTrue);
      expect(roleCanSee(AppRole.owner, '/my-pay'), isFalse);
      expect(roleCanSee(AppRole.staff, '/advances'), isFalse);
      expect(roleCanSee(AppRole.owner, '/advances'), isTrue);
    });
  });
}
