import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../branding/brand_logo.dart';
import '../../core/format.dart';
import '../../data/providers.dart';
import '../../data/monthly_pay.dart';
import '../../data/cloud/cloud_store.dart';
import '../payroll/monthly_salary_screen.dart';

/// Daily tasks are visible immediately; New Bill opens the existing flow.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brand = ref.watch(brandingProvider);
    final owner = ref.watch(roleProvider) == AppRole.owner;
    final pending = owner
        ? (usingFirestore
              ? ref.watch(pendingSalaryRequestsProvider)
              : ref.watch(pendingAdvanceCountProvider).valueOrNull ?? 0)
        : 0;
    final pendingLeave = owner ? ref.watch(pendingLeaveCountProvider) : 0;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final actions = <(String, String, IconData, String)>[
      (
        'attendance',
        'Mark attendance',
        Icons.event_available_outlined,
        '/attendance',
      ),
      ('history', 'View bills', Icons.receipt_long_outlined, '/history'),
      if (owner) ...[
        ('team', 'Manage team', Icons.people_outline_rounded, '/employees'),
        (
          'services',
          'Services & prices',
          Icons.content_cut_outlined,
          '/services',
        ),
        (
          'salary',
          'Pay salaries',
          Icons.account_balance_wallet_outlined,
          '/salary',
        ),
        (
          'advances',
          'Salary advances',
          Icons.request_quote_outlined,
          '/advances',
        ),
      ] else
        (
          'pay',
          'My pay & advances',
          Icons.account_balance_wallet_outlined,
          '/my-pay',
        ),
    ];
    return ListView(
      key: const ValueKey('home_tasks'),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        Row(
          children: [
            BrandLogo(branding: brand, size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    brand.businessName,
                    style: theme.textTheme.titleLarge,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    formatLongDate(DateTime.now()),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            if (owner)
              IconButton(
                tooltip: 'Salary activity',
                onPressed: () => context.push('/salary/activity'),
                icon: Badge.count(
                  count: ref.watch(unreadSalaryActivityProvider),
                  isLabelVisible: ref.watch(unreadSalaryActivityProvider) > 0,
                  child: const Icon(Icons.notifications_outlined),
                ),
              ),
            if (owner)
              IconButton(
                key: const ValueKey('home_settings'),
                tooltip: 'Studio settings',
                onPressed: () => context.push('/settings'),
                icon: const Icon(Icons.settings_outlined),
              ),
          ],
        ),
        const SizedBox(height: 24),
        FilledButton(
          key: const ValueKey('home_new_bill_button'),
          onPressed: () => context.push('/billing'),
          style: FilledButton.styleFrom(padding: const EdgeInsets.all(20)),
          child: Row(
            children: [
              const Icon(Icons.add_rounded, size: 28),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'New Bill',
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: scheme.onPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'Start a customer bill',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onPrimary.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_rounded),
            ],
          ),
        ),
        if (ref.watch(monthlyPayRepositoryProvider) != null &&
            (owner || ref.watch(paySetupsProvider).valueOrNull?[ref.watch(monthlyPayRepositoryProvider)!.employeeId]?['groomingEnabled']==true))
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: OutlinedButton.icon(
              onPressed: () => context.push('/grooming'),
              icon: const Icon(Icons.auto_awesome_outlined),
              label: const Text('Grooming bill'),
            ),
          ),
        const SizedBox(height: 20),
        Text('Quick actions', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 780 ? 3 : 2;
            final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final action in actions)
                  SizedBox(
                    width: width,
                    child: _TaskButton(
                      key: ValueKey('home_link_${action.$1}'),
                      label: action.$2,
                      icon: action.$3,
                      badge: switch (action.$1) {
                        'advances' => pending,
                        'attendance' => pendingLeave,
                        _ => 0,
                      },
                      onTap: () => context.push(action.$4),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        ListTile(
          key: const ValueKey('home_link_dashboard'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: const Icon(Icons.insights_outlined),
          title: const Text('Today’s totals'),
          subtitle: const Text('Sales, payments and reports'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/dashboard'),
        ),
      ],
    );
  }
}

class _TaskButton extends StatelessWidget {
  const _TaskButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.badge = 0,
  });
  final String label;
  final IconData icon;
  final int badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 110),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Badge.count(
                  count: badge,
                  isLabelVisible: badge > 0,
                  child: Icon(icon, color: scheme.primary, size: 25),
                ),
                const SizedBox(height: 12),
                Text(
                  label,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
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
