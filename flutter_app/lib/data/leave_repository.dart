import 'package:drift/drift.dart';

import '../core/leave_rules.dart';
import '../core/studio_time.dart';
import '../domain/models.dart';
import '../domain/repositories.dart';
import 'database.dart';

/// Drift-backed leave days. One row per person per date; every change is
/// checked against the row's current state inside a transaction.
class DriftLeaveRepository implements LeaveRepository {
  DriftLeaveRepository(this._db);

  final AppDatabase _db;

  static String idFor(String employeeId, String dateKey) =>
      '${dateKey}_$employeeId';

  /// SQLite keeps whole seconds; the same value must come back.
  static DateTime _now() {
    final ms = DateTime.now().millisecondsSinceEpoch;
    return DateTime.fromMillisecondsSinceEpoch(ms - ms % 1000);
  }

  static LeaveDay toLeave(LeaveRow row) => LeaveDay(
        employeeId: row.employeeId,
        dateKey: row.dateKey,
        status: LeaveStatus.parse(row.status),
        reason: row.reason,
        requestedAt: row.requestedAt,
        requestedBy: row.requestedBy,
        cancelRequestedAt: row.cancelRequestedAt,
        decidedBy: row.decidedBy,
        decidedAt: row.decidedAt,
      );

  Future<LeaveRow?> _row(String employeeId, String dateKey) =>
      (_db.select(_db.leaveRequests)
            ..where((t) => t.id.equals(idFor(employeeId, dateKey))))
          .getSingleOrNull();

  Future<bool> _worked(String employeeId, String dateKey) async {
    final row = await (_db.select(_db.attendanceRecords)
          ..where((t) =>
              t.employeeId.equals(employeeId) & t.dateKey.equals(dateKey)))
        .getSingleOrNull();
    return row != null && const ['present', 'half_day'].contains(row.status);
  }

  @override
  Future<List<LeaveDay>> list({String? fromKey, String? employeeId}) async {
    final query = _db.select(_db.leaveRequests)
      ..orderBy([
        (t) => OrderingTerm.asc(t.dateKey),
        (t) => OrderingTerm.asc(t.employeeId),
      ]);
    if (fromKey != null) {
      query.where((t) => t.dateKey.isBiggerOrEqualValue(fromKey));
    }
    if (employeeId != null) {
      query.where((t) => t.employeeId.equals(employeeId));
    }
    return [for (final row in await query.get()) toLeave(row)];
  }

  @override
  Future<void> apply({
    required String employeeId,
    required List<String> dateKeys,
    required String actor,
    String? reason,
    bool approved = false,
  }) {
    if (dateKeys.isEmpty) throw StateError('Choose at least one day.');
    return _db.transaction(() async {
      final now = _now();
      final note = reason?.trim();
      for (final key in dateKeys) {
        if (!canRequestLeaveOn(key)) {
          throw StateError(
            'Leave can be requested from today up to $leaveWindowDays days '
            'ahead.',
          );
        }
        if (await _worked(employeeId, key)) {
          throw StateError('Attendance is already marked for that day.');
        }
        final old = await _row(employeeId, key);
        if (old != null && !LeaveStatus.parse(old.status).isClosed) {
          throw StateError('Leave was already requested for that day.');
        }
        // Two requests in one second must still be told apart.
        final at = old != null && !now.isAfter(old.requestedAt)
            ? old.requestedAt.add(const Duration(seconds: 1))
            : now;
        await _db.into(_db.leaveRequests).insertOnConflictUpdate(
              LeaveRequestsCompanion.insert(
                id: idFor(employeeId, key),
                employeeId: employeeId,
                dateKey: key,
                status: approved
                    ? LeaveStatus.approved.code
                    : LeaveStatus.pending.code,
                reason: Value(note == null || note.isEmpty ? null : note),
                requestedAt: at,
                requestedBy: actor,
                cancelRequestedAt: const Value(null),
                decidedBy: Value(approved ? actor : null),
                decidedAt: Value(approved ? now : null),
              ),
            );
      }
    });
  }

  @override
  Future<void> cancel(LeaveDay leave) => _db.transaction(() async {
        final row = await _row(leave.employeeId, leave.dateKey);
        final status = row == null ? null : LeaveStatus.parse(row.status);
        if (status == LeaveStatus.pending) {
          await _write(row!, LeaveStatus.withdrawn);
        } else if (status == LeaveStatus.approved) {
          if (leave.dateKey.compareTo(StudioTime.todayKey()) < 0) {
            throw StateError('That day has already passed.');
          }
          var at = _now();
          final last = row!.cancelRequestedAt;
          if (last != null && !at.isAfter(last)) {
            at = last.add(const Duration(seconds: 1));
          }
          await _write(row, LeaveStatus.cancelPending, cancelAt: at);
        } else if (status != LeaveStatus.cancelPending &&
            status != LeaveStatus.withdrawn) {
          throw StateError('This leave has changed. Check it again.');
        }
      });

  @override
  Future<void> decide(
    LeaveDay leave, {
    required bool approve,
    required String actor,
  }) =>
      _db.transaction(() async {
        final row = await _row(leave.employeeId, leave.dateKey);
        // Decide exactly what the owner was looking at.
        if (row == null || LeaveStatus.parse(row.status) != leave.status) {
          throw StateError('This request has changed. Check it again.');
        }
        final next = switch ((leave.status, approve)) {
          (LeaveStatus.pending, true) => LeaveStatus.approved,
          (LeaveStatus.pending, false) => LeaveStatus.declined,
          (LeaveStatus.cancelPending, true) => LeaveStatus.cancelled,
          (LeaveStatus.cancelPending, false) => LeaveStatus.approved,
          _ => throw StateError('This request was already decided.'),
        };
        if (leave.status == LeaveStatus.pending &&
            approve &&
            await _worked(leave.employeeId, leave.dateKey)) {
          throw StateError('They already worked that day. Decline it instead.');
        }
        await _write(row, next, decidedBy: actor);
      });

  Future<void> _write(
    LeaveRow row,
    LeaveStatus status, {
    DateTime? cancelAt,
    String? decidedBy,
  }) =>
      (_db.update(_db.leaveRequests)..where((t) => t.id.equals(row.id))).write(
        LeaveRequestsCompanion(
          status: Value(status.code),
          cancelRequestedAt:
              cancelAt == null ? const Value.absent() : Value(cancelAt),
          decidedBy:
              decidedBy == null ? const Value.absent() : Value(decidedBy),
          decidedAt:
              decidedBy == null ? const Value.absent() : Value(_now()),
        ),
      );
}
