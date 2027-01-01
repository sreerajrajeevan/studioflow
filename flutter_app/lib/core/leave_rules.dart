import 'studio_time.dart';

/// Leave can be asked for today and up to this many days ahead.
const leaveWindowDays = 30;

/// Where a leave day stands. Each row covers ONE person and ONE date.
enum LeaveStatus {
  /// Asked for; waiting for the owner.
  pending('PENDING'),

  /// The owner agreed: the person is off that day.
  approved('APPROVED'),

  /// The owner said no.
  declined('DECLINED'),

  /// Taken back by the person before the owner decided.
  withdrawn('WITHDRAWN'),

  /// The person wants to work after all; the leave still stands until
  /// the owner agrees.
  cancelPending('CANCEL_PENDING'),

  /// The owner agreed to cancel: it is a working day again.
  cancelled('CANCELLED');

  const LeaveStatus(this.code);

  /// Stored locally and on the server.
  final String code;

  static LeaveStatus parse(String code) =>
      values.firstWhere((s) => s.code == code, orElse: () => pending);

  /// The person is off that day.
  bool get isOff => this == approved || this == cancelPending;

  /// Waiting for the owner.
  bool get needsDecision => this == pending || this == cancelPending;

  /// This request is over; a new one can be made for the same date.
  bool get isClosed =>
      this == declined || this == withdrawn || this == cancelled;
}

/// Whether [dateKey] is between today and [leaveWindowDays] from today.
bool canRequestLeaveOn(String dateKey, {DateTime? now}) {
  final today = StudioTime.todayKey(now);
  return dateKey.compareTo(today) >= 0 &&
      dateKey.compareTo(StudioTime.addDays(today, leaveWindowDays)) <= 0;
}

/// One version of a leave day, as two devices compare it.
typedef LeaveVersion = ({
  LeaveStatus status,
  DateTime requestedAt,
  DateTime? cancelRequestedAt,
});

/// Two phones can change the same leave day while one is offline. Returns
/// true when [next] may replace [current] (what the server holds), false
/// when it was based on something that has since been settled differently.
bool leaveCanReplace(LeaveVersion? current, LeaveVersion next) {
  if (current == null) return true;
  if (!next.requestedAt.isAtSameMomentAs(current.requestedAt)) {
    // A new request for the date: only once the previous one is closed.
    return next.requestedAt.isAfter(current.requestedAt) &&
        (current.status.isClosed || current.status == LeaveStatus.pending);
  }
  if (next.status == current.status) return true;
  switch (current.status) {
    case LeaveStatus.pending:
      return true;
    case LeaveStatus.approved:
      return next.status == LeaveStatus.cancelPending ||
          next.status == LeaveStatus.cancelled;
    case LeaveStatus.cancelPending:
      // "Approved" here means the owner kept the leave — but only if they
      // had seen this cancellation request.
      final a = next.cancelRequestedAt, b = current.cancelRequestedAt;
      return next.status == LeaveStatus.cancelled ||
          (next.status == LeaveStatus.approved &&
              a != null &&
              b != null &&
              a.isAtSameMomentAs(b));
    case LeaveStatus.declined:
    case LeaveStatus.withdrawn:
    case LeaveStatus.cancelled:
      return false;
  }
}
