import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/leave_rules.dart';
import '../../core/studio_time.dart';
import '../../core/theme.dart';
import '../../domain/models.dart';

/// "9:42 AM" — login times read the way people say them.
String formatClock(DateTime at) {
  final d = at.toLocal();
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$hour:${d.minute.toString().padLeft(2, '0')} '
      '${d.hour < 12 ? 'AM' : 'PM'}';
}

/// "Fri, 1 Jan".
String formatDay(String dateKey) {
  final d = StudioTime.dateOf(dateKey);
  return '${formatWeekday(d)}, ${formatShortDate(d)}';
}

/// "4 – 6 Jan · 3 days" for a run of dates, "4 Jan, 7 Jan · 2 days"
/// otherwise.
String formatDays(List<String> keys) {
  if (keys.length == 1) return formatDay(keys.single);
  final first = StudioTime.dateOf(keys.first);
  final last = StudioTime.dateOf(keys.last);
  final run =
      StudioTime.addDays(keys.first, keys.length - 1) == keys.last;
  final days = run
      ? '${first.month == last.month ? first.day : formatShortDate(first)}'
          ' – ${formatShortDate(last)}'
      : keys.map((k) => formatShortDate(StudioTime.dateOf(k))).join(', ');
  return '$days · ${keys.length} days';
}

/// What a day amounts to for one person, from attendance and leave.
enum DayKind {
  present('Present'),
  halfDay('Half day'),
  leave('Leave'),
  notPresent('Not present'),
  none('');

  const DayKind(this.label);
  final String label;

  static DayKind of(AttendanceRecord? record, LeaveDay? leave) {
    if (record?.status == AttendanceStatus.present) return present;
    if (record?.status == AttendanceStatus.halfDay) return halfDay;
    if (leave?.status.isOff ?? false) return DayKind.leave;
    return switch (record?.status) {
      AttendanceStatus.leave => DayKind.leave,
      AttendanceStatus.absent => notPresent,
      _ => none,
    };
  }

  (Color bg, Color fg) colors(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    return switch (this) {
      present => (palette.successContainer, palette.success),
      halfDay => (scheme.surfaceContainerHighest, scheme.onSurface),
      leave => (palette.warningContainer, palette.warning),
      notPresent => (scheme.errorContainer, scheme.onErrorContainer),
      none => (Colors.transparent, scheme.onSurfaceVariant),
    };
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.colors});

  StatusPill.day(BuildContext context, DayKind kind, {super.key})
      : label = kind.label,
        colors = kind.colors(context);

  factory StatusPill.leave(BuildContext context, LeaveDay leave, {Key? key}) {
    final scheme = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    final grey = (scheme.surfaceContainerHighest, scheme.onSurfaceVariant);
    final (label, colors) = switch (leave.status) {
      LeaveStatus.pending => (
          'Waiting',
          (palette.warningContainer, palette.warning)
        ),
      LeaveStatus.approved => (
          'Approved',
          (palette.successContainer, palette.success)
        ),
      LeaveStatus.cancelPending => (
          'Cancel asked',
          (palette.warningContainer, palette.warning)
        ),
      LeaveStatus.declined => (
          'Declined',
          (scheme.errorContainer, scheme.onErrorContainer)
        ),
      LeaveStatus.withdrawn => ('Taken back', grey),
      LeaveStatus.cancelled => ('Cancelled', grey),
    };
    return StatusPill(key: key, label: label, colors: colors);
  }

  final String label;
  final (Color, Color) colors;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: colors.$1,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.$2,
                fontWeight: FontWeight.w700,
              ),
        ),
      );
}

class PersonAvatar extends StatelessWidget {
  const PersonAvatar(this.name, {super.key});
  final String name;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CircleAvatar(
      radius: 21,
      backgroundColor: scheme.primaryContainer,
      foregroundColor: scheme.onPrimaryContainer,
      child: Text(
        name.isEmpty ? '?' : name[0].toUpperCase(),
        textScaler: TextScaler.noScaling,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
      ),
    );
  }
}

/// A row of headline counts ("Present 3 · On leave 1 · Not in 2").
class CountStrip extends StatelessWidget {
  const CountStrip(this.items, {super.key});
  final List<(String label, int value, Color color)> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, value, color) in items)
              Expanded(
                child: Column(
                  children: [
                    Text(
                      '$value',
                      style: theme.textTheme.headlineSmall
                          ?.copyWith(color: color),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Runs an attendance or leave change and says plainly if it can't be
/// done. Returns true when it went through.
Future<bool> runChange(
  BuildContext context,
  Future<void> Function() change, {
  String? done,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  try {
    await change();
    HapticFeedback.lightImpact();
    if (done != null) say(done);
    return true;
  } on StateError catch (e) {
    say(e.message);
  } catch (_) {
    say('Could not save. Please try again.');
  }
  return false;
}
