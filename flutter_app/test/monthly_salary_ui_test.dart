import 'package:drift/native.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/monthly_pay.dart';
import 'package:studioflow/data/providers.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/features/payroll/monthly_salary_screen.dart';
import 'package:studioflow/features/home/home_screen.dart';

void main() {
  Future<(ProviderContainer,FakeFirebaseFirestore)> open(WidgetTester tester,{bool staff=false}) async {
    final local=AppDatabase.forTesting(NativeDatabase.memory());
    await seedSampleDataIfEmpty(local);
    final people=await DriftEmployeeRepository(local).listActive();
    final db=FakeFirebaseFirestore();
    await db.doc('studios/s').set({'profile':{'advancePolicy':{'staffCanRequest':true,'approval':'ownerApproves','limitPercent':50,'dailyLimitMinor':0}}});
    for(final e in people){await db.doc('studios/s/employees/${e.id}').set({'name':e.name,'salaryType':'MONTHLY','salaryMinor':e.monthlySalaryPaise,'active':true});}
    final repo=MonthlyPayRepository(db:db,studioId:'s',uid:staff?'staff':'s',owner:!staff,employeeId:staff?people.first.id:'');
    final container=ProviderContainer(overrides:[appDatabaseProvider.overrideWithValue(local),monthlyPayRepositoryProvider.overrideWithValue(repo),
      roleProvider.overrideWith((ref)=>staff?AppRole.staff:AppRole.owner)]);
    await container.read(employeesAdminProvider.notifier).refresh();
    addTearDown(() async{container.dispose();await local.close();});
    tester.view.physicalSize=const Size(320,720);tester.view.devicePixelRatio=1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(UncontrolledProviderScope(container:container,child:MaterialApp(
      builder:(context,child)=>MediaQuery(data:MediaQuery.of(context).copyWith(textScaler:TextScaler.linear(1.3)),child:child!),
      home:Scaffold(body:MonthlySalaryScreen(staff:staff)))));
    await tester.pumpAndSettle();
    return (container,db);
  }
  testWidgets('simple monthly salary fits a small phone and keeps attendance out of the amount', (tester) async {
    await open(tester);
    expect(find.text('Monthly salary'),findsWidgets);
    expect(find.text('Salary balance'),findsWidgets);
    expect(find.text('Review rules'),findsNothing);
    await tester.ensureVisible(find.text('View salary').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('View salary').first);
    await tester.pumpAndSettle();
    expect(find.text('Add bonus / overtime'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('employee overtime form requires reason and sends a pending request', (tester) async {
    final (_,db)=await open(tester,staff:true);
    await tester.ensureVisible(find.text('Request overtime pay'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Request overtime pay'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField,'Amount'),'500');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter an amount and a reason.'),findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField,'Reason / payment note (required)'),'Two late shifts');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final entries=await db.collection('studios/s/salaryEvents').get();
    expect(entries.docs.single.data()['status'],'PENDING');
    expect(entries.docs.single.data()['reason'],'Two late shifts');
    final balances=await db.collection('studios/s/salaryBalances').get();
    expect(balances.docs.single.data()['bonus'],0);
    expect(tester.takeException(),isNull);
  });
  testWidgets('owner can choose Junior with grooming off and turn it on', (tester) async {
    final (container,db)=await open(tester);
    await tester.ensureVisible(find.text('Set daily pay grade').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set daily pay grade').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Junior').last);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile,'Allow grooming bills')).value,false);
    await tester.ensureVisible(find.text('Save daily pay'));
    await tester.tap(find.text('Save daily pay'));
    await tester.pumpAndSettle();
    final saved=await db.collection('studios/s/paySetups').get();
    expect(saved.docs.single.data()['grade'],'junior');
    expect(saved.docs.single.data()['groomingEnabled'],false);
    final person=saved.docs.single.id;
    await container.read(dailyPayRepositoryProvider)!.saveSetup(person,'junior',true);
    expect((await db.doc('studios/s/paySetups/$person').get()).data()!['groomingEnabled'],true);
    final b=(await db.doc('studios/s/salaryBalances/${person}_${payPeriod()}').get()).data()!;
    expect(b['mode'],'DAILY');expect(b['base'],0);
    expect(tester.takeException(),isNull);
  });

  testWidgets('staff sees the grooming entry only when the owner enables it', (tester) async {
    final (container,db)=await open(tester,staff:true);
    final employee=container.read(monthlyPayRepositoryProvider)!.employeeId;
    final setup=db.doc('studios/s/paySetups/$employee');
    await setup.set({'employeeId':employee,'grade':'junior','groomingEnabled':false,'fromDay':payDay()});
    await tester.pumpWidget(UncontrolledProviderScope(container:container,child:const MaterialApp(home:Scaffold(body:HomeScreen())))));
    await tester.pumpAndSettle();
    expect(find.text('Grooming bill'),findsNothing);
    await setup.update({'groomingEnabled':true});
    await tester.pumpAndSettle();
    expect(find.text('Grooming bill'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

}
