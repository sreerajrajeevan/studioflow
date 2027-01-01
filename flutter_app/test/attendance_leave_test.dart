import 'package:drift/native.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/core/leave_rules.dart';
import 'package:studioflow/core/studio_time.dart';
import 'package:studioflow/core/theme.dart';
import 'package:studioflow/data/cloud/cloud_store.dart';
import 'package:studioflow/data/cloud/firestore_api.dart';
import 'package:studioflow/data/cloud/sync_service.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/leave_repository.dart';
import 'package:studioflow/data/people_repository.dart';
import 'package:studioflow/data/providers.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/domain/models.dart';
import 'package:studioflow/features/attendance/attendance_screen.dart';

const _rahul = Employee(id: 'e1', name: 'Rahul Nair', role: 'Stylist');
final _today = StudioTime.todayKey();
String _day(int n) => StudioTime.addDays(_today, n);

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;
  group('login and leave rules', () {
    late AppDatabase db;
    late DriftAttendanceRepository attendance;
    late DriftLeaveRepository leaves;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      attendance = DriftAttendanceRepository(db);
      leaves = DriftLeaveRepository(db);
      await DriftEmployeeRepository(db).upsert(_rahul);
    });
    tearDown(() => db.close());

    Future<LeaveDay> only() async => (await leaves.list()).single;
    Future<void> ask(int n, {bool approved = false}) => leaves.apply(
        employeeId: 'e1',
        dateKeys: [_day(n)],
        actor: 'Staff: Rahul',
        approved: approved);

    test('checking in records the login time once', () async {
      final first = await attendance.checkIn(employeeId: 'e1', actor: 'Staff');
      expect(first.status, AttendanceStatus.present);
      expect(first.dateKey, _today);
      expect(
          DateTime.now().difference(first.checkInAt!).inSeconds, lessThan(5));
      final again = await attendance.checkIn(employeeId: 'e1', actor: 'Staff');
      expect(again.checkInAt, first.checkInAt);
      expect(await attendance.auditFor('e1', _today), hasLength(1));
    });

    test('a day the owner set cannot be checked in over', () async {
      await attendance.mark(
          employeeId: 'e1',
          dateKey: _today,
          status: AttendanceStatus.absent,
          actor: 'Owner');
      await expectLater(attendance.checkIn(employeeId: 'e1', actor: 'Staff'),
          throwsStateError);
    });

    test('leave can be asked for from today to 30 days ahead', () async {
      await expectLater(ask(-1), throwsStateError);
      await expectLater(ask(31), throwsStateError);
      await ask(0);
      await ask(30);
      await expectLater(ask(30), throwsStateError, reason: 'asked already');
      expect(await leaves.list(), hasLength(2));
    });

    test('one bad day keeps the whole request from being saved', () async {
      await expectLater(
          leaves.apply(
              employeeId: 'e1', dateKeys: [_day(3), _day(31)], actor: 'S'),
          throwsStateError);
      expect(await leaves.list(), isEmpty);
    });

    test('cancelling approved leave needs the owner too', () async {
      await ask(0);
      await leaves.decide(await only(), approve: true, actor: 'Owner');
      await expectLater(attendance.checkIn(employeeId: 'e1', actor: 'Staff'),
          throwsStateError);

      await leaves.cancel(await only());
      expect((await only()).status, LeaveStatus.cancelPending);
      await expectLater(attendance.checkIn(employeeId: 'e1', actor: 'Staff'),
          throwsStateError,
          reason: 'still on leave until the owner agrees');

      await leaves.decide(await only(), approve: false, actor: 'Owner');
      expect((await only()).status, LeaveStatus.approved);

      await leaves.cancel(await only());
      await leaves.decide(await only(), approve: true, actor: 'Owner');
      expect((await only()).status, LeaveStatus.cancelled);
      await attendance.checkIn(employeeId: 'e1', actor: 'Staff');
    });

    test('an undecided request is taken back freely, or by coming to work',
        () async {
      await ask(4);
      await leaves.cancel(await only());
      expect((await only()).status, LeaveStatus.withdrawn);
      await ask(4);
      expect((await only()).status, LeaveStatus.pending);

      await ask(0);
      await attendance.checkIn(employeeId: 'e1', actor: 'Staff');
      expect((await leaves.list()).first.status, LeaveStatus.withdrawn);
    });

    test('the owner decides only what they were looking at', () async {
      await ask(4);
      final seen = await only();
      await leaves.cancel(seen);
      await expectLater(
          leaves.decide(seen, approve: true, actor: 'Owner'), throwsStateError);
    });

    test('approved leave counts in the month; working that day replaces it',
        () async {
      final (y, m, _) = StudioTime.parseKey(_today);
      await ask(0, approved: true);
      var s = await attendance.monthlySummary('e1', y, m);
      expect((s.leave, s.present), (1, 0));
      await attendance.mark(
          employeeId: 'e1',
          dateKey: _today,
          status: AttendanceStatus.present,
          actor: 'Owner');
      s = await attendance.monthlySummary('e1', y, m);
      expect((s.leave, s.present), (0, 1));
      expect((await only()).status, LeaveStatus.cancelled);
    });
  });

  test('two phones: a settled request is never overwritten by a stale one', () {
    final t1 = DateTime.utc(2027, 1, 1, 9), t2 = DateTime.utc(2027, 1, 1, 10);
    LeaveVersion v(LeaveStatus s, {DateTime? at, DateTime? cancel}) =>
        (status: s, requestedAt: at ?? t1, cancelRequestedAt: cancel);
    final approved = v(LeaveStatus.approved);
    expect(leaveCanReplace(null, v(LeaveStatus.pending)), isTrue);
    expect(leaveCanReplace(v(LeaveStatus.pending), approved), isTrue);
    expect(leaveCanReplace(v(LeaveStatus.withdrawn), approved), isFalse);
    expect(leaveCanReplace(approved, v(LeaveStatus.withdrawn)), isFalse);
    expect(leaveCanReplace(approved, v(LeaveStatus.declined)), isFalse);
    expect(leaveCanReplace(approved, v(LeaveStatus.pending, at: t2)), isFalse);
    expect(leaveCanReplace(v(LeaveStatus.declined), v(LeaveStatus.pending, at: t2)),
        isTrue);
    final asked = v(LeaveStatus.cancelPending, cancel: t2);
    expect(leaveCanReplace(approved, asked), isTrue);
    expect(leaveCanReplace(asked, approved), isFalse,
        reason: 'approved before the cancellation was seen');
    expect(leaveCanReplace(asked, v(LeaveStatus.approved, cancel: t2)), isTrue);
  });

  test('login time, leave and decisions travel between the two phones',
      () async {
    final cloud = FakeFirebaseFirestore();
    final brand = genericStudioBranding.copyWith(businessName: 'Studio');
    final dbs = <AppDatabase>[];
    addTearDown(() async {
      for (final d in dbs) {
        await d.close();
      }
    });
    (AppDatabase, FirestoreApi) phone(String uid) {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      dbs.add(db);
      return (
        db,
        FirestoreApi(CloudStore(db),
            database: cloud, uid: uid, email: '$uid@example.com')
      );
    }

    Future<void> connect(FirestoreApi api, Map<String, dynamic> user) async {
      await api.bindLocal(user, fresh: true, opening: true);
      await api.store.saveAccount(CloudAccount(
        serverUrl: firebaseEndpoint,
        email: api.email,
        studioId: user['studioId'],
        studioName: user['studioName'],
        ownerName: user['name'],
        employeeId: user['employeeId'],
        role: user['role'],
      ));
    }

    final (ownerDb, ownerApi) = phone('owner');
    final (staffDb, staffApi) = phone('staff');
    await connect(
        ownerApi,
        await ownerApi.googleRegister(
            idToken: '', studioName: 'Studio', profile: brand.toCloudJson()));
    await DriftEmployeeRepository(ownerDb).upsert(_rahul);
    Future<SyncResult> sync(AppDatabase db, FirestoreApi api, bool owner) =>
        SyncService(db: db, store: api.store, api: api, owner: owner)
            .sync(branding: brand);
    await sync(ownerDb, ownerApi, true);
    final code = (await ownerApi.post('/employees/e1/invite'))['code'];
    await connect(staffApi, await staffApi.join(idToken: '', code: code));
    await sync(staffDb, staffApi, false);

    Future<void> both() async {
      await sync(staffDb, staffApi, false);
      await sync(ownerDb, ownerApi, true);
      await sync(staffDb, staffApi, false);
    }

    final staffAttendance = DriftAttendanceRepository(staffDb);
    final ownerAttendance = DriftAttendanceRepository(ownerDb);
    final staffLeave = DriftLeaveRepository(staffDb);
    final ownerLeave = DriftLeaveRepository(ownerDb);

    final login =
        await staffAttendance.checkIn(employeeId: 'e1', actor: 'Staff: Rahul');
    await staffLeave.apply(
        employeeId: 'e1',
        dateKeys: [_day(2)],
        actor: 'Staff: Rahul',
        reason: 'Wedding');
    await both();
    final seen = (await ownerAttendance.recordsForDate(_today))['e1']!;
    expect(seen.checkInAt, login.checkInAt);
    expect(seen.receivedAt, isNotNull);
    expect((await staffAttendance.recordsForDate(_today))['e1']!.receivedAt,
        isNotNull);

    var request = (await ownerLeave.list()).single;
    expect((request.status, request.reason), (LeaveStatus.pending, 'Wedding'));
    await ownerLeave.decide(request, approve: true, actor: 'Owner');
    await sync(ownerDb, ownerApi, true);
    await both();
    final approved = (await staffLeave.list()).single;
    expect(approved.status, LeaveStatus.approved);

    await staffLeave.cancel(approved);
    await both();
    request = (await ownerLeave.list()).single;
    expect(request.status, LeaveStatus.cancelPending);
    await ownerLeave.decide(request, approve: true, actor: 'Owner');
    await sync(ownerDb, ownerApi, true);
    await both();
    expect((await staffLeave.list()).single.status, LeaveStatus.cancelled);

    // Withdrawn on one phone while the other, offline, approved it.
    await staffLeave.apply(
        employeeId: 'e1', dateKeys: [_day(9)], actor: 'Staff: Rahul');
    await both();
    await staffLeave.cancel((await staffLeave.list()).last);
    await ownerLeave.decide((await ownerLeave.list()).last,
        approve: true, actor: 'Owner');
    await both();
    expect((await ownerLeave.list()).last.status, LeaveStatus.withdrawn);
    expect((await staffLeave.list()).last.status, LeaveStatus.withdrawn);

    // The owner's correction reaches the staff phone and stays.
    await ownerAttendance.mark(
        employeeId: 'e1',
        dateKey: _today,
        status: AttendanceStatus.absent,
        actor: 'Owner');
    await sync(ownerDb, ownerApi, true);
    await both();
    for (final repo in [staffAttendance, ownerAttendance]) {
      expect((await repo.recordsForDate(_today))['e1']!.status,
          AttendanceStatus.absent);
    }

    // A day that never reached the server is not sent late, and does not
    // stop the rest of the sync.
    await staffAttendance.mark(
        employeeId: 'e1',
        dateKey: _day(-1),
        status: AttendanceStatus.present,
        actor: 'Staff: Rahul');
    final late = await sync(staffDb, staffApi, false);
    expect(late.problems, isEmpty);
    await sync(ownerDb, ownerApi, true);
    expect(await ownerAttendance.recordsForDate(_day(-1)), isEmpty);
  });

  group('attendance screen', () {
    Future<(AppDatabase, ProviderContainer)> pump(
      WidgetTester tester, {
      required bool owner,
      Size size = const Size(390, 844),
      double scale = 1,
      Future<void> Function(AppDatabase db)? before,
    }) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await DriftEmployeeRepository(db).upsert(_rahul);
      await before?.call(db);
      final container = ProviderContainer(overrides: [
        appDatabaseProvider.overrideWithValue(db),
        roleProvider
            .overrideWith((ref) => owner ? AppRole.owner : AppRole.staff),
        if (!owner)
          activeStaffProvider.overrideWith((ref) =>
              const ActiveUser(employeeId: 'e1', name: 'Rahul Nair')),
      ]);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(db.close);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeConfig.buildTheme(genericStudioBranding),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const Scaffold(body: AttendanceScreen()),
        ),
      ));
      await tester.pumpAndSettle();
      return (db, container);
    }

    testWidgets('staff: one tap marks present and shows the login time',
        (tester) async {
      final (db, _) = await pump(tester, owner: false);
      expect(find.text('Absent'), findsNothing);
      expect(find.text('Half day'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('check_in')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('check_in')), findsNothing);
      final title = tester
          .widget<Text>(find.byKey(const ValueKey('my_day_title')))
          .data!;
      expect(title, matches(RegExp(r'^\d{1,2}:\d\d [AP]M$')));
      expect(
          (await DriftAttendanceRepository(db).recordsForDate(_today))['e1']!
              .worked,
          isTrue);
    });

    testWidgets('staff apply, owner approves, staff ask to work instead',
        (tester) async {
      final (db, container) = await pump(tester, owner: false);
      final repo = DriftLeaveRepository(db);
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('apply_leave')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('leave_day_${_day(30)}')), findsOneWidget);
      expect(find.byKey(ValueKey('leave_day_${_day(31)}')), findsNothing);
      await tester.tap(find.byKey(ValueKey('leave_day_${_day(1)}')));
      await tester.tap(find.byKey(ValueKey('leave_day_${_day(2)}')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('send_leave')));
      expect(find.text('Send request · 2 days'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('send_leave')));
      await tester.pumpAndSettle();
      expect(find.text('Waiting'), findsNWidgets(2));

      container.read(roleProvider.notifier).state = AppRole.owner;
      await tester.pumpAndSettle();
      expect(find.text('Asks for leave'), findsOneWidget,
          reason: 'days asked for together are one decision');
      await tester.tap(find.byKey(ValueKey('leave_approve_e1_${_day(1)}')));
      await tester.pumpAndSettle();
      expect((await repo.list()).map((l) => l.status).toSet(),
          {LeaveStatus.approved});

      container.read(roleProvider.notifier).state = AppRole.staff;
      await tester.pumpAndSettle();
      final cancel = find.byKey(ValueKey('leave_cancel_${_day(1)}'));
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm_cancel_leave')));
      await tester.pumpAndSettle();
      expect((await repo.list()).first.status, LeaveStatus.cancelPending);

      container.read(roleProvider.notifier).state = AppRole.owner;
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('leave_approve_e1_${_day(1)}')));
      await tester.pumpAndSettle();
      expect((await repo.list()).map((l) => l.status),
          [LeaveStatus.cancelled, LeaveStatus.approved]);
    });

    testWidgets('only the owner can correct a day', (tester) async {
      final (db, container) = await pump(tester, owner: true);
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('person_e1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('correct_present')));
      await tester.pumpAndSettle();
      final record =
          (await DriftAttendanceRepository(db).recordsForDate(_day(-1)))['e1']!;
      expect(record.status, AttendanceStatus.present);
      expect(record.checkInAt, isNull, reason: 'no invented login time');
      expect(find.text('Added by the owner'), findsOneWidget);

      container.read(roleProvider.notifier).state = AppRole.staff;
      await tester.tap(find.text('Month'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('month_day_$_today')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('correct_present')), findsNothing);
    });

    for (final owner in [true, false]) {
      testWidgets(
          '${owner ? 'owner' : 'staff'} tabs fit a small phone with large text',
          (tester) async {
        await pump(tester,
            owner: owner,
            size: const Size(320, 640),
            scale: 1.3, before: (db) async {
          final repo = DriftLeaveRepository(db);
          await repo.apply(
              employeeId: 'e1',
              dateKeys: [_day(1), _day(2), _day(4)],
              actor: 'S',
              reason: 'Family function in another town');
          await repo.decide((await repo.list()).first,
              approve: true, actor: 'Owner');
          await repo.cancel((await repo.list()).first);
        });
        for (final tab in ['Leave', 'Month', 'Today']) {
          await tester.tap(find.text(tab).first);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: tab);
          if (tab == 'Leave') {
            await tester.tap(find.byKey(const ValueKey('apply_leave')));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'sheet');
            tester.state<NavigatorState>(find.byType(Navigator).first).pop();
            await tester.pumpAndSettle();
          }
        }
      });
    }
  });
}
