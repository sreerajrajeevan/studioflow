import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/motion_kit.dart';
import '../../core/theme.dart';
import '../../domain/models.dart';
import '../billing/invoice_detail_screen.dart';
import 'report_data.dart';

/// Responsive grid of KPI cards: 4 across on wide screens, 2 on phones.
class StatGrid extends StatelessWidget {
  const StatGrid({super.key, required this.children, this.maxColumns = 4});

  final List<Widget> children;
  final int maxColumns;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        var columns = constraints.maxWidth >= 900
            ? 4
            : constraints.maxWidth >= 300
                ? 2
                : 1;
        if (columns > maxColumns) columns = maxColumns;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            mainAxisExtent: 148,
          ),
          itemCount: children.length,
          itemBuilder: (context, i) => children[i],
        );
      },
    );
  }
}

/// Daily revenue as simple rounded bars with weekday/date labels.
class RevenueBars extends StatelessWidget {
  const RevenueBars({super.key, required this.days, this.height = 160});

  final List<DayTotal> days;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (days.isEmpty) return SizedBox(height: height);
    final max = days
        .map((d) => d.amountPaise)
        .fold<int>(0, (a, b) => a > b ? a : b);
    final today = DateTime.now();
    final many = days.length > 14;
    const labelHeight = 20.0;
    final barArea = height - labelHeight - 6;
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < days.length; i++)
            Expanded(
              child: Tooltip(
                message: '${formatShortDate(days[i].day)} · '
                    '${inr(days[i].amountPaise)} · ${days[i].bills} bills',
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: many ? 1 : 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      // Bars rise from the baseline, left to right.
                      GrowIn(
                        index: i,
                        builder: (context, grow) => Container(
                          height: max == 0
                              ? 4
                              : (days[i].amountPaise / max * barArea * grow)
                                  .clamp(4.0, barArea),
                          decoration: BoxDecoration(
                            color: _isSameDay(days[i].day, today)
                                ? scheme.primary
                                : scheme.primary.withValues(alpha: 0.35),
                            borderRadius:
                                BorderRadius.circular(many ? 3 : 8),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        height: labelHeight,
                        child: many
                            ? (i % 7 == 0
                                ? FittedBox(
                                    child: Text(
                                      formatShortDate(days[i].day),
                                      style: theme.textTheme.labelSmall,
                                    ),
                                  )
                                : null)
                            : FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  days.length <= 7
                                      ? formatWeekday(days[i].day)
                                      : '${days[i].day.day}',
                                  style: theme.textTheme.labelSmall,
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

/// Horizontal ranked bars ("top services", "by team member").
class RankedBars extends StatelessWidget {
  const RankedBars({
    super.key,
    required this.rows,
    this.limit = 6,
    this.countLabel = 'sold',
  });

  final List<RankedRow> rows;
  final int limit;
  final String countLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shown = rows.take(limit).toList();
    final max = shown.isEmpty
        ? 0
        : shown.map((r) => r.amountPaise).reduce((a, b) => a > b ? a : b);
    return Column(
      children: [
        for (var i = 0; i < shown.length; i++) ...[
          if (i > 0) const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  shown[i].label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                inr(shown[i].amountPaise),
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
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  // Tracks fill in, one after another.
                  child: GrowIn(
                    index: i,
                    fraction: max == 0 ? 0 : shown[i].amountPaise / max,
                    builder: (context, value) => LinearProgressIndicator(
                      value: value,
                      minHeight: 8,
                      backgroundColor: scheme.surfaceContainerHighest,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 64,
                child: Text(
                  '${shown[i].count} $countLabel',
                  textAlign: TextAlign.right,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Small coloured status label.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    required this.background,
  });

  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              letterSpacing: 0.2,
            ),
      ),
    );
  }
}

/// The pill for a bill's payment state.
StatusPill billStatusPill(BuildContext context, FinalizedBill bill) {
  final scheme = Theme.of(context).colorScheme;
  final palette = AppPalette.of(context);
  if (bill.status == FinalizedBillStatus.voided) {
    return StatusPill(
      label: 'Voided',
      color: scheme.onErrorContainer,
      background: scheme.errorContainer,
    );
  }
  return switch (bill.paymentStatus) {
    PaymentStatus.pending => StatusPill(
        label: 'Pending',
        color: palette.warning,
        background: palette.warningContainer,
      ),
    PaymentStatus.confirmedManual => StatusPill(
        label: 'Paid',
        color: palette.success,
        background: palette.successContainer,
      ),
    PaymentStatus.verifiedProvider => StatusPill(
        label: 'Verified',
        color: palette.success,
        background: palette.successContainer,
      ),
  };
}

/// A compact bill row: initials avatar, customer & items, total, status.
class RecentBillTile extends StatelessWidget {
  const RecentBillTile({super.key, required this.bill});

  final FinalizedBill bill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final voided = bill.status == FinalizedBillStatus.voided;
    final who = bill.customerName.trim().isEmpty
        ? bill.provisionalRef
        : bill.customerName.trim();
    final initials = who
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();
    final items = bill.lines.map((l) => l.serviceName).toSet().join(', ');
    final local = bill.finalizedAt.toLocal();
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: CircleAvatar(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
        child: Text(
          initials.isEmpty ? '#' : initials,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      title: Text(
        who,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleSmall?.copyWith(
          decoration: voided ? TextDecoration.lineThrough : null,
        ),
      ),
      subtitle: Text(
        '${formatShortDate(local)} ${formatTime(local)} · $items',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            inr(bill.totalPaise),
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 3),
          billStatusPill(context, bill),
        ],
      ),
      // The row grows into the invoice (and shrinks back on close).
      onTap: () => openFromCard<void>(
        context,
        builder: (_) => InvoiceDetailScreen(billId: bill.id),
      ),
    );
  }
}
