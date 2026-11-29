import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../domain/models.dart';

/// Real sales figures from the studio's finalized bills (dashboard and
/// reports). Voided bills are counted separately and never included in
/// revenue; money stays integer minor units throughout.

enum ReportPeriod { today, last7Days, thisMonth, lastMonth, last90Days }

extension ReportPeriodInfo on ReportPeriod {
  String get label => switch (this) {
        ReportPeriod.today => 'Today',
        ReportPeriod.last7Days => 'Last 7 days',
        ReportPeriod.thisMonth => 'This month',
        ReportPeriod.lastMonth => 'Last month',
        ReportPeriod.last90Days => 'Last 90 days',
      };

  /// [from, to) in device-local time.
  (DateTime, DateTime) range([DateTime? now]) {
    final n = now ?? DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final tomorrow = DateTime(n.year, n.month, n.day + 1);
    return switch (this) {
      ReportPeriod.today => (today, tomorrow),
      ReportPeriod.last7Days => (DateTime(n.year, n.month, n.day - 6), tomorrow),
      ReportPeriod.thisMonth => (DateTime(n.year, n.month), tomorrow),
      ReportPeriod.lastMonth => (
          DateTime(n.year, n.month - 1),
          DateTime(n.year, n.month),
        ),
      ReportPeriod.last90Days => (
          DateTime(n.year, n.month, n.day - 89),
          tomorrow,
        ),
    };
  }
}

@immutable
class RankedRow {
  const RankedRow({
    required this.label,
    required this.count,
    required this.amountPaise,
  });

  final String label;
  final int count;
  final int amountPaise;
}

@immutable
class DayTotal {
  const DayTotal(this.day, this.amountPaise, this.bills);

  final DateTime day;
  final int amountPaise;
  final int bills;
}

@immutable
class SalesSummary {
  const SalesSummary({
    required this.from,
    required this.to,
    required this.revenuePaise,
    required this.billCount,
    required this.voidedCount,
    required this.taxPaise,
    required this.discountPaise,
    required this.confirmedPaise,
    required this.pendingPaise,
    required this.uniqueCustomers,
    required this.byMethod,
    required this.topServices,
    required this.byStaff,
    required this.daily,
    required this.recent,
  });

  final DateTime from;
  final DateTime to;

  /// Sum of finalized (not voided) bill totals.
  final int revenuePaise;
  final int billCount;
  final int voidedCount;
  final int taxPaise;
  final int discountPaise;

  /// Payments confirmed (manually or by a provider) vs still pending.
  final int confirmedPaise;
  final int pendingPaise;
  final int uniqueCustomers;

  /// Recorded payment amounts by method.
  final Map<PaymentMethod, int> byMethod;
  final List<RankedRow> topServices;
  final List<RankedRow> byStaff;

  /// One entry per calendar day in the range (zero days included).
  final List<DayTotal> daily;
  final List<FinalizedBill> recent;

  int get averagePaise => billCount == 0 ? 0 : revenuePaise ~/ billCount;

  bool get isEmpty => billCount == 0 && voidedCount == 0;
}

/// Pure aggregation — unit-testable without a database.
SalesSummary summarizeBills(
  List<FinalizedBill> bills, {
  required DateTime from,
  required DateTime to,
  int recentCount = 6,
}) {
  var revenue = 0;
  var count = 0;
  var voided = 0;
  var tax = 0;
  var discount = 0;
  var confirmed = 0;
  var pending = 0;
  final customers = <String>{};
  final byMethod = <PaymentMethod, int>{};
  final services = <String, (int, int)>{};
  final staff = <String, (int, int)>{};
  final perDay = <DateTime, (int, int)>{};
  final active = <FinalizedBill>[];

  for (final bill in bills) {
    if (bill.status == FinalizedBillStatus.voided) {
      voided++;
      continue;
    }
    active.add(bill);
    count++;
    revenue += bill.totalPaise;
    tax += bill.taxPaise;
    discount += bill.discountPaise;
    final key = bill.customerPhone.isNotEmpty
        ? bill.customerPhone
        : bill.customerName.trim().toLowerCase();
    if (key.isNotEmpty) customers.add(key);
    for (final p in bill.payments) {
      byMethod[p.method] = (byMethod[p.method] ?? 0) + p.amountPaise;
      if (p.status == PaymentStatus.pending) {
        pending += p.amountPaise;
      } else {
        confirmed += p.amountPaise;
      }
    }
    for (final line in bill.lines) {
      final prev = services[line.serviceName] ?? (0, 0);
      services[line.serviceName] =
          (prev.$1 + line.quantity, prev.$2 + line.lineTotalPaise);
      final who = line.employeeName ?? bill.billingEmployeeName;
      if (who != null && who.isNotEmpty) {
        final s = staff[who] ?? (0, 0);
        staff[who] = (s.$1 + line.quantity, s.$2 + line.lineTotalPaise);
      }
    }
    final local = bill.createdAt.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    final d = perDay[day] ?? (0, 0);
    perDay[day] = (d.$1 + bill.totalPaise, d.$2 + 1);
  }

  List<RankedRow> rank(Map<String, (int, int)> map) {
    final rows = [
      for (final e in map.entries)
        RankedRow(label: e.key, count: e.value.$1, amountPaise: e.value.$2),
    ]..sort((a, b) {
        final byAmount = b.amountPaise.compareTo(a.amountPaise);
        return byAmount != 0 ? byAmount : b.count.compareTo(a.count);
      });
    return rows;
  }

  final daily = <DayTotal>[];
  var cursor = DateTime(from.year, from.month, from.day);
  final end = DateTime(to.year, to.month, to.day);
  var guard = 0;
  while (cursor.isBefore(end) && guard < 400) {
    final d = perDay[cursor] ?? (0, 0);
    daily.add(DayTotal(cursor, d.$1, d.$2));
    cursor = DateTime(cursor.year, cursor.month, cursor.day + 1);
    guard++;
  }

  active.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return SalesSummary(
    from: from,
    to: to,
    revenuePaise: revenue,
    billCount: count,
    voidedCount: voided,
    taxPaise: tax,
    discountPaise: discount,
    confirmedPaise: confirmed,
    pendingPaise: pending,
    uniqueCustomers: customers.length,
    byMethod: byMethod,
    topServices: rank(services),
    byStaff: rank(staff),
    daily: daily,
    recent: active.take(recentCount).toList(),
  );
}

/// Bumped whenever bills change (finalize, void, payment confirmation)
/// so dashboards and reports re-read. History refreshes also bump it.
final salesRevisionProvider = StateProvider<int>((ref) => 0);

final salesSummaryProvider =
    FutureProvider.autoDispose.family<SalesSummary, ReportPeriod>(
  (ref, period) async {
    ref.watch(salesRevisionProvider);
    // Re-read when history reloads (it refreshes after every billing
    // mutation).
    ref.watch(billingHistoryProvider.select((h) => h.bills));
    final (from, to) = period.range();
    final bills = await ref.watch(billingRepositoryProvider).listBills(
          from: from,
          to: to,
          limit: 20000,
        );
    return summarizeBills(bills, from: from, to: to);
  },
);
