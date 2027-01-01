import 'package:drift/drift.dart';

import '../core/leave_rules.dart';
import '../core/studio_time.dart';
import '../domain/models.dart';
import '../domain/repositories.dart';
import 'database.dart';

String _statusName(AttendanceStatus status) => switch (status) {
      AttendanceStatus.present => 'present',
      AttendanceStatus.absent => 'absent',
      AttendanceStatus.halfDay => 'half_day',
      AttendanceStatus.leave => 'leave',
    };

AttendanceStatus _statusFrom(String raw) => switch (raw) {
      'absent' => AttendanceStatus.absent,
      'half_day' => AttendanceStatus.halfDay,
      'leave' => AttendanceStatus.leave,
      _ => AttendanceStatus.present,
    };

/// Dates in a 'yyyy-MM' month on which the person has approved leave.
Future<Set<String>> leaveKeysOf(
  AppDatabase db,
  String employeeId,
  String monthKey,
) async {
  final rows = await (db.select(db.leaveRequests)
        ..where((t) =>
            t.employeeId.equals(employeeId) & t.dateKey.like('$monthKey-%')))
      .get();
  return {
    for (final row in rows)
      if (LeaveStatus.parse(row.status).isOff) row.dateKey,
  };
}

/// Drift-backed attendance (Task 4). One record per employee per
/// studio-local date; corrections update the record and append an
/// audit entry in the same transaction.
class DriftAttendanceRepository implements AttendanceRepository {
  DriftAttendanceRepository(this._db);

  final AppDatabase _db;

  AttendanceRecord _toRecord(AttendanceRow row) => AttendanceRecord(
        employeeId: row.employeeId,
        dateKey: row.dateKey,
        status: _statusFrom(row.status),
        markedBy: row.markedBy,
        markedAt: row.markedAt,
        updatedAt: row.updatedAt,
        checkInAt: row.checkInAt,
        receivedAt: row.receivedAt,
      );

  Future<LeaveRow?> _leave(String employeeId, String dateKey) =>
      (_db.select(_db.leaveRequests)
            ..where((t) =>
                t.employeeId.equals(employeeId) & t.dateKey.equals(dateKey)))
          .getSingleOrNull();

  @override
  Future<AttendanceRecord> checkIn({
    required String employeeId,
    required String actor,
  }) =>
      _db.transaction(() async {
        final now = DateTime.now();
        final today = StudioTime.todayKey(now);
        final existing = (await recordsForDate(today))[employeeId];
        if (existing != null) {
          if (existing.worked) return existing;
          throw StateError(
            'The owner has already set today. Ask them to change it.',
          );
        }
        final leave = await _leave(employeeId, today);
        if (leave != null) {
          final status = LeaveStatus.parse(leave.status);
          if (status.isOff) {
            throw StateError(
              'Today is approved leave. Ask the owner to cancel it first.',
            );
          }
          if (status == LeaveStatus.pending) {
            await (_db.update(_db.leaveRequests)
                  ..where((t) => t.id.equals(leave.id)))
                .write(LeaveRequestsCompanion(
                    status: Value(LeaveStatus.withdrawn.code)));
          }
        }
        await mark(
          employeeId: employeeId,
          dateKey: today,
          status: AttendanceStatus.present,
          actor: actor,
        );
        await (_db.update(_db.attendanceRecords)
              ..where((t) =>
                  t.employeeId.equals(employeeId) & t.dateKey.equals(today)))
            .write(AttendanceRecordsCompanion(checkInAt: Value(now)));
        return (await recordsForDate(today))[employeeId]!;
      });

  @override
  Future<Map<String, AttendanceRecord>> recordsForDate(
    String dateKey,
  ) async {
    final rows = await (_db.select(_db.attendanceRecords)
          ..where((t) => t.dateKey.equals(dateKey)))
        .get();
    return {for (final row in rows) row.employeeId: _toRecord(row)};
  }

  @override
  Future<List<AttendanceRecord>> recordsForMonth(
    int year,
    int month, {
    String? employeeId,
  }) async {
    final prefix =
        '$year-${month.toString().padLeft(2, '0')}';
    final rows = await (_db.select(_db.attendanceRecords)
          ..where((t) => t.dateKey.like('$prefix%'))
          ..orderBy([(t) => OrderingTerm.asc(t.dateKey)]))
        .get();
    return [
      for (final row in rows)
        if (employeeId == null || row.employeeId == employeeId)
          _toRecord(row),
    ];
  }

  @override
  Future<AttendanceRecord> mark({
    required String employeeId,
    required String dateKey,
    required AttendanceStatus status,
    required String actor,
  }) async {
    // Date keys are studio-local calendar dates.
    final (y, m, d) = StudioTime.parseKey(dateKey);
    if (m < 1 || m > 12 || d < 1 || d > StudioTime.daysInMonth(y, m)) {
      throw ArgumentError('Invalid attendance date: $dateKey');
    }
    return _db.transaction(() async {
      final now = DateTime.now();
      final existing = await (_db.select(_db.attendanceRecords)
            ..where(
              (t) => t.employeeId.equals(employeeId) & t.dateKey.equals(dateKey),
            ))
          .getSingleOrNull();
      if (existing == null) {
        await _db.into(_db.attendanceRecords).insert(
              AttendanceRecordsCompanion(
                employeeId: Value(employeeId),
                dateKey: Value(dateKey),
                status: Value(_statusName(status)),
                markedBy: Value(actor),
                markedAt: Value(now),
                updatedAt: Value(now),
              ),
            );
      } else {
        await (_db.update(_db.attendanceRecords)
              ..where((t) => t.id.equals(existing.id)))
            .write(
          AttendanceRecordsCompanion(
            status: Value(_statusName(status)),
            markedBy: Value(actor),
            updatedAt: Value(now),
          ),
        );
      }
      await _db.into(_db.attendanceAuditEvents).insert(
            AttendanceAuditEventsCompanion(
              employeeId: Value(employeeId),
              dateKey: Value(dateKey),
              oldStatus: Value(existing?.status),
              newStatus: Value(_statusName(status)),
              actor: Value(actor),
              createdAt: Value(now),
            ),
          );
      // Someone who worked was not on leave: settle that day's leave too.
      if (status == AttendanceStatus.present ||
          status == AttendanceStatus.halfDay) {
        final leave = await _leave(employeeId, dateKey);
        final was = leave == null ? null : LeaveStatus.parse(leave.status);
        if (was != null && !was.isClosed) {
          await (_db.update(_db.leaveRequests)
                ..where((t) => t.id.equals(leave!.id)))
              .write(LeaveRequestsCompanion(
            status: Value((was.isOff
                    ? LeaveStatus.cancelled
                    : LeaveStatus.declined)
                .code),
            decidedBy: Value(actor),
            decidedAt: Value(now),
          ));
        }
      }
      final row = await (_db.select(_db.attendanceRecords)
            ..where(
              (t) => t.employeeId.equals(employeeId) & t.dateKey.equals(dateKey),
            ))
          .getSingle();
      return _toRecord(row);
    });
  }

  @override
  Future<MonthlyAttendanceSummary> monthlySummary(
    String employeeId,
    int year,
    int month,
  ) async {
    final records = await recordsForMonth(year, month, employeeId: employeeId);
    var present = 0, absent = 0, half = 0, leave = 0;
    final markedDays = <int>{};
    // Approved leave counts unless they worked that day.
    final worked = {for (final r in records) if (r.worked) r.dateKey};
    final off = (await leaveKeysOf(
      _db,
      employeeId,
      '$year-${month.toString().padLeft(2, '0')}',
    ))
        .difference(worked);
    for (final key in off) {
      leave++;
      markedDays.add(StudioTime.parseKey(key).$3);
    }
    for (final record in records) {
      if (off.contains(record.dateKey)) continue;
      markedDays.add(StudioTime.parseKey(record.dateKey).$3);
      switch (record.status) {
        case AttendanceStatus.present:
          present++;
        case AttendanceStatus.absent:
          absent++;
        case AttendanceStatus.halfDay:
          half++;
        case AttendanceStatus.leave:
          leave++;
      }
    }
    // Unmarked = elapsed days with no record. Elapsed means: whole
    // month for past months, up to today (studio-local) for the
    // current month, none for future months.
    final today = StudioTime.todayKey();
    final (ty, tm, td) = StudioTime.parseKey(today);
    var elapsed = 0;
    if (year < ty || (year == ty && month < tm)) {
      elapsed = StudioTime.daysInMonth(year, month);
    } else if (year == ty && month == tm) {
      elapsed = td;
    }
    final unmarked = elapsed - markedDays.where((d) => d <= elapsed).length;
    return MonthlyAttendanceSummary(
      employeeId: employeeId,
      year: year,
      month: month,
      present: present,
      absent: absent,
      halfDays: half,
      leave: leave,
      unmarked: unmarked < 0 ? 0 : unmarked,
    );
  }

  @override
  Future<List<AttendanceAuditEntry>> auditFor(
    String employeeId,
    String dateKey,
  ) async {
    final rows = await (_db.select(_db.attendanceAuditEvents)
          ..where(
            (t) => t.employeeId.equals(employeeId) & t.dateKey.equals(dateKey),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();
    return [
      for (final row in rows)
        AttendanceAuditEntry(
          employeeId: row.employeeId,
          dateKey: row.dateKey,
          oldStatus: row.oldStatus == null ? null : _statusFrom(row.oldStatus!),
          newStatus: _statusFrom(row.newStatus),
          actor: row.actor,
          createdAt: row.createdAt,
        ),
    ];
  }
}

String _advanceMethodName(AdvanceMethod method) => method.name;

AdvanceMethod _advanceMethodFrom(String raw) => switch (raw) {
      'upi' => AdvanceMethod.upi,
      'other' => AdvanceMethod.other,
      _ => AdvanceMethod.cash,
    };

AdvanceStatus advanceStatusFrom(String raw) => switch (raw) {
      'pending' => AdvanceStatus.pending,
      'declined' => AdvanceStatus.declined,
      _ => AdvanceStatus.approved,
    };

/// Drift-backed salary advance ledger (Task 4). Immutable entries;
/// corrections are reversal entries. See the interface docs.
class DriftAdvanceRepository implements AdvanceRepository {
  DriftAdvanceRepository(this._db);

  final AppDatabase _db;

  SalaryAdvance _toAdvance(AdvanceRow row) => SalaryAdvance(
        id: row.id,
        employeeId: row.employeeId,
        amountPaise: row.amountPaise,
        businessDateKey: row.businessDateKey,
        recordedAt: row.recordedAt,
        method: _advanceMethodFrom(row.method),
        notes: row.notes,
        recordedBy: row.recordedBy,
        reversalOfId: row.reversalOfId,
        status: advanceStatusFrom(row.status),
        decidedBy: row.decidedBy,
        decidedAt: row.decidedAt,
        decisionNote: row.decisionNote,
      );

  @override
  Future<SalaryAdvance> record(SalaryAdvance advance) async {
    if (advance.amountPaise <= 0) {
      throw ArgumentError('Advance amount must be positive.');
    }
    if (advance.isReversal) {
      throw ArgumentError('Use reverse() to create a reversal.');
    }
    final existing = await (_db.select(_db.salaryAdvances)
          ..where((t) => t.id.equals(advance.id)))
        .getSingleOrNull();
    if (existing != null) return _toAdvance(existing);
    await _db.into(_db.salaryAdvances).insert(
          SalaryAdvancesCompanion(
            id: Value(advance.id),
            employeeId: Value(advance.employeeId),
            amountPaise: Value(advance.amountPaise),
            businessDateKey: Value(advance.businessDateKey),
            recordedAt: Value(advance.recordedAt),
            method: Value(_advanceMethodName(advance.method)),
            notes: Value(advance.notes),
            recordedBy: Value(advance.recordedBy),
            status: Value(advance.status.name),
            decidedBy: Value(advance.decidedBy),
            decidedAt: Value(advance.decidedAt),
            decisionNote: Value(advance.decisionNote),
          ),
        );
    return _get(advance.id);
  }

  Future<SalaryAdvance> _get(String id) async => _toAdvance(
        await (_db.select(_db.salaryAdvances)..where((t) => t.id.equals(id)))
            .getSingle(),
      );

  @override
  Future<SalaryAdvance> approve(
    String advanceId, {
    required String actor,
    AdvanceMethod? method,
    String? businessDateKey,
  }) =>
      _decide(
        advanceId,
        AdvanceStatus.approved,
        actor: actor,
        method: method,
        businessDateKey: businessDateKey,
      );

  @override
  Future<SalaryAdvance> decline(
    String advanceId, {
    required String actor,
    String? reason,
  }) =>
      _decide(advanceId, AdvanceStatus.declined, actor: actor, note: reason);

  /// Pending → approved/declined, exactly once. Deciding an already
  /// decided request with the SAME outcome is a no-op (a double tap);
  /// a different outcome is rejected.
  Future<SalaryAdvance> _decide(
    String advanceId,
    AdvanceStatus outcome, {
    required String actor,
    AdvanceMethod? method,
    String? businessDateKey,
    String? note,
  }) {
    return _db.transaction(() async {
      final row = await (_db.select(_db.salaryAdvances)
            ..where((t) => t.id.equals(advanceId)))
          .getSingleOrNull();
      if (row == null) throw StateError('Advance not found.');
      final current = advanceStatusFrom(row.status);
      if (current == outcome) return _toAdvance(row);
      if (current != AdvanceStatus.pending) {
        throw StateError(
          current == AdvanceStatus.approved
              ? 'This request was already approved.'
              : 'This request was already declined.',
        );
      }
      final trimmed = note?.trim();
      await (_db.update(_db.salaryAdvances)
            ..where((t) => t.id.equals(advanceId)))
          .write(
        SalaryAdvancesCompanion(
          status: Value(outcome.name),
          decidedBy: Value(actor),
          decidedAt: Value(DateTime.now()),
          decisionNote:
              Value(trimmed == null || trimmed.isEmpty ? null : trimmed),
          method: method == null
              ? const Value.absent()
              : Value(_advanceMethodName(method)),
          businessDateKey: businessDateKey == null
              ? const Value.absent()
              : Value(businessDateKey),
        ),
      );
      return _get(advanceId);
    });
  }

  @override
  Future<List<SalaryAdvance>> listAll({
    String? fromKey,
    String? toKey,
    AdvanceStatus? status,
  }) async {
    final query = _db.select(_db.salaryAdvances)
      ..orderBy([
        (t) => OrderingTerm.desc(t.businessDateKey),
        (t) => OrderingTerm.desc(t.recordedAt),
      ]);
    if (fromKey != null) {
      query.where((t) => t.businessDateKey.isBiggerOrEqualValue(fromKey));
    }
    if (toKey != null) {
      query.where((t) => t.businessDateKey.isSmallerOrEqualValue(toKey));
    }
    if (status != null) query.where((t) => t.status.equals(status.name));
    return [for (final row in await query.get()) _toAdvance(row)];
  }

  @override
  Future<int> pendingCount() async {
    final count = _db.salaryAdvances.id.count();
    final query = _db.selectOnly(_db.salaryAdvances)
      ..addColumns([count])
      ..where(_db.salaryAdvances.status.equals(AdvanceStatus.pending.name));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  @override
  Future<SalaryAdvance> reverse(
    String advanceId, {
    required String actor,
    String? notes,
  }) async {
    return _db.transaction(() async {
      final original = await (_db.select(_db.salaryAdvances)
            ..where((t) => t.id.equals(advanceId)))
          .getSingleOrNull();
      if (original == null) throw StateError('Advance not found.');
      if (original.reversalOfId != null) {
        throw StateError('A reversal cannot be reversed.');
      }
      if (advanceStatusFrom(original.status) != AdvanceStatus.approved) {
        throw StateError(
          'Only given advances can be reversed — decline a request instead.',
        );
      }
      final existingReversal = await (_db.select(_db.salaryAdvances)
            ..where((t) => t.reversalOfId.equals(advanceId)))
          .getSingleOrNull();
      if (existingReversal != null) {
        throw StateError('This advance is already reversed.');
      }
      final now = DateTime.now();
      final reversalId = 'adv_rev_$advanceId';
      await _db.into(_db.salaryAdvances).insert(
            SalaryAdvancesCompanion(
              id: Value(reversalId),
              employeeId: Value(original.employeeId),
              amountPaise: Value(original.amountPaise),
              businessDateKey: Value(StudioTime.todayKey(now)),
              recordedAt: Value(now),
              method: Value(original.method),
              notes: Value(notes ?? 'Reversal of advance $advanceId'),
              recordedBy: Value(actor),
              reversalOfId: Value(advanceId),
            ),
          );
      final row = await (_db.select(_db.salaryAdvances)
            ..where((t) => t.id.equals(reversalId)))
          .getSingle();
      return _toAdvance(row);
    });
  }

  @override
  Future<List<SalaryAdvance>> listForEmployee(
    String employeeId, {
    String? fromKey,
    String? toKey,
  }) async {
    final query = _db.select(_db.salaryAdvances)
      ..where((t) => t.employeeId.equals(employeeId))
      ..orderBy([
        (t) => OrderingTerm.desc(t.businessDateKey),
        (t) => OrderingTerm.desc(t.recordedAt),
      ]);
    if (fromKey != null) {
      query.where((t) => t.businessDateKey.isBiggerOrEqualValue(fromKey));
    }
    if (toKey != null) {
      query.where((t) => t.businessDateKey.isSmallerOrEqualValue(toKey));
    }
    final rows = await query.get();
    return [for (final row in rows) _toAdvance(row)];
  }

  @override
  Future<int> totalForPeriod(
    String employeeId, {
    required String fromKey,
    required String toKey,
  }) async {
    final entries = await listForEmployee(
      employeeId,
      fromKey: fromKey,
      toKey: toKey,
    );
    var total = 0;
    for (final entry in entries) {
      total += entry.takenPaise; // requests don't count until approved
    }
    return total;
  }
}
