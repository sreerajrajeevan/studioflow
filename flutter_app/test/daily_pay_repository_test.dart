import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/core/daily_pay_engine.dart';
import 'package:studioflow/data/daily_pay.dart';

void main() {
  late FakeFirebaseFirestore db;
  late DailyPayRepository repo;
  final at = DateTime.now().toUtc();
  final fields = payDateFields(at);
  final date = fields['payDate'] as String, period = fields['payPeriod'] as int;
  setUp(() async {
    db = FakeFirebaseFirestore();
    repo = DailyPayRepository(db, 's');
    await repo.saveSetup('e', 'senior', true);
  });
  Future<void> attendance(String status) async {
    final id = 'att_${date}_e';
    await repo.studio.collection('records').doc(id).set({
      'kind': 'attendance',
      'employeeId': 'e',
      'status': status,
      ...fields,
    });
    await repo.reconcile(id);
  }

  Future<void> bill(
    String id,
    int sales, {
    Map<String, dynamic>? grooming,
  }) async {
    await repo.studio.collection('records').doc('bill_$id').set({
      'id': id,
      'kind': 'bills',
      'employeeId': 'e',
      'status': 'FINALIZED',
      'subtotalMinor': sales,
      'discountMinor': 0,
      'grooming': grooming,
      ...fields,
    });
    await repo.reconcile('bill_$id');
  }

  Future<Map<String, dynamic>> balance() async =>
      (await repo.studio.collection('salaryBalances').doc('e_$period').get())
          .data()!;
  test('daily totals use combined own sales; retry and refresh do not double credit', () async {
    await attendance('PRESENT');
    await bill('a', 200000);
    await bill('b', 200000);
    expect((await balance())['base'], 134500);
    await repo.reconcile('bill_a');
    await repo.refreshMonth('e', period);
    expect((await balance())['base'], 134500);
    await repo.studio.collection('records').doc('bill_a').update({
      'status': 'VOIDED',
    });
    await repo.reconcile('bill_a');
    await repo.reconcile('bill_a');
    expect((await balance())['base'], 105000);
  });
  test('grooming is excluded from targets, credited separately and retains its rates', () async {
    await attendance('PRESENT');
    await bill('regular', 399900);
    final quote = groomingEarnings(
      DailyPayProfile.senior,
      const GroomingRates(),
      packagePrice: 350000,
      kmHundredths: 125,
      halfHours: 2,
    );
    await bill('groom', 350000, grooming: quote.toJson());
    var b = await balance();
    expect(b['base'], 165313);
    expect(b['incentive'], 0);
    expect(b['grooming'], 50000);
    expect(b['travel'], 313);
    expect(b['extraTime'], 10000);
    await repo.saveRates(const GroomingRates(perKm: 500, perHalfHour: 10000));
    await repo.refreshMonth('e', period);
    expect((await balance())['base'], 165313);
    await repo.studio.collection('records').doc('bill_groom').update({
      'status': 'VOIDED',
    });
    await repo.reconcile('bill_groom');
    b = await balance();
    expect(b['base'], 105000);
    expect(b['grooming'], 0);
    expect(b['travel'], 0);
    expect(b['extraTime'], 0);
  });
  test(
    'attendance edits recalculate wage/incentive while preserving paid money',
    () async {
      await repo.studio.collection('salaryBalances').doc('e_$period').set({
        'employeeId': 'e',
        'period': period,
        'base': 3000000,
        'bonus': 5000,
        'deductions': 1000,
        'advances': 20000,
        'paid': 30000,
        'pending': 10000,
        'day': 0,
        'today': 0,
        'revision': 4,
      });
      await attendance('PRESENT');
      await bill('a', 400000);
      await attendance('HALF_DAY');
      var b = await balance();
      expect(b['base'], 82000);
      expect(b['previousBase'], 3000000);
      expect(b['paid'], 30000);
      expect(b['advances'], 20000);
      expect(b['bonus'], 5000);
      expect(b['pending'], 10000);
      await attendance('ABSENT');
      b = await balance();
      expect(b['base'], 0);
      expect(b['paid'], 30000);
    },
  );
  test('grade change preserves an already calculated day', () async {
    await attendance('PRESENT');
    await bill('a', 700000);
    await repo.saveSetup('e', 'junior', false);
    await bill('b', 100000);
    final b = await balance();
    expect(b['base'], 197000);
    expect(
      (await repo.setups.doc('e').get()).data()!['groomingEnabled'],
      false,
    );
  });
  test(
    'unassigned or historical records never overwrite earlier payroll',
    () async {
      await repo.studio.collection('records').doc('bill_old').set({
        'kind': 'bills',
        'employeeId': 'e',
        'status': 'FINALIZED',
        'subtotalMinor': 900000,
        'discountMinor': 0,
      });
      await repo.reconcile('bill_old');
      expect(
        (await repo.studio.collection('salaryBalances').get()).docs,
        isEmpty,
      );
      await repo.studio.collection('records').doc('bill_other').set({
        'kind': 'bills',
        'employeeId': 'other',
        'status': 'FINALIZED',
        'subtotalMinor': 400000,
        'discountMinor': 0,
        ...fields,
      });
      await repo.reconcile('bill_other');
      expect(
        (await repo.studio.collection('salaryBalances').get()).docs,
        isEmpty,
      );
    },
  );
}
