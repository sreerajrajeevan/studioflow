import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state.dart';
import '../../core/format.dart';
import '../../core/studio_time.dart';
import '../../core/theme.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import 'attendance_widgets.dart';
import 'correct_day_sheet.dart';
import 'leave_view.dart';

typedef _MonthData = ({
  Map<String, AttendanceRecord> records,
  Map<String, LeaveDay> leaves,
  MonthlyAttendanceSummary summary,
});

final _monthProvider = FutureProvider.autoDispose
    .family<_MonthData, (String, int, int)>((ref, key) async {
  final (employeeId, year, month) = key;
  ref.watch(attendanceProvider);
  ref.watch(leavesRevisionProvider);
  final repo = ref.watch(attendanceRepositoryProvider);
  final records =
      await repo.recordsForMonth(year, month, employeeId: employeeId);
  final leaves =
      await ref.watch(leaveRepositoryProvider).list(employeeId: employeeId);
  return (
    records: {for (final r in records) r.dateKey: r},
    leaves: {for (final l in leaves) l.dateKey: l},
    summary: await repo.monthlySummary(employeeId, year, month),
  );
});

/// One person's month at a glance. [employeeId] set: their own, read
/// only. The owner picks a person and taps a day to correct it.
class MonthView extends ConsumerStatefulWidget {
  const MonthView({super.key, this.employeeId});
  final String? employeeId;

  @override
  ConsumerState<MonthView> createState() => _MonthViewState();
}

class _MonthViewState extends ConsumerState<MonthView> {
  late int _year;
  late int _month;
  String? _picked;

  @override
  void initState() {
    super.initState();
    final (year, month, _) = StudioTime.parseKey(StudioTime.todayKey());
    _year = year;
    _month = month;
  }

  void _step(int by) => setState(() {
        final d = DateTime.utc(_year, _month + by);
        _year = d.year;
        _month = d.month;
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = AppPalette.of(context);
    final owner = ref.watch(roleProvider) == AppRole.owner;
    final people =
        ref.watch(employeesAdminProvider).where((e) => e.isActive).toList();
    final id = widget.employeeId ?? _picked ?? people.firstOrNull?.id;
    if (id == null) return const Center(child: Text('No active employees.'));
    final data = ref.watch(_monthProvider((id, _year, _month))).valueOrNull;
    final name =
        people.where((e) => e.id == id).firstOrNull?.name ?? 'Team member';
    final today = StudioTime.todayKey();
    final keys = StudioTime.dateKeysOfMonth(_year, _month);
    final lead = StudioTime.dateOf(keys.first).weekday - 1;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        if (widget.employeeId == null)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              for (final e in people)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(e.name),
                    selected: id == e.id,
                    onSelected: (_) => setState(() => _picked = e.id),
                  ),
                ),
            ]),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
            child: Column(children: [
              Row(children: [
                IconButton(
                  tooltip: 'Previous month',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => _step(-1),
                ),
                Expanded(
                  child: Text(
                    '${formatMonthName(_month)} $_year',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Next month',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () => _step(1),
                ),
              ]),
              const SizedBox(height: 8),
              const WeekdayHeader(),
              const SizedBox(height: 6),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  mainAxisExtent: 44,
                ),
                itemCount: lead + keys.length,
                itemBuilder: (context, index) {
                  if (index < lead) return const SizedBox();
                  final key = keys[index - lead];
                  final record = data?.records[key];
                  final leave = data?.leaves[key];
                  final kind = DayKind.of(record, leave);
                  return _DayCell(
                    dateKey: key,
                    kind: kind,
                    isToday: key == today,
                    isFuture: key.compareTo(today) > 0,
                    onTap: data == null ||
                            (owner
                                ? key.compareTo(today) > 0
                                : kind == DayKind.none)
                        ? null
                        : () => owner
                            ? showCorrectDaySheet(context,
                                employeeId: id,
                                name: name,
                                dateKey: key,
                                record: record,
                                leave: leave)
                            : _explain(key, kind, record),
                  );
                },
              ),
            ]),
          ),
        ),
        const SizedBox(height: 14),
        if (data != null)
          CountStrip([
            ('Present', data.summary.present, palette.success),
            if (data.summary.halfDays > 0)
              ('Half day', data.summary.halfDays, scheme.onSurface),
            ('Leave', data.summary.leave, palette.warning),
            (
              'Not present',
              data.summary.absent + data.summary.unmarked,
              scheme.onSurfaceVariant
            ),
          ]),
        const SizedBox(height: 12),
        Text(
          owner
              ? 'Tap a day to add or correct it.'
              : 'Forgot to mark a day? Ask the owner to add it.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }

  void _explain(String key, DayKind kind, AttendanceRecord? record) {
    final at = record?.checkInAt;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('${formatDay(key)}: ${kind.label}'
            '${at == null ? '' : ', login ${formatClock(at)}'}'),
      ));
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.dateKey,
    required this.kind,
    required this.isToday,
    required this.isFuture,
    required this.onTap,
  });

  final String dateKey;
  final DayKind kind;
  final bool isToday;
  final bool isFuture;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg) = kind.colors(context);
    return Semantics(
      button: onTap != null,
      label: '${formatDay(dateKey)} ${kind.label}',
      excludeSemantics: true,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: isToday
              ? BorderSide(color: scheme.primary, width: 1.6)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('month_day_$dateKey'),
          onTap: onTap,
          child: Center(
            child: Text(
              '${StudioTime.parseKey(dateKey).$3}',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: 15,
                fontWeight:
                    kind == DayKind.none ? FontWeight.w500 : FontWeight.w700,
                color: kind == DayKind.none && isFuture
                    ? fg.withValues(alpha: 0.5)
                    : fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
