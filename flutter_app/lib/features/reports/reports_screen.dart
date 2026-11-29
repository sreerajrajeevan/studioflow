import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state.dart';
import '../../branding/studio_branding.dart';
import '../../core/format.dart';
import '../../domain/models.dart';
import '../billing/invoice_document.dart';
import '../shared/sample_badge.dart';
import 'report_data.dart';
import 'report_widgets.dart';

/// Sales reports from the studio's own finalized bills: revenue, bills,
/// average bill, daily trend, best sellers, team performance and how
/// customers pay. Voided bills are excluded from every figure.
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  ReportPeriod _period = ReportPeriod.thisMonth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final terms = ref.watch(termsProvider);
    final summary = ref.watch(salesSummaryProvider(_period));

    return ListView(
      padding: const EdgeInsets.only(bottom: 28),
      children: [
        const ScreenHeader(
          title: 'Reports',
          subtitle: 'Your studio’s sales from finalized bills on this device.',
        ),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            children: [
              for (final p in ReportPeriod.values)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    key: ValueKey('report_period_${p.name}'),
                    label: Text(p.label),
                    selected: _period == p,
                    onSelected: (_) => setState(() => _period = p),
                  ),
                ),
            ],
          ),
        ),
        ...summary.when<List<Widget>>(
          loading: () => const [
            Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: CircularProgressIndicator()),
            ),
          ],
          error: (e, _) => [
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text('Could not load reports. $e'),
            ),
          ],
          data: (s) => _content(context, s, terms),
        ),
        if (summary.hasValue && !summary.value!.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Text(
              '${formatShortDate(summary.value!.from)} – '
              '${formatShortDate(summary.value!.to.subtract(const Duration(days: 1)))}'
              ' · Revenue includes tax and is net of discounts.',
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  List<Widget> _content(
    BuildContext context,
    SalesSummary s,
    StudioTerms terms,
  ) {
    final theme = Theme.of(context);
    if (s.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Card(
            child: EmptyState(
              icon: Icons.insights_outlined,
              title: 'No sales in ${_period.label.toLowerCase()}',
              message: 'Reports fill in automatically as you complete bills.',
            ),
          ),
        ),
      ];
    }
    final methodTotal = s.byMethod.values.fold<int>(0, (a, b) => a + b);
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
        child: StatGrid(
          children: [
            StatCard(
              label: 'Revenue',
              value: inr(s.revenuePaise),
              icon: Icons.payments_outlined,
              caption: s.taxPaise == 0
                  ? null
                  : 'incl. ${inr(s.taxPaise)} tax',
              highlight: true,
            ),
            StatCard(
              label: 'Bills',
              value: '${s.billCount}',
              icon: Icons.receipt_long_outlined,
              caption: s.voidedCount == 0 ? null : '${s.voidedCount} voided',
            ),
            StatCard(
              label: 'Average bill',
              value: inr(s.averagePaise),
              icon: Icons.trending_up_rounded,
            ),
            StatCard(
              label: terms.customerPlural,
              value: '${s.uniqueCustomers}',
              icon: Icons.people_alt_outlined,
              caption: s.discountPaise == 0
                  ? null
                  : '${inr(s.discountPaise)} discounts given',
            ),
          ],
        ),
      ),
      if (s.daily.length > 1) ...[
        const SectionTitle('Daily revenue'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
              child: RevenueBars(days: s.daily, height: 170),
            ),
          ),
        ),
      ],
      LayoutBuilder(
        builder: (context, constraints) {
          final services = _panel(
            context,
            'Top ${terms.servicePluralLower}',
            s.topServices.isEmpty
                ? Text('Nothing sold yet.', style: theme.textTheme.bodySmall)
                : RankedBars(rows: s.topServices),
          );
          final staff = _panel(
            context,
            'By ${terms.staffLower}',
            s.byStaff.isEmpty
                ? Text('No ${terms.staffLower} recorded on bills.',
                    style: theme.textTheme.bodySmall)
                : RankedBars(rows: s.byStaff, countLabel: 'done'),
          );
          if (constraints.maxWidth >= 860) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: services),
                Expanded(child: staff),
              ],
            );
          }
          return Column(children: [services, staff]);
        },
      ),
      _panel(
        context,
        'Payments',
        Column(
          children: [
            for (final method in PaymentMethod.values)
              if ((s.byMethod[method] ?? 0) > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _MethodRow(
                    label: InvoiceDocument.methodLabel(method),
                    amountPaise: s.byMethod[method]!,
                    share: methodTotal == 0
                        ? 0
                        : s.byMethod[method]! / methodTotal,
                  ),
                ),
            const Divider(),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text('Confirmed', style: theme.textTheme.bodyMedium),
                ),
                Text(
                  inr(s.confirmedPaise),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Awaiting confirmation',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                Text(
                  inr(s.pendingPaise),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  Widget _panel(BuildContext context, String title, Widget child) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 16),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _MethodRow extends StatelessWidget {
  const _MethodRow({
    required this.label,
    required this.amountPaise,
    required this.share,
  });

  final String label;
  final int amountPaise;
  final double share;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              '${inr(amountPaise)} · ${(share * 100).round()}%',
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: share,
            minHeight: 8,
            backgroundColor: scheme.surfaceContainerHighest,
            color: scheme.secondary,
          ),
        ),
      ],
    );
  }
}
