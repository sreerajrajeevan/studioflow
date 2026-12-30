import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/data/monthly_pay.dart';

void main() {
  late FakeFirebaseFirestore db;
  late MonthlyPayRepository owner, staff;
  final period = payPeriod();
  Future<MonthlyBalance> balance() async => MonthlyBalance.fromJson(
    (await db.doc('studios/s/salaryBalances/e_$period').get()).data()!);
  setUp(() async {
    db = FakeFirebaseFirestore();
    await db.doc('studios/s').set({'profile': {'advancePolicy': {
      'staffCanRequest': true, 'approval': 'ownerApproves', 'limitPercent': 50, 'dailyLimitMinor': 0}}});
    await db.doc('studios/s/employees/e').set({'name':'Arun','active':true,'salaryType':'MONTHLY','salaryMinor':3000000});
    owner = MonthlyPayRepository(db:db,studioId:'s',uid:'s',owner:true,employeeId:'');
    staff = MonthlyPayRepository(db:db,studioId:'s',uid:'staff',owner:false,employeeId:'e');
  });
  test('monthly salary is agreed pay, independent of attendance', () async {
    await owner.record(employeeId:'e',period:period,type:'bonus',amount:100000,reason:'Extra evening shift',id:'bonus');
    expect((await balance()).base,3000000);
    expect((await balance()).balance,3100000);
  });
  test('pending advance reserves allowance; paying deducts once', () async {
    await staff.record(employeeId:'e',period:period,type:'advance',amount:50000,reason:'Personal expense',id:'advance');
    expect((await balance()).balance,3000000);
    expect((await balance()).pending,50000);
    final request=PayEntry('advance',(await db.doc('studios/s/salaryEvents/advance').get()).data()!);
    await owner.record(employeeId:'e',period:period,type:'advance',amount:50000,reason:request.reason,decision:request);
    expect((await balance()).balance,2950000);
    expect((await balance()).pending,0);
    await expectLater(owner.record(employeeId:'e',period:period,type:'advance',amount:50000,reason:request.reason,decision:request),throwsStateError);
    expect((await balance()).advances,50000);
  });
  test('auto approval deducts and leaves an activity entry', () async {
    await db.doc('studios/s').set({'profile':{'advancePolicy':{'staffCanRequest':true,'approval':'automatic','limitPercent':100,'dailyLimitMinor':100000}}});
    await staff.record(employeeId:'e',period:period,type:'advance',amount:75000,reason:'Money received',id:'auto');
    final entry=(await db.doc('studios/s/salaryEvents/auto').get()).data()!;
    expect(entry['automatic'],true);expect(entry['status'],'APPROVED');
    expect((await balance()).balance,2925000);
    await expectLater(staff.record(employeeId:'e',period:period,type:'advance',amount:50000,reason:'Over daily cap',id:'too-much'),throwsStateError);
  });
  test('overtime increases salary only after owner approval', () async {
    await staff.record(employeeId:'e',period:period,type:'overtime',amount:100000,reason:'Worked two late shifts',id:'ot');
    expect((await balance()).bonus,0);
    final request=PayEntry('ot',(await db.doc('studios/s/salaryEvents/ot').get()).data()!);
    await owner.record(employeeId:'e',period:period,type:'overtime',amount:100000,reason:request.reason,decision:request);
    expect((await balance()).balance,3100000);
  });
  test('declining releases a pending reservation without deducting pay', () async {
    await staff.record(employeeId:'e',period:period,type:'advance',amount:80000,reason:'Request',id:'a');
    final request=PayEntry('a',(await db.doc('studios/s/salaryEvents/a').get()).data()!);
    await owner.record(employeeId:'e',period:period,type:'advance',amount:80000,reason:request.reason,decision:request,approve:false);
    expect((await balance()).pending,0);expect((await balance()).advances,0);expect((await balance()).today,0);
  });
  test('payments are idempotent, limited by balance and separate from bonuses', () async {
    await owner.record(employeeId:'e',period:period,type:'deduction',amount:20000,reason:'Agreed deduction',id:'d');
    for(var i=0;i<2;i++) {
      await owner.record(employeeId:'e',period:period,type:'payment',amount:1000000,reason:'First payment',id:'paid');
    }
    expect((await balance()).paid,1000000);expect((await balance()).balance,1980000);
    await expectLater(owner.record(employeeId:'e',period:period,type:'payment',amount:2000000,reason:'Too much',id:'excess'),throwsStateError);
    await owner.record(employeeId:'e',period:period,type:'bonus',amount:50000,reason:'Overtime',id:'b');
    expect((await balance()).balance,2030000);
  });
  test('staff cannot change another employee, add bonuses or backdate requests', () async {
    await expectLater(staff.record(employeeId:'other',period:period,type:'advance',amount:100,reason:'x'),throwsStateError);
    await expectLater(staff.record(employeeId:'e',period:period,type:'bonus',amount:100,reason:'x'),throwsStateError);
    await expectLater(staff.record(employeeId:'e',period:shiftPayPeriod(period,-1),type:'overtime',amount:100,reason:'x'),throwsStateError);
  });
}
