import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/motion_kit.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import '../billing/invoice_detail_screen.dart';
import '../billing/invoice_document.dart';
import '../reports/report_widgets.dart';
import '../shared/sample_badge.dart';

/// Billing history (Task 3): every finalized invoice on this device,
/// searchable by provisional reference or customer, filterable by date
/// range and payment status. Invoices are never deleted — voided ones
/// stay listed, marked VOIDED.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(billingHistoryProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final history = ref.watch(billingHistoryProvider);
    final notifier = ref.read(billingHistoryProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Billing history', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text(
                'Finalized invoices on this device. Synced bills show '
                'their official invoice number.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('history_search'),
                decoration: const InputDecoration(
                  hintText: 'Search by reference or customer',
                  prefixIcon: Icon(Icons.search),
                  isDense: true,
                ),
                onChanged: (q) => notifier.setFilters(query: q),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('All time'),
                      selected: history.range == HistoryRange.all,
                      onSelected: (_) =>
                          notifier.setFilters(range: HistoryRange.all),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Today'),
                      selected: history.range == HistoryRange.today,
                      onSelected: (_) =>
                          notifier.setFilters(range: HistoryRange.today),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Last 7 days'),
                      selected: history.range == HistoryRange.week,
                      onSelected: (_) =>
                          notifier.setFilters(range: HistoryRange.week),
                    ),
                    const SizedBox(width: 16),
                    ChoiceChip(
                      label: const Text('Payment pending'),
                      selected:
                          history.paymentStatus == PaymentStatus.pending,
                      onSelected: (selected) => selected
                          ? notifier.setFilters(
                              paymentStatus: PaymentStatus.pending)
                          : notifier.setFilters(clearPaymentStatus: true),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Voided'),
                      selected:
                          history.status == FinalizedBillStatus.voided,
                      onSelected: (selected) => selected
                          ? notifier.setFilters(
                              status: FinalizedBillStatus.voided)
                          : notifier.setFilters(clearStatus: true),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: !history.loaded
              ? const Center(child: CircularProgressIndicator())
              : history.bills.isEmpty
                  ? const SingleChildScrollView(
                      child: EmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: 'No invoices match',
                        message: 'Finalized bills will appear here.',
                      ),
                    )
                  : ListView.separated(
                      key: const ValueKey('history_list'),
                      itemCount: history.bills.length,
                      separatorBuilder: (_, __) =>
                          const Divider(indent: 20, endIndent: 20),
                      itemBuilder: (context, index) {
                        final bill = history.bills[index];
                        return Reveal(
                          key: ValueKey('reveal_bill_${bill.id}'),
                          index: index,
                          child: Pressable(
                            scale: 0.98,
                            child: _BillRow(bill: bill),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

class _BillRow extends StatelessWidget {
  const _BillRow({required this.bill});

  final FinalizedBill bill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final voided = bill.status == FinalizedBillStatus.voided;
    final name = bill.customerName.trim();
    final initials = name
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();
    return ListTile(
      key: ValueKey('history_bill_${bill.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      leading: CircleAvatar(
        backgroundColor:
            voided ? scheme.errorContainer : scheme.primaryContainer,
        foregroundColor:
            voided ? scheme.onErrorContainer : scheme.onPrimaryContainer,
        child: initials.isEmpty
            ? const Icon(Icons.receipt_long_outlined, size: 20)
            : Text(
                initials,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
      ),
      title: Text(
        name.isEmpty ? bill.provisionalRef : name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleSmall?.copyWith(
          decoration: voided ? TextDecoration.lineThrough : null,
        ),
      ),
      subtitle: Text(
        '${name.isEmpty ? '' : '${bill.provisionalRef} · '}'
        '${formatInvoiceDateTime(bill.finalizedAt)} · '
        '${bill.lines.length} item${bill.lines.length == 1 ? '' : 's'}',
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
              color: voided ? scheme.onSurfaceVariant : scheme.onSurface,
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
