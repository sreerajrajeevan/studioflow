import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../branding/studio_branding.dart';
import '../../core/breakpoints.dart';
import '../../core/format.dart';
import '../../core/motion_kit.dart';
import '../../core/studio_time.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import '../reports/report_data.dart';
import '../reports/report_widgets.dart';
import '../shared/sample_badge.dart';

/// Studio overview from REAL data: today's takings and bills, who is in,
/// the last seven days, and the latest bills.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  static String _greeting(DateTime now) {
    final h = now.hour;
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branding = ref.watch(brandingProvider);
    final terms = branding.terms;
    final role = ref.watch(roleProvider);
    final today = ref.watch(salesSummaryProvider(ReportPeriod.today));
    final week = ref.watch(salesSummaryProvider(ReportPeriod.last7Days));
    final attendance = ref.watch(attendanceProvider);
    final team = ref.watch(employeesAdminProvider);
    final theme = Theme.of(context);
    final now = DateTime.now();

    final activeTeam = team.where((e) => e.isActive).toList();
    final present = attendance.dateKey == StudioTime.todayKey()
        ? attendance.records.values
            .where((r) =>
                r.status == AttendanceStatus.present ||
                r.status == AttendanceStatus.halfDay)
            .where((r) => activeTeam.any((e) => e.id == r.employeeId))
            .length
        : null;

    final t = today.valueOrNull;
    final w = week.valueOrNull;
    final pendingAdvances = role == AppRole.owner
        ? ref.watch(pendingAdvanceCountProvider).valueOrNull ?? 0
        : 0;

    return ListView(
      padding: const EdgeInsets.only(bottom: 28),
      children: revealEach([
        ScreenHeader(
          title: _greeting(now),
          subtitle: 'Here’s how ${branding.businessName} is doing today · '
              '${formatLongDate(now)}',
          // Phones already have New Bill one tap away in the bottom bar.
          trailing: context.isCompact
              ? null
              : FilledButton.icon(
                  key: const ValueKey('dashboard_new_bill'),
                  onPressed: () => context.go('/billing'),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('New bill'),
                ),
        ),
        // Staff advance requests reach the owner here first.
        if (pendingAdvances > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Card(
              key: const ValueKey('dashboard_advance_requests'),
              color: theme.colorScheme.secondaryContainer,
              child: ListTile(
                leading: Icon(
                  Icons.request_quote_rounded,
                  color: theme.colorScheme.onSecondaryContainer,
                ),
                title: Text(
                  pendingAdvances == 1
                      ? '1 advance request is waiting'
                      : '$pendingAdvances advance requests are waiting',
                  style: TextStyle(
                    color: theme.colorScheme.onSecondaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  'Approve or decline them',
                  style: TextStyle(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: theme.colorScheme.onSecondaryContainer,
                ),
                onTap: () => context.go('/advances'),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: StatGrid(
            children: [
              StatCard(
                label: 'Today’s revenue',
                value: t == null ? '—' : inr(t.revenuePaise),
                countTo: t?.revenuePaise,
                format: inr,
                icon: Icons.payments_outlined,
                caption: t == null || t.pendingPaise == 0
                    ? 'All payments confirmed'
                    : '${inr(t.pendingPaise)} awaiting confirmation',
                highlight: true,
              ),
              StatCard(
                label: 'Bills today',
                value: t == null ? '—' : '${t.billCount}',
                countTo: t?.billCount,
                format: (v) => '$v',
                icon: Icons.receipt_long_outlined,
                caption: t == null || t.voidedCount == 0
                    ? '${t?.uniqueCustomers ?? 0} ${terms.customerLower}s'
                    : '${t.voidedCount} voided',
              ),
              StatCard(
                label: 'Average bill',
                value: t == null ? '—' : inr(t.averagePaise),
                countTo: t?.averagePaise,
                format: inr,
                icon: Icons.trending_up_rounded,
                caption: w == null ? null : '7-day avg ${inr(w.averagePaise)}',
              ),
              StatCard(
                label: '${terms.staffPlural} in today',
                value:
                    present == null ? '—' : '$present of ${activeTeam.length}',
                icon: Icons.groups_outlined,
                caption: present == null ? 'Open Attendance' : 'Marked present',
              ),
            ],
          ),
        ),
        SectionTitle(
          'Last 7 days',
          action: TextButton(
            onPressed:
                role == AppRole.owner ? () => context.go('/reports') : null,
            child: const Text('Reports'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
              child: w == null
                  ? const SizedBox(
                      height: 180,
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CountUpText(
                          value: w.revenuePaise,
                          format: inr,
                          style: theme.textTheme.headlineSmall,
                        ),
                        Text(
                          '${w.billCount} bills · ${w.uniqueCustomers} '
                          '${terms.customerLower}s',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 16),
                        RevenueBars(days: w.daily, height: 150),
                      ],
                    ),
            ),
          ),
        ),
        const SectionTitle('Quick actions'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 700 ? 4 : 2;
              const spacing = 12.0;
              final width =
                  (constraints.maxWidth - spacing * (columns - 1)) / columns;
              final actions = <(IconData, String, String)>[
                (Icons.add_card_outlined, 'New bill', '/billing'),
                (
                  Icons.event_available_outlined,
                  'Mark attendance',
                  '/attendance'
                ),
                (Icons.receipt_long_outlined, 'Billing history', '/history'),
                if (role == AppRole.owner)
                  (
                    branding.businessType.serviceIcon,
                    'Edit ${terms.servicePluralLower}',
                    '/services'
                  ),
              ];
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final (icon, label, path) in actions)
                    SizedBox(
                      width: width,
                      child: _QuickAction(
                        icon: icon,
                        label: label,
                        onTap: () => context.go(path),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        const SectionTitle('Recent bills'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Card(
            child: w == null
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : w.recent.isEmpty
                    ? EmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: 'No bills yet',
                        message: 'Bills you complete will show up here.',
                        action: FilledButton.icon(
                          onPressed: () => context.go('/billing'),
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Create the first bill'),
                        ),
                      )
                    : Column(
                        children: [
                          for (var i = 0; i < w.recent.length; i++) ...[
                            if (i > 0) const Divider(indent: 16, endIndent: 16),
                            RecentBillTile(bill: w.recent[i]),
                          ],
                        ],
                      ),
          ),
        ),
      ]),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Pressable(
      child: Card(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, color: scheme.primary, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
