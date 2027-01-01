import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state.dart';
import '../../core/leave_rules.dart';
import '../../core/motion_kit.dart';
import '../../core/studio_time.dart';
import '../../core/theme.dart';
import '../../data/cloud/cloud_store.dart';
import '../../data/cloud/sync_controller.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import '../shared/sample_badge.dart';
import 'attendance_widgets.dart';
import 'correct_day_sheet.dart';
import 'leave_view.dart';
import 'month_view.dart';

/// Attendance: one tap marks a person present and records their login
/// time; leave is asked for here and answered by the owner.
///
/// What the data layer and firestore.rules keep, not just this screen:
/// one record per person per date; nobody is ever auto-marked; a team
/// member can only mark themselves present today, and only the owner
/// changes a marked or past day.
class AttendanceScreen extends ConsumerStatefulWidget {
  const AttendanceScreen({super.key});

  @override
  ConsumerState<AttendanceScreen> createState() => _AttendanceScreenState();
}

enum _Tab { today, leave, month }

class _AttendanceScreenState extends ConsumerState<AttendanceScreen>
    with WidgetsBindingObserver {
  _Tab _tab = _Tab.today;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Opened again the next morning: show the new day, not yesterday.
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _refresh() {
    if (!mounted) return;
    ref.read(attendanceProvider.notifier).setDate(StudioTime.todayKey());
    ref.read(employeesAdminProvider.notifier).refresh();
    ref.invalidate(leavesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(roleProvider) == AppRole.owner;
    // Someone using the app as themselves sees their own day; the owner
    // and the shared counter see everyone.
    final me = owner ? null : ref.watch(activeStaffProvider);
    final waiting = owner ? ref.watch(pendingLeaveCountProvider) : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScreenHeader(
          title: 'Attendance',
          subtitle: owner
              ? 'Who is in, and who has asked for leave.'
              : 'Mark yourself present and plan your leave.',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: SegmentedButton<_Tab>(
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: _Tab.today, label: Text('Today')),
              ButtonSegment(
                value: _Tab.leave,
                label: Badge.count(
                  key: const ValueKey('leave_waiting'),
                  count: waiting,
                  isLabelVisible: waiting > 0,
                  offset: const Offset(16, -6),
                  child: const Text('Leave'),
                ),
              ),
              const ButtonSegment(value: _Tab.month, label: Text('Month')),
            ],
            selected: {_tab},
            onSelectionChanged: (s) => setState(() => _tab = s.first),
          ),
        ),
        Expanded(
          child: switch (_tab) {
            _Tab.today => me == null
                ? _TeamDay(
                    waiting: waiting,
                    onShowLeave: () => setState(() => _tab = _Tab.leave),
                  )
                : _MyDay(
                    me: me,
                    onShowLeave: () => setState(() => _tab = _Tab.leave),
                  ),
            _Tab.leave => LeaveView(employeeId: me?.employeeId),
            _Tab.month => MonthView(employeeId: me?.employeeId),
          },
        ),
      ],
    );
  }
}

LeaveDay? _leaveOn(List<LeaveDay>? leaves, String employeeId, String dateKey) =>
    leaves
        ?.where((l) => l.employeeId == employeeId && l.dateKey == dateKey)
        .firstOrNull;

Future<void> _checkIn(
  BuildContext context,
  WidgetRef ref,
  String employeeId, {
  String? done,
}) async {
  await runChange(
    context,
    () => ref
        .read(attendanceProvider.notifier)
        .checkIn(employeeId, actor: ref.read(actorProvider)),
    done: done,
  );
  ref.read(leavesRevisionProvider.notifier).state++;
}

/// A team member's own day: one big button, then their login time.
class _MyDay extends ConsumerWidget {
  const _MyDay({required this.me, required this.onShowLeave});

  final ActiveUser me;
  final VoidCallback onShowLeave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final attendance = ref.watch(attendanceProvider);
    final today = StudioTime.todayKey();
    final leaves = ref.watch(leavesProvider).valueOrNull;
    if (!attendance.loaded || leaves == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final record =
        attendance.dateKey == today ? attendance.records[me.employeeId] : null;
    final leave = _leaveOn(leaves, me.employeeId, today);
    final next = leaves
        .where((l) =>
            l.employeeId == me.employeeId &&
            l.dateKey.compareTo(today) > 0 &&
            !l.status.isClosed)
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        _MyDayCard(me: me, record: record, leave: leave, today: today),
        const SizedBox(height: 14),
        Card(
          child: ListTile(
            key: const ValueKey('my_next_leave'),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            leading: const Icon(Icons.beach_access_outlined),
            title: Text('Need a day off?', style: theme.textTheme.titleMedium),
            subtitle: Text(
              next.isEmpty
                  ? 'Apply up to $leaveWindowDays days ahead'
                  : 'Next: ${formatDay(next.first.dateKey)}'
                      '${next.first.status == LeaveStatus.pending ? ' (waiting)' : ''}',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: onShowLeave,
          ),
        ),
      ],
    );
  }
}

class _MyDayCard extends ConsumerWidget {
  const _MyDayCard({
    required this.me,
    required this.record,
    required this.leave,
    required this.today,
  });

  final ActiveUser me;
  final AttendanceRecord? record;
  final LeaveDay? leave;
  final String today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final kind = DayKind.of(record, leave);
    final (bg, fg) = kind == DayKind.none
        ? (scheme.primaryContainer, scheme.primary)
        : kind.colors(context);
    final at = record?.checkInAt;
    final cloud = ref.watch(cloudProvider);
    final unsent = usingFirestore &&
        (cloud.account?.isStaff ?? false) &&
        at != null &&
        record!.receivedAt == null;

    final (icon, title, note) = switch (kind) {
      DayKind.none => (
          Icons.wb_sunny_outlined,
          'Hi ${me.name.split(' ').first}',
          leave?.status == LeaveStatus.pending
              ? 'You asked for leave today and the owner has not answered. '
                  'Marking yourself present takes that request back.'
              : 'Tap when you start work. Your login time is saved.',
        ),
      DayKind.present || DayKind.halfDay => (
          Icons.check_rounded,
          at == null ? kind.label : formatClock(at),
          at == null
              ? 'Added by the owner'
              : unsent
                  ? 'Login time saved. It will reach the owner when this '
                      'phone is online.'
                  : kind == DayKind.halfDay
                      ? 'Login time · the owner set a half day'
                      : 'Login time · you are marked present',
        ),
      DayKind.leave => (
          Icons.beach_access_rounded,
          'On leave',
          leave?.status == LeaveStatus.cancelPending
              ? 'You asked to work today. You can mark yourself present once '
                  'the owner agrees.'
              : 'Enjoy your day off.',
        ),
      DayKind.notPresent => (
          Icons.person_off_outlined,
          'Not present',
          'The owner set this. Ask them if it is wrong.',
        ),
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: PopOnChange(
                value: kind,
                child: Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                  child: Icon(icon, size: 38, color: fg),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              formatDay(today),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 2),
            Text(
              title,
              key: const ValueKey('my_day_title'),
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineMedium,
            ),
            const SizedBox(height: 6),
            Text(
              note,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            if (kind == DayKind.none) ...[
              const SizedBox(height: 20),
              FilledButton.icon(
                key: const ValueKey('check_in'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(60),
                ),
                onPressed: () => _checkIn(context, ref, me.employeeId),
                icon: const Icon(Icons.how_to_reg_rounded),
                label: const Text('Mark present'),
              ),
            ],
            if (leave?.status == LeaveStatus.approved &&
                kind == DayKind.leave) ...[
              const SizedBox(height: 18),
              OutlinedButton(
                key: const ValueKey('work_today'),
                onPressed: () => cancelLeave(context, ref, leave!),
                child: const Text('I want to work today'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Everyone's day, for the owner and the shared counter.
class _TeamDay extends ConsumerWidget {
  const _TeamDay({required this.waiting, required this.onShowLeave});

  final int waiting;
  final VoidCallback onShowLeave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = AppPalette.of(context);
    final owner = ref.watch(roleProvider) == AppRole.owner;
    final attendance = ref.watch(attendanceProvider);
    final leaves = ref.watch(leavesProvider).valueOrNull;
    final people =
        ref.watch(employeesAdminProvider).where((e) => e.isActive).toList();
    final date = attendance.dateKey;
    final isToday = date == StudioTime.todayKey();
    if (!attendance.loaded || leaves == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final kinds = {
      for (final e in people)
        e.id: DayKind.of(
            attendance.records[e.id], _leaveOn(leaves, e.id, date)),
    };
    int count(Set<DayKind> of) => kinds.values.where(of.contains).length;
    void go(int days) => ref
        .read(attendanceProvider.notifier)
        .setDate(StudioTime.addDays(date, days));

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      children: [
        Row(children: [
          if (owner)
            IconButton(
              icon: const Icon(Icons.chevron_left),
              tooltip: 'Previous day',
              onPressed: () => go(-1),
            ),
          Expanded(
            child: Text(
              formatDay(date),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
          ),
          if (owner)
            IconButton(
              icon: const Icon(Icons.chevron_right),
              tooltip: 'Next day',
              onPressed: isToday ? null : () => go(1),
            ),
        ]),
        const SizedBox(height: 6),
        CountStrip([
          (
            'Present',
            count({DayKind.present, DayKind.halfDay}),
            palette.success
          ),
          ('On leave', count({DayKind.leave}), palette.warning),
          (
            isToday ? 'Not in yet' : 'Not present',
            count({DayKind.none, DayKind.notPresent}),
            scheme.onSurfaceVariant
          ),
        ]),
        if (waiting > 0) ...[
          const SizedBox(height: 12),
          Card(
            color: palette.warningContainer,
            child: ListTile(
              key: const ValueKey('leave_waiting_banner'),
              leading: Icon(Icons.event_busy_outlined, color: palette.warning),
              title: Text(
                waiting == 1
                    ? '1 leave day needs your answer'
                    : '$waiting leave days need your answer',
                style: theme.textTheme.titleSmall,
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: onShowLeave,
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (people.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('No active employees.')),
          ),
        for (final e in people)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _PersonCard(
              employee: e,
              kind: kinds[e.id]!,
              record: attendance.records[e.id],
              isToday: isToday,
              onCheckIn: isToday && kinds[e.id] == DayKind.none
                  ? () => _checkIn(context, ref, e.id,
                      done: '${e.name} is marked present.')
                  : null,
              onTap: !owner
                  ? null
                  : () => showCorrectDaySheet(
                        context,
                        employeeId: e.id,
                        name: e.name,
                        dateKey: date,
                        record: attendance.records[e.id],
                        leave: _leaveOn(leaves, e.id, date),
                      ),
            ),
          ),
        if (owner && people.isNotEmpty)
          Text('Tap a person to correct their day.',
              style: theme.textTheme.bodySmall),
      ],
    );
  }
}

class _PersonCard extends StatelessWidget {
  const _PersonCard({
    required this.employee,
    required this.kind,
    required this.record,
    required this.isToday,
    required this.onCheckIn,
    required this.onTap,
  });

  final Employee employee;
  final DayKind kind;
  final AttendanceRecord? record;
  final bool isToday;
  final VoidCallback? onCheckIn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final at = record?.checkInAt;
    final detail = switch (kind) {
      DayKind.present || DayKind.halfDay =>
        at == null ? 'Added by the owner' : 'Login ${formatClock(at)}',
      DayKind.leave => 'Day off',
      DayKind.notPresent => 'Set by the owner',
      DayKind.none => isToday ? 'Not in yet' : 'Did not mark present',
    };
    return Card(
      child: InkWell(
        key: ValueKey('person_${employee.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(children: [
            PersonAvatar(employee.name),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(employee.name, style: theme.textTheme.titleMedium),
                  Text(detail, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (onCheckIn != null)
              OutlinedButton(
                key: ValueKey('check_in_${employee.id}'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: onCheckIn,
                child: const Text('Mark'),
              )
            else if (kind != DayKind.none)
              StatusPill.day(context, kind),
          ]),
        ),
      ),
    );
  }
}
