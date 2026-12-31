import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../branding/advance_policy.dart';
import '../app/state.dart';
import '../core/money.dart' show newDraftId;
import '../core/daily_pay_engine.dart';
import 'cloud/cloud_store.dart';
import 'cloud/firestore_api.dart';
import 'providers.dart';
import 'daily_pay.dart';
import '../domain/models.dart';
import 'cloud/sync_controller.dart';

/// Shared monthly balances. Salary changes are explicit ledger entries;
/// attendance never silently reduces a monthly salary. All writes need a
/// server transaction, so two phones cannot spend the same balance offline.
class MonthlyBalance {
  const MonthlyBalance({
    required this.employeeId,
    required this.period,
    required this.base,
    this.bonus = 0,
    this.deductions = 0,
    this.advances = 0,
    this.paid = 0,
    this.pending = 0,
    this.day = 0,
    this.today = 0,
    this.revision = 0,
    this.daily = false,
    this.earned = const {},
  });
  final String employeeId;
  final int period, base, bonus, deductions, advances, paid, pending;
  final int day, today, revision;
  final bool daily;
  final Map<String, int> earned;
  int get balance => base + bonus - deductions - advances - paid;
  int allowance(AdvancePolicy policy, int currentDay) {
    final earnings = math.max(0, base + bonus - deductions);
    var available = math.min(
      earnings * policy.limitPercent ~/ 100 - advances - pending,
      balance - pending,
    );
    if (policy.dailyLimitPaise > 0) {
      available = math.min(
        available,
        policy.dailyLimitPaise - (day == currentDay ? today : 0),
      );
    }
    return math.max(0, available);
  }

  Map<String, dynamic> toJson() => {
    'employeeId': employeeId,
    'period': period,
    'base': base,
    'bonus': bonus,
    'deductions': deductions,
    'advances': advances,
    'paid': paid,
    'pending': pending,
    'day': day,
    'today': today,
    'revision': revision,
  };
  factory MonthlyBalance.fromJson(Map<String, dynamic> m) => MonthlyBalance(
    employeeId: m['employeeId'] as String,
    period: m['period'] as int,
    base: m['base'] as int,
    bonus: m['bonus'] as int? ?? 0,
    deductions: m['deductions'] as int? ?? 0,
    advances: m['advances'] as int? ?? 0,
    paid: m['paid'] as int? ?? 0,
    pending: m['pending'] as int? ?? 0,
    day: m['day'] as int? ?? 0,
    today: m['today'] as int? ?? 0,
    revision: m['revision'] as int? ?? 0,
    daily: m['mode'] == 'DAILY',
    earned: {
      for (final key in [
        'wage',
        'incentive',
        'grooming',
        'travel',
        'extraTime',
      ])
        key: m[key] as int? ?? 0,
    },
  );
}

class PayEntry {
  PayEntry(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;
  String get employeeId => data['employeeId'] as String;
  String get kind => data['type'] as String;
  String get status => data['status'] as String;
  int get amount => data['amount'] as int;
  int get period => data['period'] as int;
  String get reason => data['reason'] as String? ?? '';
  String get employeeName => data['employeeName'] as String? ?? employeeId;
  DateTime? get updated => (data['updated'] as Timestamp?)?.toDate();
  bool get pending => status == 'PENDING';
}

int payPeriod([DateTime? at]) {
  final local = (at ?? DateTime.now()).toUtc().add(
    const Duration(minutes: 330),
  );
  return local.year * 100 + local.month;
}

int payDay([DateTime? at]) =>
    ((at ?? DateTime.now()).toUtc().millisecondsSinceEpoch + 19800000) ~/
    86400000;
String payPeriodLabel(int period) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[period % 100 - 1]} ${period ~/ 100}';
}

int shiftPayPeriod(int period, int delta) {
  final d = DateTime.utc(period ~/ 100, period % 100 + delta);
  return d.year * 100 + d.month;
}

/// Pure transition, also checked independently by the Firestore rules.
MonthlyBalance applyPayEntry(
  MonthlyBalance old,
  Map<String, dynamic> event, {
  Map<String, dynamic>? previous,
}) {
  final amount = event['amount'] as int;
  final type = event['type'] as String;
  final approved = event['status'] == 'APPROVED';
  final pending = event['status'] == 'PENDING';
  final wasPending = previous?['status'] == 'PENDING';
  final day = event['decidedDay'] as int? ?? event['day'] as int;
  var today = old.day == day ? old.today : 0;
  if (type == 'advance') {
    if (previous == null || (approved && previous['day'] != day))
      today += amount;
    if (wasPending && !approved && previous!['day'] == day) today -= amount;
  }
  return MonthlyBalance(
    employeeId: old.employeeId,
    period: old.period,
    base: type == 'base' ? amount : old.base,
    bonus:
        old.bonus +
        (approved && (type == 'bonus' || type == 'overtime') ? amount : 0),
    deductions: old.deductions + (approved && type == 'deduction' ? amount : 0),
    advances: old.advances + (approved && type == 'advance' ? amount : 0),
    paid: old.paid + (approved && type == 'payment' ? amount : 0),
    pending:
        old.pending +
        (type == 'advance'
            ? (pending
                  ? amount
                  : wasPending
                  ? -amount
                  : 0)
            : 0),
    day: day,
    today: today,
    revision: old.revision + 1,
  );
}

class MonthlyPayRepository {
  MonthlyPayRepository({
    required this.db,
    required this.studioId,
    required this.uid,
    required this.owner,
    required this.employeeId,
    this.legacyPeriod,
  });
  final FirebaseFirestore db;
  final String studioId, uid, employeeId;
  final bool owner;
  final Future<bool> Function(int period, String employeeId)? legacyPeriod;
  DocumentReference<Map<String, dynamic>> get studio =>
      db.collection('studios').doc(studioId);
  CollectionReference<Map<String, dynamic>> get balances =>
      studio.collection('salaryBalances');
  CollectionReference<Map<String, dynamic>> get events =>
      studio.collection('salaryEvents');

  Stream<List<MonthlyBalance>> watchBalances(int period) {
    Query<Map<String, dynamic>> q = balances.where('period', isEqualTo: period);
    if (!owner) q = q.where('employeeId', isEqualTo: employeeId);
    return q.snapshots().map(
      (s) => s.docs.map((d) => MonthlyBalance.fromJson(d.data())).toList(),
    );
  }

  Stream<List<PayEntry>> watchEntries({int? period}) {
    Query<Map<String, dynamic>> q = events;
    if (!owner) q = q.where('employeeId', isEqualTo: employeeId);
    if (period != null) q = q.where('period', isEqualTo: period);
    // Keep the calculation in balances; this is a bounded activity view.
    if (period == null) q = q.orderBy('updated', descending: true).limit(200);
    return q.snapshots().map((s) {
      final rows = s.docs.map((d) => PayEntry(d.id, d.data())).toList();
      rows.sort(
        (a, b) => (b.updated ?? DateTime(1970)).compareTo(
          a.updated ?? DateTime(1970),
        ),
      );
      return rows;
    });
  }

  Future<void> record({
    required String employeeId,
    required int period,
    required String type,
    required int amount,
    required String reason,
    String method = 'cash',
    String? id,
    PayEntry? decision,
    bool approve = true,
  }) async {
    if (amount <= 0 || amount > 1000000000)
      throw StateError('Enter a valid amount.');
    if (reason.trim().isEmpty || reason.trim().length > 1000)
      throw StateError('Add a reason or payment note.');
    if (!owner && !['advance', 'overtime'].contains(type))
      throw StateError('Owner access required.');
    if (!owner && employeeId != this.employeeId)
      throw StateError('Use your own employee account.');
    if (!owner && period != payPeriod())
      throw StateError('Requests must be for the current month.');
    if (await legacyPeriod?.call(period, employeeId) ?? false) {
      throw StateError(
        'This month has earlier payroll or advance records. Finish it in Earlier payroll records; use the new balance from the next month.',
      );
    }
    final dailyRepo = DailyPayRepository(db, studioId);
    if (owner) await dailyRepo.activate(employeeId, period);
    await dailyRepo.refreshMonth(employeeId, period);
    final eventRef = events.doc(decision?.id ?? id ?? 'salary_${newDraftId()}');
    final balanceRef = balances.doc('${employeeId}_$period');
    await db
        .runTransaction((tx) async {
          final existing = (await tx.get(eventRef)).data();
          final staff = (await tx.get(
            studio.collection('employees').doc(employeeId),
          )).data();
          final profile = (await tx.get(studio)).data();
          final saved = (await tx.get(balanceRef)).data();
          if (staff == null || (!owner && staff['active'] != true))
            throw StateError('This employee is not active.');
          if (existing != null && decision == null) {
            if (existing['employeeId'] != employeeId ||
                existing['type'] != type ||
                existing['amount'] != amount) {
              throw StateError(
                'This entry ID already belongs to another transaction.',
              );
            }
            return;
          }
          if (decision != null &&
              (!owner || existing == null || existing['status'] != 'PENDING')) {
            throw StateError(
              'This request has already been decided. Refresh the screen.',
            );
          }
          final policy = AdvancePolicy.fromJson(
            (profile?['profile'] as Map?)?['advancePolicy'],
          );
          final setup = (await tx.get(
            studio.collection('paySetups').doc(employeeId),
          )).data();
          if (!owner && setup != null && saved?['mode'] != 'DAILY')
            throw StateError('Ask the owner to finish daily pay setup.');
          if (type == 'base' && (setup != null || saved?['mode'] == 'DAILY'))
            throw StateError(
              'Daily wages are calculated from attendance and sales.',
            );
          final old = saved == null
              ? MonthlyBalance(
                  employeeId: employeeId,
                  period: period,
                  base: setup == null && staff['salaryType'] == 'MONTHLY'
                      ? staff['salaryMinor'] as int? ?? 0
                      : 0,
                )
              : MonthlyBalance.fromJson(saved);
          if (!owner && type=='advance' && old.base <= 0)
            throw StateError(
              'No earnings are available yet. Check your attendance and salary grade with the owner.',
            );
          if (!owner && type == 'advance') {
            if (!policy.staffCanRequest)
              throw StateError('Advance requests are switched off.');
            if (amount > old.allowance(policy, payDay()))
              throw StateError('This exceeds your available advance.');
          }
          final auto =
              !owner &&
              type == 'advance' &&
              policy.approval == AdvanceApproval.automatic;
          final status = decision != null
              ? (approve ? 'APPROVED' : 'DECLINED')
              : owner || auto
              ? 'APPROVED'
              : 'PENDING';
          if (status == 'APPROVED' &&
              ['advance', 'payment'].contains(type) &&
              amount > old.balance) {
            throw StateError('Amount exceeds the remaining salary balance.');
          }
          final event = <String, dynamic>{
            if (existing != null) ...existing,
            if (existing == null) ...{
              'employeeId': employeeId,
              'employeeName': staff['name'],
              'period': period,
              'type': type,
              'amount': amount,
              'reason': reason.trim(),
              'sourceUid': uid,
              'source': owner ? 'OWNER' : 'STAFF',
              'day': payDay(),
              'created': FieldValue.serverTimestamp(),
              'automatic': auto,
            },
            'status': status,
            'method': method,
            if (decision != null) 'decidedDay': payDay(),
            if (decision != null) 'decidedBy': uid,
            'updated': FieldValue.serverTimestamp(),
          };
          final updated = applyPayEntry(old, event, previous: existing);
          tx.set(eventRef, event);
          tx.set(balanceRef, {
            if (saved != null) ...saved,
            ...updated.toJson(),
            'lastEvent': eventRef.id,
            'updated': FieldValue.serverTimestamp(),
          });
        })
        .timeout(const Duration(seconds: 30));
  }
}

final monthlyPayRepositoryProvider = Provider<MonthlyPayRepository?>((ref) {
  final account = ref.watch(cloudProvider).account;
  if (account == null || account.serverUrl != firebaseEndpoint) return null;
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) return null;
  // Use the same configured Firestore client as studio sync.
  return MonthlyPayRepository(
    db: FirestoreApi.sharedDatabase,
    studioId: account.studioId,
    uid: uid,
    owner: !account.isStaff && ref.watch(roleProvider) == AppRole.owner,
    employeeId: account.isStaff
        ? account.employeeId
        : ref.watch(activeStaffProvider)?.employeeId ?? '',
    legacyPeriod: (period, employeeId) async {
      final key =
          '${period ~/ 100}-${(period % 100).toString().padLeft(2, '0')}';
      final runs = await ref
          .read(payrollRepositoryProvider)
          .listRuns(periodKey: key);
      if (runs.any((r) => r.status != PayrollRunStatus.voided)) return true;
      final advances = await ref
          .read(advanceRepositoryProvider)
          .listForEmployee(employeeId, fromKey: '$key-01', toKey: '$key-31');
      return advances.isNotEmpty;
    },
  );
});

final dailyPayRepositoryProvider = Provider<DailyPayRepository?>((ref) {
  final monthly = ref.watch(monthlyPayRepositoryProvider);
  return monthly == null
      ? null
      : DailyPayRepository(monthly.db, monthly.studioId);
});
final paySetupsProvider = StreamProvider<Map<String, Map<String, dynamic>>>((
  ref,
) {
  final repo = ref.watch(monthlyPayRepositoryProvider);
  if (repo == null) return Stream.value({});
  return ref
      .watch(dailyPayRepositoryProvider)!
      .watchSetups(employeeId: repo.owner ? null : repo.employeeId);
});
final groomingRatesProvider = StreamProvider(
  (ref) =>
      ref.watch(dailyPayRepositoryProvider)?.watchRates() ??
      Stream.value(const GroomingRates()),
);
final payDaysProvider = StreamProvider.autoDispose
    .family<List<Map<String, dynamic>>, int>((ref, period) {
      final repo = ref.watch(monthlyPayRepositoryProvider);
      return ref
              .watch(dailyPayRepositoryProvider)
              ?.watchDays(
                period,
                employeeId: repo!.owner ? null : repo.employeeId,
              ) ??
          Stream.value([]);
    });
