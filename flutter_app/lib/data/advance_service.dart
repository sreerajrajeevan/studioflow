import 'package:flutter/foundation.dart';

import '../branding/advance_policy.dart';
import '../core/format.dart';
import '../core/studio_time.dart';
import '../domain/models.dart';
import '../domain/repositories.dart';

/// What a staff member can take as a salary advance right now, and why.
///
/// All figures are for the current month (the payroll period), in paise:
/// - [earnedPaise]: salary earned so far, from attendance up to today
///   under the studio's payroll rules (the same calculation payroll uses).
/// - [takenPaise]: advances already given this month (net of reversals).
/// - [pendingPaise]: requests waiting for the owner.
/// - [limitPaise]: [AdvancePolicy.limitPercent] of [earnedPaise].
/// - [availablePaise]: what they may ask for now — the limit minus what
///   is taken or waiting, and no more than what is left of today's cap.
@immutable
class AdvanceAllowance {
  const AdvanceAllowance({
    required this.employeeId,
    required this.periodKey,
    required this.policy,
    required this.counts,
    required this.earnedPaise,
    required this.takenPaise,
    required this.pendingPaise,
    required this.todayPaise,
    required this.limitPaise,
    required this.availablePaise,
    this.blockedReason,
  });

  final String employeeId;

  /// 'yyyy-MM'.
  final String periodKey;
  final AdvancePolicy policy;
  final PayrollCounts counts;
  final int earnedPaise;
  final int takenPaise;
  final int pendingPaise;

  /// Taken + waiting with today's date (for the daily cap).
  final int todayPaise;
  final int limitPaise;
  final int availablePaise;

  /// Set when the form must stay closed (e.g. advances are switched
  /// off, or this month's salary is already finalized).
  final String? blockedReason;

  bool get canRequest => blockedReason == null && availablePaise > 0;

  /// Earned so far minus advances already given.
  int get balancePaise => earnedPaise - takenPaise;

  /// Room left under today's cap, or null when there is no daily cap.
  int? get dailyRemainingPaise => policy.dailyLimitPaise <= 0
      ? null
      : (policy.dailyLimitPaise - todayPaise).clamp(0, policy.dailyLimitPaise);
}

/// Why a request was refused before it was saved.
class AdvanceRequestException implements Exception {
  AdvanceRequestException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Staff self-service salary advances on top of the advance ledger and
/// payroll. Pure business rules; the screens only display its results.
class AdvanceService {
  AdvanceService({
    required AdvanceRepository advances,
    required PayrollRepository payroll,
    DateTime Function()? clock,
  })  : _advances = advances,
        _payroll = payroll,
        _clock = clock ?? DateTime.now;

  final AdvanceRepository _advances;
  final PayrollRepository _payroll;
  final DateTime Function() _clock;

  static String periodOf(String dateKey) => dateKey.substring(0, 7);

  /// Who "decided" an advance a staff member took under the automatic
  /// rule (no owner approval needed).
  static const automaticDecider = 'Automatic (within limit)';

  /// True when [periodKey]'s payroll is approved (or paid): its
  /// advances were already deducted, so nothing new may land in it.
  Future<bool> _periodClosed(String periodKey) async {
    final runs = await _payroll.listRuns(periodKey: periodKey);
    return runs.any(
      (r) =>
          r.status == PayrollRunStatus.approved ||
          r.status == PayrollRunStatus.partiallyPaid ||
          r.status == PayrollRunStatus.paid,
    );
  }

  Future<AdvanceAllowance> allowanceFor(
    String employeeId,
    AdvancePolicy policy,
  ) async {
    final today = StudioTime.todayKey(_clock());
    final period = periodOf(today);
    final (y, m, _) = StudioTime.parseKey(today);
    final monthFrom = '$period-01';
    final monthTo = StudioTime.dateKeysOfMonth(y, m).last;

    final preview = await _payroll.preview(period);
    PayrollPreviewLine? line;
    for (final l in preview) {
      if (l.employee.id == employeeId) line = l;
    }
    final earned = line?.computation.earningsPaise ?? 0;

    final entries = await _advances.listForEmployee(
      employeeId,
      fromKey: monthFrom,
      toKey: monthTo,
    );
    var taken = 0, pending = 0, todaySum = 0;
    for (final e in entries) {
      taken += e.takenPaise;
      if (e.isPending) pending += e.amountPaise;
      if (e.businessDateKey == today &&
          !e.isReversal &&
          e.status != AdvanceStatus.declined) {
        todaySum += e.amountPaise;
      }
    }

    final limit = _percentOf(earned, policy.limitPercent);
    var available = limit - taken - pending;
    if (policy.dailyLimitPaise > 0) {
      final dailyLeft = policy.dailyLimitPaise - todaySum;
      if (dailyLeft < available) available = dailyLeft;
    }
    if (available < 0) available = 0;

    String? blocked;
    if (!policy.staffCanRequest) {
      blocked = 'Advances are given by the owner at this studio.';
    } else if (line == null) {
      blocked = 'You are not on this month\'s payroll.';
    } else if (await _periodClosed(period)) {
      blocked = 'This month\'s salary is already finalized.';
    } else if (earned <= 0) {
      blocked = 'Nothing earned yet this month — attendance decides '
          'what you have earned.';
    } else if (available <= 0) {
      blocked =
          policy.dailyLimitPaise > 0 && policy.dailyLimitPaise - todaySum <= 0
              ? 'You have reached today\'s limit. Try again tomorrow.'
              : 'You have reached your advance limit for this month.';
    }

    return AdvanceAllowance(
      employeeId: employeeId,
      periodKey: period,
      policy: policy,
      counts: line?.counts ?? const PayrollCounts(),
      earnedPaise: earned,
      takenPaise: taken,
      pendingPaise: pending,
      todayPaise: todaySum,
      limitPaise: limit,
      availablePaise: available,
      blockedReason: blocked,
    );
  }

  /// A staff member asks for (or, under [AdvanceApproval.automatic],
  /// takes) an advance. Re-checks the allowance at save time, so a
  /// stale screen can never exceed the limit. Idempotent on [id].
  Future<SalaryAdvance> request({
    required String id,
    required String employeeId,
    required int amountPaise,
    required AdvancePolicy policy,
    required String actor,
    String? note,
  }) async {
    if (amountPaise <= 0) {
      throw AdvanceRequestException('Enter an amount.');
    }
    final allowance = await allowanceFor(employeeId, policy);
    if (allowance.blockedReason != null) {
      throw AdvanceRequestException(allowance.blockedReason!);
    }
    if (amountPaise > allowance.availablePaise) {
      throw AdvanceRequestException(
        'You can take up to ${inr(allowance.availablePaise)} now.',
      );
    }
    final now = _clock();
    final auto = policy.approval == AdvanceApproval.automatic;
    final trimmed = note?.trim();
    return _advances.record(
      SalaryAdvance(
        id: id,
        employeeId: employeeId,
        amountPaise: amountPaise,
        businessDateKey: StudioTime.todayKey(now),
        recordedAt: now,
        method: AdvanceMethod.cash,
        notes: trimmed == null || trimmed.isEmpty ? null : trimmed,
        recordedBy: actor,
        status: auto ? AdvanceStatus.approved : AdvanceStatus.pending,
        decidedBy: auto ? automaticDecider : null,
        decidedAt: auto ? now : null,
      ),
    );
  }

  /// The owner approves a request. If the request's month is already
  /// closed in payroll, the advance is dated today instead so the next
  /// payroll deducts it (returned flag says so).
  Future<(SalaryAdvance, bool moved)> approve(
    SalaryAdvance request, {
    required String actor,
    required AdvanceMethod method,
  }) async {
    String? moveTo;
    if (await _periodClosed(periodOf(request.businessDateKey))) {
      moveTo = StudioTime.todayKey(_clock());
    }
    final approved = await _advances.approve(
      request.id,
      actor: actor,
      method: method,
      businessDateKey: moveTo,
    );
    return (approved, moveTo != null);
  }

  Future<SalaryAdvance> decline(
    SalaryAdvance request, {
    required String actor,
    String? reason,
  }) =>
      _advances.decline(request.id, actor: actor, reason: reason);

  /// [percent] of [paise], rounded down to whole rupees (an advance
  /// limit should never invite odd paise amounts).
  static int _percentOf(int paise, int percent) {
    if (paise <= 0 || percent <= 0) return 0;
    final raw = paise * percent ~/ 100;
    return raw - raw % 100;
  }
}
