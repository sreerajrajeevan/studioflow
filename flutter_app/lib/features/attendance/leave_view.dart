import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state.dart';
import '../../core/format.dart';
import '../../core/leave_rules.dart';
import '../../core/studio_time.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import 'attendance_widgets.dart';

/// The Leave tab. [employeeId] set: one person's own requests. Otherwise
/// everyone's — with decisions when the owner is looking.
class LeaveView extends ConsumerWidget {
  const LeaveView({super.key, this.employeeId});

  final String? employeeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final owner = ref.watch(roleProvider) == AppRole.owner;
    final names = {
      for (final e in ref.watch(employeesAdminProvider)) e.id: e.name,
    };
    final today = StudioTime.todayKey();
    final all = [
      for (final l in ref.watch(leavesProvider).valueOrNull ?? <LeaveDay>[])
        if (employeeId == null || l.employeeId == employeeId) l,
    ];
    final waiting =
        owner ? all.where((l) => l.status.needsDecision).toList() : <LeaveDay>[];
    final upcoming = all
        .where((l) =>
            l.dateKey.compareTo(today) >= 0 &&
            (owner
                ? l.status == LeaveStatus.approved
                : !l.status.isClosed))
        .toList();
    final earlier = all.reversed
        .where((l) =>
            !waiting.contains(l) &&
            !upcoming.contains(l) &&
            l.status != LeaveStatus.withdrawn)
        .take(20)
        .toList();

    Widget heading(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(0, 22, 0, 10),
          child: Text(text, style: theme.textTheme.titleMedium),
        );
    String? nameOf(LeaveDay l) =>
        employeeId == null ? names[l.employeeId] ?? 'Team member' : null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        FilledButton.icon(
          key: const ValueKey('apply_leave'),
          onPressed: () => showApplyLeaveSheet(context, employeeId: employeeId),
          icon: const Icon(Icons.event_busy_outlined),
          label: Text(owner ? 'Add leave' : 'Apply for leave'),
        ),
        const SizedBox(height: 8),
        Text(
          owner
              ? 'Leave you add here is approved straight away.'
              : 'From today up to $leaveWindowDays days ahead. '
                  'The owner approves it.',
          style: theme.textTheme.bodySmall,
        ),
        if (waiting.isNotEmpty) ...[
          heading('Needs your answer'),
          for (final group in groupRequests(waiting))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _RequestCard(
                days: group,
                name: names[group.first.employeeId] ?? 'Team member',
              ),
            ),
        ],
        heading('Upcoming leave'),
        if (upcoming.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No leave planned.',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        for (final l in upcoming)
          _LeaveCard(leave: l, name: nameOf(l), canCancel: !owner),
        if (earlier.isNotEmpty) ...[
          heading('Earlier'),
          for (final l in earlier) _LeaveCard(leave: l, name: nameOf(l)),
        ],
      ],
    );
  }
}

/// Days asked for together are answered together.
List<List<LeaveDay>> groupRequests(List<LeaveDay> days) {
  final groups = <(String, LeaveStatus, DateTime), List<LeaveDay>>{};
  for (final l in days) {
    (groups[(
      l.employeeId,
      l.status,
      l.status == LeaveStatus.cancelPending
          ? l.cancelRequestedAt ?? l.requestedAt
          : l.requestedAt,
    )] ??= [])
        .add(l);
  }
  return groups.values.toList();
}

/// One request waiting for the owner: new leave, or cancelling leave.
class _RequestCard extends ConsumerWidget {
  const _RequestCard({required this.days, required this.name});

  final List<LeaveDay> days;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cancelling = days.first.status == LeaveStatus.cancelPending;
    final id = '${days.first.employeeId}_${days.first.dateKey}';
    Future<void> decide(bool approve) async {
      await runChange(
        context,
        () async {
          final repo = ref.read(leaveRepositoryProvider);
          for (final day in days) {
            await repo.decide(day,
                approve: approve, actor: ref.read(actorProvider));
          }
        },
        done: switch ((cancelling, approve)) {
          (false, true) => 'Leave approved for $name.',
          (false, false) => 'Leave declined for $name.',
          (true, true) => 'Leave cancelled. $name will work that day.',
          (true, false) => 'Leave kept for $name.',
        },
      );
      ref.read(leavesRevisionProvider.notifier).state++;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              PersonAvatar(name),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: theme.textTheme.titleMedium),
                    Text(
                      cancelling
                          ? 'Wants to cancel leave and work'
                          : 'Asks for leave',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 14),
            Text(
              formatDays([for (final d in days) d.dateKey]),
              style: theme.textTheme.titleMedium,
            ),
            if (days.first.reason != null) ...[
              const SizedBox(height: 4),
              Text(days.first.reason!, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  key: ValueKey('leave_decline_$id'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 52),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => decide(false),
                  child: Text(cancelling ? 'Keep leave' : 'Decline'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  key: ValueKey('leave_approve_$id'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => decide(true),
                  child: Text(cancelling ? 'Let them work' : 'Approve',
                      textAlign: TextAlign.center),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

class _LeaveCard extends ConsumerWidget {
  const _LeaveCard({required this.leave, this.name, this.canCancel = false});

  final LeaveDay leave;
  final String? name;
  final bool canCancel;

  String? _note() {
    final past = leave.dateKey.compareTo(StudioTime.todayKey()) < 0;
    return switch (leave.status) {
      LeaveStatus.pending when past => 'The owner did not answer in time.',
      LeaveStatus.cancelPending =>
        'Still on leave until the owner agrees you can work.',
      LeaveStatus.approved when leave.cancelRequestedAt != null =>
        'The owner kept this leave.',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final note = canCancel ? _note() : null;
    final action = !canCancel
        ? null
        : switch (leave.status) {
            LeaveStatus.pending => 'Take back request',
            LeaveStatus.approved => 'Cancel leave',
            _ => null,
          };
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, action == null ? 14 : 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(
                  child: Text(
                    name ?? formatDay(leave.dateKey),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 8),
                StatusPill.leave(context, leave),
              ]),
              if (name != null) Text(formatDay(leave.dateKey)),
              if (leave.reason != null) ...[
                const SizedBox(height: 2),
                Text(leave.reason!, style: theme.textTheme.bodySmall),
              ],
              if (note != null) ...[
                const SizedBox(height: 6),
                Text(note, style: theme.textTheme.bodySmall),
              ],
              if (action != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: ValueKey('leave_cancel_${leave.dateKey}'),
                    onPressed: () => cancelLeave(context, ref, leave),
                    child: Text(action),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Takes back an undecided request, or asks the owner to cancel approved
/// leave after the person confirms.
Future<void> cancelLeave(
  BuildContext context,
  WidgetRef ref,
  LeaveDay leave,
) async {
  final approved = leave.status == LeaveStatus.approved;
  if (approved) {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Work on this day?'),
        content: Text(
          'The owner will be asked to cancel your leave on '
          '${formatDay(leave.dateKey)}. You stay on leave until they agree.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Keep leave'),
          ),
          FilledButton(
            key: const ValueKey('confirm_cancel_leave'),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Ask owner'),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
  }
  await runChange(
    context,
    () => ref.read(leaveRepositoryProvider).cancel(leave),
    done: approved ? 'Sent to the owner.' : 'Request taken back.',
  );
  ref.read(leavesRevisionProvider.notifier).state++;
}

Future<void> showApplyLeaveSheet(BuildContext context, {String? employeeId}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ApplyLeaveSheet(employeeId: employeeId),
    );

class _ApplyLeaveSheet extends ConsumerStatefulWidget {
  const _ApplyLeaveSheet({this.employeeId});
  final String? employeeId;

  @override
  ConsumerState<_ApplyLeaveSheet> createState() => _ApplyLeaveSheetState();
}

class _ApplyLeaveSheetState extends ConsumerState<_ApplyLeaveSheet> {
  late String? _employeeId = widget.employeeId;
  final _days = <String>{};
  final _reason = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _send(bool owner) async {
    setState(() => _saving = true);
    final ok = await runChange(
      context,
      () => ref.read(leaveRepositoryProvider).apply(
            employeeId: _employeeId!,
            dateKeys: _days.toList()..sort(),
            reason: _reason.text,
            actor: ref.read(actorProvider),
            approved: owner,
          ),
      done: owner ? 'Leave added.' : 'Leave request sent to the owner.',
    );
    ref.read(leavesRevisionProvider.notifier).state++;
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final owner = ref.watch(roleProvider) == AppRole.owner;
    final people =
        ref.watch(employeesAdminProvider).where((e) => e.isActive).toList();
    final taken = {
      for (final l in ref.watch(leavesProvider).valueOrNull ?? <LeaveDay>[])
        if (l.employeeId == _employeeId && !l.status.isClosed) l.dateKey,
    };
    final count = _days.length;
    final button = count == 0
        ? 'Choose your days'
        : '${owner ? 'Add leave' : 'Send request'} · '
            '$count ${count == 1 ? 'day' : 'days'}';
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(owner ? 'Add leave' : 'Apply for leave',
              style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('Tap every day you need off.',
              style: theme.textTheme.bodySmall),
          if (widget.employeeId == null) ...[
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in people)
                ChoiceChip(
                  label: Text(e.name),
                  selected: _employeeId == e.id,
                  onSelected: (_) => setState(() {
                    _employeeId = e.id;
                    _days.clear();
                  }),
                ),
            ]),
          ],
          const SizedBox(height: 16),
          _LeaveDayPicker(
            selected: _days,
            taken: taken,
            onTap: (key) => setState(
                () => _days.contains(key) ? _days.remove(key) : _days.add(key)),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('leave_reason'),
            controller: _reason,
            maxLength: 200,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Reason (optional)',
              counterText: '',
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const ValueKey('send_leave'),
            onPressed: count == 0 || _employeeId == null || _saving
                ? null
                : () => _send(owner),
            child: Text(
              count > 0 && _employeeId == null ? 'Choose a person' : button,
            ),
          ),
        ],
      ),
    );
  }
}

/// Today to 30 days ahead on one continuous, week-aligned grid.
class _LeaveDayPicker extends StatelessWidget {
  const _LeaveDayPicker({
    required this.selected,
    required this.taken,
    required this.onTap,
  });

  final Set<String> selected;
  final Set<String> taken;
  final void Function(String key) onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = StudioTime.todayKey();
    final lead = StudioTime.dateOf(today).weekday - 1;
    final cells = lead + leaveWindowDays + 1;
    return Column(
      children: [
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
            mainAxisExtent: 48,
          ),
          itemCount: cells,
          itemBuilder: (context, index) {
            if (index < lead) return const SizedBox();
            final key = StudioTime.addDays(today, index - lead);
            final date = StudioTime.dateOf(key);
            final on = selected.contains(key);
            final off = taken.contains(key);
            final fg = on
                ? scheme.onPrimary
                : off
                    ? scheme.onSurfaceVariant.withValues(alpha: 0.5)
                    : scheme.onSurface;
            return Semantics(
              button: !off,
              selected: on,
              label: '${formatDay(key)}${off ? ', already requested' : ''}',
              excludeSemantics: true,
              child: Material(
                color: on ? scheme.primary : scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('leave_day_$key'),
                  onTap: off ? null : () => onTap(key),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '${date.day}',
                        textScaler: TextScaler.noScaling,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: fg,
                          decoration:
                              off ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      if (index == lead || date.day == 1)
                        Text(
                          formatShortDate(date).split(' ').last,
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(
                            fontSize: 10.5,
                            height: 1.1,
                            color: fg,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class WeekdayHeader extends StatelessWidget {
  const WeekdayHeader({super.key});

  @override
  Widget build(BuildContext context) => Row(children: [
        for (final d in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
          Expanded(
            child: Text(
              d,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
      ]);
}
