import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/daily_pay_engine.dart';

Map<String, dynamic> payDateFields(DateTime at) {
  final utc = at.toUtc();
  final local = utc.add(const Duration(minutes: 330));
  final date =
      '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  return {
    'payAt': Timestamp.fromDate(utc),
    'payDay': (utc.millisecondsSinceEpoch + 19800000) ~/ 86400000,
    'payPeriod': local.year * 100 + local.month,
    'payDate': date,
  };
}

DailyPayProfile payProfile(String id) =>
    DailyPayProfile.profiles.firstWhere((p) => p.id == id);

/// A source-linked contribution is applied exactly once. Both the daily
/// calculation and monthly balance change in the same server transaction.
/// Repeating an interrupted bill upload repairs its salary contribution.
class DailyPayRepository {
  DailyPayRepository(this.db, this.studioId);
  final FirebaseFirestore db;
  final String studioId;
  DocumentReference<Map<String, dynamic>> get studio =>
      db.collection('studios').doc(studioId);
  CollectionReference<Map<String, dynamic>> get setups =>
      studio.collection('paySetups');
  CollectionReference<Map<String, dynamic>> get days =>
      studio.collection('payDays');
  Stream<Map<String, Map<String, dynamic>>> watchSetups({String? employeeId}) {
    if (employeeId != null)
      return setups
          .doc(employeeId)
          .snapshots()
          .map((d) => d.exists ? {d.id: d.data()!} : {});
    return setups.snapshots().map(
      (s) => {for (final d in s.docs) d.id: d.data()},
    );
  }

  Stream<List<Map<String, dynamic>>> watchDays(
    int period, {
    String? employeeId,
  }) {
    Query<Map<String, dynamic>> q = days.where('period', isEqualTo: period);
    if (employeeId != null) q = q.where('employeeId', isEqualTo: employeeId);
    return q.snapshots().map(
      (s) =>
          s.docs.map((d) => d.data()).toList()
            ..sort((a, b) => (b['day'] as int).compareTo(a['day'] as int)),
    );
  }

  Stream<GroomingRates> watchRates() => studio
      .collection('paySettings')
      .doc('grooming')
      .snapshots()
      .map((d) => GroomingRates.fromJson(d.data()));
  Future<void> saveSetup(
    String employeeId,
    String grade,
    bool groomingEnabled,
  ) async {
    payProfile(grade).validate();
    final ref = setups.doc(employeeId);
    await db.runTransaction((tx) async {
      final old = (await tx.get(ref)).data();
      tx.set(ref, {
        'employeeId': employeeId,
        'grade': grade,
        'groomingEnabled': groomingEnabled,
        'fromDay': old?['fromDay'] ?? payDateFields(DateTime.now())['payDay'],
        'updated': FieldValue.serverTimestamp(),
      });
    });
    final period = payDateFields(DateTime.now())['payPeriod'] as int;
    await activate(employeeId, period);
  }

  Future<void> activate(String employeeId, int period) async {
    final ref = studio
        .collection('salaryBalances')
        .doc('${employeeId}_$period');
    await db.runTransaction((tx) async {
      final setup = (await tx.get(setups.doc(employeeId))).data();
      final saved = (await tx.get(ref)).data();
      if (setup == null || saved?['mode'] == 'DAILY') return;
      tx.set(ref, {
        'employeeId': employeeId,
        'period': period,
        'bonus': 0,
        'deductions': 0,
        'advances': 0,
        'paid': 0,
        'pending': 0,
        'day': 0,
        'today': 0,
        if (saved != null) ...saved,
        'mode': 'DAILY',
        'previousBase': saved?['base'] ?? 0,
        'base': 0,
        for (final key in [
          'wage',
          'incentive',
          'grooming',
          'travel',
          'extraTime',
        ])
          key: 0,
        'revision': (saved?['revision'] as int? ?? 0) + 1,
        'updated': FieldValue.serverTimestamp(),
      });
    });
  }

  Future<void> saveRates(GroomingRates rates) async {
    if (rates.perKm < 0 ||
        rates.perHalfHour < 0 ||
        rates.perKm > 100000 ||
        rates.perHalfHour > 10000000)
      throw StateError('Enter valid reimbursement rates.');
    await studio.collection('paySettings').doc('grooming').set({
      ...rates.toJson(),
      'updated': FieldValue.serverTimestamp(),
    });
  }

  Future<void> reconcile(String recordId) async {
    final sourceRef = studio.collection('records').doc(recordId);
    await db
        .runTransaction((tx) async {
          final source = (await tx.get(sourceRef)).data();
          if (source == null ||
              !['bills', 'attendance'].contains(source['kind']) ||
              source['payDay'] == null)
            return;
          final employeeId = source['employeeId'] as String;
          final setup = (await tx.get(setups.doc(employeeId))).data();
          if (setup == null ||
              (source['payDay'] as int) < (setup['fromDay'] as int))
            return;
          final date = source['payDate'] as String;
          final period = source['payPeriod'] as int;
          final dayRef = days.doc('${employeeId}_$date');
          final before = (await tx.get(dayRef)).data();
          final attendanceRef = studio
              .collection('records')
              .doc('att_${date}_$employeeId');
          final attendance = source['kind'] == 'attendance'
              ? source
              : (await tx.get(attendanceRef)).data();
          final balanceRef = studio
              .collection('salaryBalances')
              .doc('${employeeId}_$period');
          final balance = (await tx.get(balanceRef)).data();
          final claimRef = studio.collection('payContributions').doc(recordId);
          final oldClaim = source['kind'] == 'bills'
              ? (await tx.get(claimRef)).data()
              : null;
          final isBill = source['kind'] == 'bills';
          final active = source['status'] == 'FINALIZED';
          if (isBill && oldClaim != null && oldClaim['active'] == active)
            return;
          final grooming = (source['grooming'] as Map?)
              ?.cast<String, dynamic>();
          final sales = isBill && grooming == null
              ? (source['subtotalMinor'] as int) -
                    (source['discountMinor'] as int)
              : 0;
          final claim = <String, dynamic>{
            'employeeId': employeeId,
            'period': period,
            'date': date,
            'day': source['payDay'],
            'dayId': dayRef.id,
            'source': recordId,
            'active': active,
            'sales': sales,
            'grooming': grooming?['fee'] ?? 0,
            'travel': grooming?['travel'] ?? 0,
            'extraTime': grooming?['extraTime'] ?? 0,
            'updated': FieldValue.serverTimestamp(),
          };
          int delta(String key) => isBill
              ? ((active ? claim[key] as int : 0) -
                    (oldClaim?['active'] == true ? oldClaim![key] as int : 0))
              : 0;
          final grade = before?['grade'] as String? ?? setup['grade'] as String;
          final daySales = (before?['sales'] as int? ?? 0) + delta('sales');
          final units = attendancePayUnits(attendance?['status'] as String?);
          final pay = dailyEarnings(
            payProfile(grade),
            daySales,
            attendanceUnits: units,
          );
          final updated = <String, dynamic>{
            'employeeId': employeeId,
            'period': period,
            'date': date,
            'day': source['payDay'],
            'grade': grade,
            'units': units,
            'sales': daySales,
            'wage': pay.wage,
            'incentive': pay.incentive,
            for (final key in ['grooming', 'travel', 'extraTime'])
              key: (before?[key] as int? ?? 0) + delta(key),
            'revision': (before?['revision'] as int? ?? 0) + 1,
            'lastSource': recordId,
            'operation': isBill ? 'bill' : 'attendance',
            'updated': FieldValue.serverTimestamp(),
          };
          updated['total'] =
              pay.total +
              (updated['grooming'] as int) +
              (updated['travel'] as int) +
              (updated['extraTime'] as int);
          if (!isBill && before != null && before['units'] == units) return;
          final wasDaily = balance?['mode'] == 'DAILY';
          final monthly = <String, dynamic>{
            'employeeId': employeeId,
            'period': period,
            'bonus': 0,
            'deductions': 0,
            'advances': 0,
            'paid': 0,
            'pending': 0,
            'day': 0,
            'today': 0,
            if (balance != null) ...balance,
            'mode': 'DAILY',
            'previousBase':
                balance?['previousBase'] ??
                (wasDaily ? 0 : balance?['base'] ?? 0),
            'base':
                (wasDaily ? balance!['base'] as int : 0) +
                (updated['total'] as int) -
                (before?['total'] as int? ?? 0),
            for (final key in [
              'wage',
              'incentive',
              'grooming',
              'travel',
              'extraTime',
            ])
              key:
                  (wasDaily ? (balance?[key] as int? ?? 0) : 0) +
                  (updated[key] as int) -
                  (before?[key] as int? ?? 0),
            'revision': (balance?['revision'] as int? ?? 0) + 1,
            'lastDay': dayRef.id,
            'updated': FieldValue.serverTimestamp(),
          };
          if (isBill) tx.set(claimRef, claim);
          tx.set(dayRef, updated);
          tx.set(balanceRef, monthly);
        })
        .timeout(const Duration(seconds: 30));
  }

  /// Recovery is bounded to this employee's selected month. Existing bill
  /// records without payroll date metadata remain in Earlier payroll records.
  Future<void> refreshMonth(String employeeId, int period) async {
    final source = await studio
        .collection('records')
        .where('employeeId', isEqualTo: employeeId)
        .where('payPeriod', isEqualTo: period)
        .get(const GetOptions(source: Source.server));
    for (final d in source.docs) {
      await reconcile(d.id);
    }
  }
}
