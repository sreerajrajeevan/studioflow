import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import 'attendance_widgets.dart';

/// Owner only: add a day someone forgot, or put a wrong one right.
Future<void> showCorrectDaySheet(
  BuildContext context, {
  required String employeeId,
  required String name,
  required String dateKey,
  AttendanceRecord? record,
  LeaveDay? leave,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => Builder(builder: (sheet) {
        final theme = Theme.of(sheet);
        final kind = DayKind.of(record, leave);
        final at = record?.checkInAt;
        final received = record?.receivedAt;
        final late = at != null &&
            received != null &&
            received.difference(at) > const Duration(minutes: 15);

        // The sheet is gone by the time the change lands, so it goes
        // through the container rather than the sheet's own ref.
        final container = ProviderScope.containerOf(context, listen: false);
        Future<void> choose(AttendanceStatus status) async {
          Navigator.pop(sheet);
          await runChange(
            context,
            () => container.read(attendanceRepositoryProvider).mark(
                  employeeId: employeeId,
                  dateKey: dateKey,
                  status: status,
                  actor: container.read(actorProvider),
                ),
            done: 'Saved.',
          );
          await container.read(attendanceProvider.notifier).load();
          container.read(leavesRevisionProvider.notifier).state++;
        }

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(name, style: theme.textTheme.titleLarge),
                const SizedBox(height: 2),
                Text(
                  '${formatDay(dateKey)}'
                  '${at == null ? '' : ' · login ${formatClock(at)}'}',
                  style: theme.textTheme.bodyMedium,
                ),
                if (late) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Their phone was offline. This login reached the studio '
                    'at ${formatClock(received)}.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (kind == DayKind.leave && leave != null) ...[
                  const SizedBox(height: 4),
                  Text('Choosing Present or Half day cancels this leave.',
                      style: theme.textTheme.bodySmall),
                ],
                const SizedBox(height: 12),
                for (final (status, option, hint) in const [
                  (AttendanceStatus.present, DayKind.present, 'Full day'),
                  (AttendanceStatus.halfDay, DayKind.halfDay, 'Half the daily wage'),
                  (AttendanceStatus.absent, DayKind.notPresent, 'No wage for the day'),
                ])
                  ListTile(
                    key: ValueKey('correct_${option.name}'),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: Icon(
                      kind == option
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      color: kind == option ? theme.colorScheme.primary : null,
                    ),
                    title: Text(option.label),
                    subtitle: Text(hint),
                    onTap: () => choose(status),
                  ),
              ],
            ),
          ),
        );
      }),
    );
