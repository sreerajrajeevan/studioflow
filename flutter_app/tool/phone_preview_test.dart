import 'dart:io';
import 'dart:ui' as ui;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:studioflow/data/monthly_pay.dart';
import 'package:studioflow/data/daily_pay.dart';
import 'package:studioflow/core/daily_pay_engine.dart';
import 'package:studioflow/branding/advance_policy.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/router.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/core/studio_time.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/leave_repository.dart';
import 'package:studioflow/data/people_repository.dart';
import 'package:studioflow/domain/models.dart';
import 'package:studioflow/data/providers.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/main.dart';

/// A believable team: logins today and last month, leave at every stage.
Future<void> _seedAttendance(AppDatabase db, List<Employee> people,
    {required bool loggedIn}) async {
  final attendance = DriftAttendanceRepository(db);
  final leave = DriftLeaveRepository(db);
  final today = StudioTime.todayKey();
  String day(int n) => StudioTime.addDays(today, n);
  final me = people.first.id;
  for (var n = 1; n <= 45; n++) {
    if (StudioTime.dateOf(day(-n)).weekday == DateTime.tuesday) continue;
    await attendance.mark(employeeId: me, dateKey: day(-n), actor: 'Owner',
        status: n % 17 == 0 ? AttendanceStatus.leave
            : n % 11 == 0 ? AttendanceStatus.halfDay : AttendanceStatus.present);
  }
  await leave.apply(employeeId: me, dateKeys: [day(3)], actor: 'Staff', reason: 'Family function');
  await leave.apply(employeeId: me, dateKeys: [day(8)], actor: 'Staff');
  await leave.decide((await leave.list()).last, approve: true, actor: 'Owner');
  if (people.length > 1) {
    await leave.apply(employeeId: people[1].id, dateKeys: [day(6)], actor: 'Staff');
    final asked = (await leave.list(employeeId: people[1].id)).single;
    await leave.decide(asked, approve: true, actor: 'Owner');
    await leave.cancel((await leave.list(employeeId: people[1].id)).single);
  }
  if (people.length > 2) {
    await leave.apply(employeeId: people[2].id, dateKeys: [today], actor: 'Owner', approved: true);
  }
  for (final (i, e) in people.indexed) {
    if (i == 2 || i == 3 || (i == 0 && !loggedIn)) continue;
    await attendance.checkIn(employeeId: e.id, actor: 'Staff');
    final (y, m, d) = StudioTime.parseKey(today);
    await (db.update(db.attendanceRecords)
          ..where((t) => t.employeeId.equals(e.id) & t.dateKey.equals(today)))
        .write(AttendanceRecordsCompanion(checkInAt: Value(DateTime(y, m, d, 9, 42 + i * 7))));
  }
}

void main() {
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root == null) return;
    for (final entry in {'Roboto': 'Roboto-Regular.ttf',
        'MaterialIcons': 'MaterialIcons-Regular.otf'}.entries) {
      final bytes = await File('$root/bin/cache/artifacts/material_fonts/${entry.value}').readAsBytes();
      await (FontLoader(entry.key)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  for (final entry in <(String, String, bool)>[
    ('01_home_light', '/home', false),
    ('02_attendance', '/attendance', false),
    ('03_team', '/employees', false),
    ('04_services', '/services', false),
    ('05_salary', '/salary', false),
    ('06_settings', '/settings', false),
    ('07_more', '/home', false),
    ('08_home_dark', '/home', true),
    ('09_salary_requests', '/advances', false),
    ('10_my_salary', '/my-pay', false),
    ('11_salary_activity', '/salary/activity', false),
    ('12_grooming', '/grooming', false),
    ('13_pay_settings', '/salary', false),
    ('14_pay_detail', '/salary', false),
    ('15_my_attendance', '/attendance', false),
    ('16_my_attendance_in', '/attendance', false),
    ('17_my_leave', '/attendance', false),
    ('18_apply_leave', '/attendance', false),
    ('19_leave_requests', '/attendance', false),
    ('20_attendance_month', '/attendance', false),
    ('21_attendance_dark', '/attendance', true),
  ]) {
    testWidgets('phone preview ${entry.$1}', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await seedSampleDataIfEmpty(db);
      final people=await DriftEmployeeRepository(db).listActive();
      final cloud=FakeFirebaseFirestore();
      await cloud.doc('studios/demo').set({'profile':{'advancePolicy':const AdvancePolicy().toJson()}});
      for(final person in people){await cloud.doc('studios/demo/employees/${person.id}').set({'name':person.name,'active':true,'salaryType':'MONTHLY','salaryMinor':person.monthlySalaryPaise});}
      final owner=MonthlyPayRepository(db:cloud,studioId:'demo',uid:'demo',owner:true,employeeId:'');
      final staff=MonthlyPayRepository(db:cloud,studioId:'demo',uid:'team',owner:false,employeeId:people.first.id);
      final daily=DailyPayRepository(cloud,'demo');
      final fields=payDateFields(DateTime.now());
      for(var i=0;i<people.length;i++){
        final e=people[i],grade=DailyPayProfile.profiles[i%3];
        await daily.saveSetup(e.id,grade.id,defaultGroomingEnabled(grade));
        final attendance='att_${fields['payDate']}_${e.id}';
        await cloud.doc('studios/demo/records/$attendance').set({'kind':'attendance','employeeId':e.id,'status':'PRESENT',...fields});
        await daily.reconcile(attendance);
        final bill='bill_demo_${e.id}';
        await cloud.doc('studios/demo/records/$bill').set({'kind':'bills','id':'demo_${e.id}','employeeId':e.id,'status':'FINALIZED','subtotalMinor':800000,'discountMinor':0,...fields});
        await daily.reconcile(bill);
      }
      final quote=groomingEarnings(DailyPayProfile.superSenior,const GroomingRates(),packagePrice:350000,kmHundredths:125,halfHours:2);
      await cloud.doc('studios/demo/records/bill_demo_groom').set({'kind':'bills','id':'demo_groom','employeeId':people.first.id,'status':'FINALIZED',
        'subtotalMinor':350000,'discountMinor':0,'grooming':quote.toJson(),...fields});
      await daily.reconcile('bill_demo_groom');
      await owner.record(employeeId:people.first.id,period:payPeriod(),type:'bonus',amount:100000,reason:'Extra evening shifts');
      await owner.record(employeeId:people.first.id,period:payPeriod(),type:'advance',amount:50000,reason:'Cash advance paid');
      await owner.record(employeeId:people.first.id,period:payPeriod(),type:'payment',amount:100000,reason:'First salary payment');
      await staff.record(employeeId:people.first.id,period:payPeriod(),type:'overtime',amount:50000,reason:'Stayed two hours after closing');
      await staff.record(employeeId:people.first.id,period:payPeriod(),type:'advance',amount:20000,reason:'Personal expense');
      final isStaff=entry.$1.contains('_my_') || entry.$1=='18_apply_leave';
      await _seedAttendance(db, people, loggedIn: entry.$1!='15_my_attendance');
      final container = ProviderContainer(overrides: [
        monthlyPayRepositoryProvider.overrideWithValue(isStaff?staff:owner),
        roleProvider.overrideWith((ref)=>isStaff?AppRole.staff:AppRole.owner),
        if(isStaff) activeStaffProvider.overrideWith((ref)=>ActiveUser(employeeId:people.first.id,name:people.first.name)),
        appDatabaseProvider.overrideWithValue(db),
        brandingProvider.overrideWith((ref) => dpoiseDemoBranding.copyWith(dark: entry.$3)),
        setupRequiredProvider.overrideWith((ref) => false),
      ]);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(UncontrolledProviderScope(
          container: container, child: const StudioFlowApp()));
      await tester.pumpAndSettle();
      container.read(routerProvider).go(entry.$2);
      await tester.pumpAndSettle();
      if(entry.$1=='12_grooming'){
        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text(people.first.name).last);
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField,'Customer name'),'Anjali');
        await tester.enterText(find.widgetWithText(TextField,'Customer phone'),'9876543210');
        await tester.enterText(find.widgetWithText(TextField,'Travel · total kilometres'),'12');
        await tester.pumpAndSettle();
      }
      if(entry.$1=='13_pay_settings'){
        await tester.ensureVisible(find.text('Super Senior · Pay settings').first);
        await tester.tap(find.text('Super Senior · Pay settings').first);
        await tester.pumpAndSettle();
      }
      if(entry.$1=='14_pay_detail'){
        await tester.ensureVisible(find.text('View salary').first);
        await tester.tap(find.text('View salary').first);
        await tester.pumpAndSettle();
      }
      if (const ['17_my_leave', '18_apply_leave', '19_leave_requests'].contains(entry.$1)) {
        await tester.tap(find.text('Leave').first);
        await tester.pumpAndSettle();
      }
      if (entry.$1 == '18_apply_leave') {
        await tester.tap(find.byKey(const ValueKey('apply_leave')));
        await tester.pumpAndSettle();
        for (final n in [12, 13]) {
          await tester.tap(find.byKey(ValueKey('leave_day_${StudioTime.addDays(StudioTime.todayKey(), n)}')));
        }
        await tester.pumpAndSettle();
      }
      if (entry.$1 == '20_attendance_month') {
        await tester.tap(find.text('Month'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Previous month'));
        await tester.pumpAndSettle();
      }
      if (entry.$1 == '07_more') {
        await tester.tap(find.byIcon(Icons.more_horiz));
        await tester.pumpAndSettle();
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('../../docs/phone-previews/${entry.$1}.png'));
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await db.close();
    });
  }
  testWidgets('phone redesign overview', (tester) async {
    tester.view.physicalSize = const Size(1170, 1880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const screens = <(String, String)>[
      ('Home', '01_home_light'), ('Attendance', '02_attendance'),
      ('Team', '03_team'), ('Services', '04_services'),
      ('Salary', '05_salary'), ('Settings', '06_settings'),
    ];
    final images = <ui.Image>[];
    await tester.runAsync(() async {
      for (final screen in screens) {
        final bytes = await File('../docs/phone-previews/${screen.$2}.png').readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        images.add((await codec.getNextFrame()).image);
        codec.dispose();
      }
    });
    await tester.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Roboto', brightness: Brightness.light),
      home: Scaffold(backgroundColor: const Color(0xffe9ebed),
        body: Padding(padding: const EdgeInsets.all(32), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('StudioFlow · Simple phone UI',
                style: TextStyle(fontSize: 34, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text('Actual app screens · Light theme · Demo records',
                style: TextStyle(fontSize: 18, color: Color(0xff5d6472))),
            const SizedBox(height: 28),
            Expanded(child: GridView.count(crossAxisCount: 3,
              crossAxisSpacing: 20, mainAxisSpacing: 24, childAspectRatio: 390 / 900,
              children: [for (var i = 0; i < screens.length; i++) Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(screens[i].$1, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 10),
                  Expanded(child: RawImage(image: images[i], fit: BoxFit.contain)),
                ],
              )],
            )),
          ],
        )),
      )));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../docs/phone-previews/00_overview.png'));
  });

}
