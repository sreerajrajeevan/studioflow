import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../branding/advance_policy.dart';
import '../../core/format.dart';
import '../../core/money.dart' show newDraftId;
import '../../core/price_parse.dart';
import '../../data/monthly_pay.dart';
import '../../data/providers.dart';
import '../../data/cloud/push_service.dart';
import '../../data/cloud/sync_controller.dart';
import '../../domain/models.dart';
import '../shared/sample_badge.dart';
import 'daily_pay_widgets.dart';

final monthlyBalancesProvider = StreamProvider.autoDispose
    .family<List<MonthlyBalance>, int>((ref, period) {
      final repo = ref.watch(monthlyPayRepositoryProvider);
      return repo?.watchBalances(period) ?? Stream.value(const []);
    });
final monthlyEntriesProvider = StreamProvider.autoDispose
    .family<List<PayEntry>, int>((ref, period) {
      final repo = ref.watch(monthlyPayRepositoryProvider);
      return repo?.watchEntries(period: period) ?? Stream.value(const []);
    });
final salaryInboxProvider = StreamProvider.autoDispose<List<PayEntry>>((ref) {
  return ref.watch(monthlyPayRepositoryProvider)?.watchEntries() ??
      Stream.value(const []);
});
final salaryInboxReadProvider = FutureProvider<DateTime?>((ref) async {
  final studioId = ref.watch(monthlyPayRepositoryProvider)?.studioId;
  if (studioId == null) return null;
  return ref.read(cloudStoreProvider).salaryInboxRead(studioId);
});
final unreadSalaryActivityProvider = Provider<int>((ref) {
  if (ref.watch(roleProvider) != AppRole.owner ||
      ref.watch(monthlyPayRepositoryProvider) == null)
    return 0;
  final seen = ref.watch(salaryInboxReadProvider).valueOrNull;
  return (ref.watch(salaryInboxProvider).valueOrNull ?? [])
      .where(
        (e) =>
            e.data['source'] == 'STAFF' &&
            e.updated != null &&
            (seen == null || e.updated!.isAfter(seen)),
      )
      .length;
});

final pendingSalaryRequestsProvider = Provider<int>(
  (ref) => (ref.watch(salaryInboxProvider).valueOrNull ?? [])
      .where((e) => e.pending)
      .length,
);

String payEntryLabel(PayEntry e) => switch (e.kind) {
  'base' => 'Monthly salary set',
  'bonus' => 'Bonus added',
  'deduction' => 'Deduction added',
  'payment' => 'Salary payment',
  'overtime' =>
    e.pending
        ? 'Overtime request'
        : e.status == 'APPROVED'
        ? 'Overtime approved'
        : 'Overtime declined',
  _ =>
    e.pending
        ? 'Advance request'
        : e.status == 'DECLINED'
        ? 'Advance declined'
        : e.data['automatic'] == true
        ? 'Advance taken · auto approved'
        : 'Advance paid',
};

class MonthlySalaryScreen extends ConsumerStatefulWidget {
  const MonthlySalaryScreen({
    super.key,
    this.requests = false,
    this.staff = false,
  });
  final bool requests, staff;
  @override
  ConsumerState<MonthlySalaryScreen> createState() =>
      _MonthlySalaryScreenState();
}

class _MonthlySalaryScreenState extends ConsumerState<MonthlySalaryScreen> {
  int _period = payPeriod();
  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(monthlyPayRepositoryProvider);
    if (repo == null)
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ScreenHeader(
              title: 'Salary',
              subtitle: 'Sign in to your studio to share salary balances and requests.',
            ),
            Text('Open Settings → Account & phones to connect this phone.'),
          ],
        ),
      );
    final balances = ref.watch(monthlyBalancesProvider(_period));
    final entries = ref.watch(monthlyEntriesProvider(_period));
    final allEmployees = ref.watch(employeesAdminProvider);
    final employees = allEmployees
        .where(
          (e) =>
              (e.isActive ||
                  (balances.valueOrNull ?? []).any(
                    (b) => b.employeeId == e.id,
                  )) &&
              (!widget.staff || e.id == repo.employeeId),
        )
        .toList();
    final policy = ref.watch(brandingProvider).advancePolicy;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        ScreenHeader(
          title: widget.staff
              ? 'My salary'
              : widget.requests
              ? 'Salary requests'
              : 'Salary',
          subtitle: widget.staff
              ? 'Daily earnings, advances and monthly payments.'
              : 'Daily wages and incentives, paid monthly.',
          padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
          trailing: widget.staff
              ? null
              : IconButton(
                  tooltip: 'Salary activity',
                  onPressed: () => context.push('/salary/activity'),
                  icon: const Icon(Icons.notifications_outlined),
                ),
        ),
        Row(
          children: [
            IconButton(
              tooltip: 'Previous month',
              icon: const Icon(Icons.chevron_left),
              onPressed: () =>
                  setState(() => _period = shiftPayPeriod(_period, -1)),
            ),
            Expanded(
              child: Text(
                payPeriodLabel(_period),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            IconButton(
              tooltip: 'Next month',
              icon: const Icon(Icons.chevron_right),
              onPressed: () =>
                  setState(() => _period = shiftPayPeriod(_period, 1)),
            ),
          ],
        ),
        if (balances.hasError || entries.hasError)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Could not load shared salary records. Check the connection and try again.',
                  ),
                  TextButton(
                    onPressed: () {
                      ref.invalidate(monthlyBalancesProvider(_period));
                      ref.invalidate(monthlyEntriesProvider(_period));
                    },
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        if (balances.isLoading || entries.isLoading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (entries.hasValue && !widget.staff && widget.requests) ...[
          for (final request in entries.value!.where((e) => e.pending))
            _RequestCard(
              entry: request,
              onDecision: (yes) => _decide(request, yes),
            ),
          if (widget.requests && !entries.value!.any((e) => e.pending))
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text('No requests waiting for you.'),
            ),
        ],
        if (balances.hasValue && entries.hasValue) ...[
          if (employees.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Add employees in Manage team, then choose their daily pay grade here.',
              ),
            ),
          if (!widget.staff &&
              !widget.requests &&
              entries.value!.any((a) => a.pending))
            Card(
              child: ListTile(
                leading: const Icon(Icons.pending_actions),
                title: const Text('Salary requests waiting'),
                subtitle: Text(
                  '${entries.value!.where((a) => a.pending).length} requests to review',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/advances'),
              ),
            ),
          for (final e in employees)
            widget.staff
                ? _employeeCard(
                    e,
                    balances.value!
                        .where((b) => b.employeeId == e.id)
                        .firstOrNull,
                    entries.value!.where((a) => a.employeeId == e.id).toList(),
                    policy,
                  )
                : _employeeSummary(
                    e,
                    balances.value!
                        .where((b) => b.employeeId == e.id)
                        .firstOrNull,
                    policy,
                  ),
        ],
        if (!widget.staff) ExpansionTile(title:const Text('Salary settings'),children:[
          const GroomingRateSettings(),
          if (widget.requests)
            const Text(
              'Approve requests only after reviewing them. Pending advances do not reduce salary until paid.',
            ),
          ExpansionTile(
            title: const Text('Advance settings'),
            subtitle: Text(
              policy.approval == AdvanceApproval.automatic
                  ? 'Auto approval · owner is notified'
                  : 'Owner approves each advance',
            ),
            children: [
              const SalaryPhoneNotifications(),
              SwitchListTile(
                title: const Text('Allow employee advance requests'),
                value: policy.staffCanRequest,
                onChanged: (v) =>
                    _savePolicy(policy.copyWith(staffCanRequest: v)),
              ),
              SwitchListTile(
                title: const Text('Auto approve advances'),
                subtitle: const Text(
                  'Employees record money taken within their limit. Every entry reduces salary and appears in your activity inbox.',
                ),
                value: policy.approval == AdvanceApproval.automatic,
                onChanged: (v) => _savePolicy(
                  policy.copyWith(
                    approval: v
                        ? AdvanceApproval.automatic
                        : AdvanceApproval.ownerApproves,
                  ),
                ),
              ),
              ListTile(
                title: const Text('Monthly advance limit'),
                subtitle: const Text(
                  'Percentage of salary plus approved bonuses, after deductions',
                ),
                trailing: DropdownButton<int>(
                  value: policy.limitPercent,
                  items: {25, 50, 75, 100, policy.limitPercent}
                      .toList()
                      .map(
                        (n) => DropdownMenuItem(value: n, child: Text('$n%')),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null)
                      _savePolicy(policy.copyWith(limitPercent: v));
                  },
                ),
              ),
              ListTile(
                title: const Text('Daily advance limit'),
                subtitle: Text(
                  policy.dailyLimitPaise == 0
                      ? 'No daily limit'
                      : inr(policy.dailyLimitPaise),
                ),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _dailyLimit(policy),
              ),
            ],
          ),
        ]),
        if (widget.staff)
          TextButton.icon(
            onPressed: _signOut,
            icon: const Icon(Icons.logout),
            label: const Text('Sign out of this phone'),
          ),
        if (!widget.staff)
          TextButton(
            onPressed: () => context.push('/salary/earlier'),
            child: const Text('Earlier payroll records'),
          ),
      ],
    );
  }

  Future<void> _signOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Sign out of this phone?'),
        content: const Text('You can sign in again with Google.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(cloudProvider.notifier).signOut();
    ref.read(setupRequiredProvider.notifier).state = true;
    if (mounted) context.go('/setup');
  }

  void _savePolicy(AdvancePolicy policy) {
    final branding = ref.read(brandingProvider);
    ref.read(brandingProvider.notifier).state = branding.copyWith(
      advancePolicy: policy,
    );
  }

  Future<void> _dailyLimit(AdvancePolicy policy) async {
    final amount = TextEditingController(
      text: (policy.dailyLimitPaise ~/ 100).toString(),
    );
    final result = await showDialog<int>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Daily advance limit'),
        content: TextField(
          controller: amount,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Amount',
            helperText: '0 means no daily limit',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final n = parseInrToPaise(amount.text);
              if (n != null && n >= 0) Navigator.pop(d, n);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    amount.dispose();
    if (result != null) _savePolicy(policy.copyWith(dailyLimitPaise: result));
  }

  Widget _employeeSummary(
    Employee employee,
    MonthlyBalance? saved,
    AdvancePolicy policy,
  ) {
    final b =
        saved ??
        MonthlyBalance(
          employeeId: employee.id,
          period: _period,
          daily: (ref.watch(paySetupsProvider).valueOrNull ?? {}).containsKey(
            employee.id,
          ),
          base:
              !(ref.watch(paySetupsProvider).valueOrNull ?? {}).containsKey(
                    employee.id,
                  ) &&
                  employee.salaryType == SalaryType.monthly
              ? employee.monthlySalaryPaise
              : 0,
        );
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(employee.name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(b.daily ? 'Earned this month' : 'Monthly salary'),
                      Text(inr(b.base)),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(b.balance < 0 ? 'Overpaid' : 'Salary balance'),
                      Text(
                        inr(b.balance.abs()),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (!widget.staff)
              DailyPaySetupButton(employee: employee, period: _period),
            const SizedBox(height: 8),
            Text('Advances: ${inr(b.advances)} · Paid: ${inr(b.paid)}'),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => SafeArea(
                  child: FractionallySizedBox(
                    heightFactor: 0.9,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: Consumer(
                        builder: (context, watch, _) {
                          final live =
                              watch
                                  .watch(monthlyBalancesProvider(_period))
                                  .valueOrNull ??
                              [];
                          final history =
                              watch
                                  .watch(monthlyEntriesProvider(_period))
                                  .valueOrNull ??
                              [];
                          return _employeeCard(
                            employee,
                            live
                                .where((b) => b.employeeId == employee.id)
                                .firstOrNull,
                            history
                                .where((a) => a.employeeId == employee.id)
                                .toList(),
                            policy,
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              child: const Text('View salary'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _employeeCard(
    Employee e,
    MonthlyBalance? saved,
    List<PayEntry> entries,
    AdvancePolicy policy,
  ) {
    final b =
        saved ??
        MonthlyBalance(
          employeeId: e.id,
          period: _period,
          daily: (ref.watch(paySetupsProvider).valueOrNull ?? {}).containsKey(
            e.id,
          ),
          base:
              !(ref.watch(paySetupsProvider).valueOrNull ?? {}).containsKey(
                    e.id,
                  ) &&
                  e.salaryType == SalaryType.monthly
              ? e.monthlySalaryPaise
              : 0,
        );
    final allowed = b.allowance(policy, payDay());
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(e.name, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            if (b.daily) ...[
              _money('Daily wages', b.earned['wage'] ?? 0),
              _money('Sales incentives', b.earned['incentive'] ?? 0),
              _money('Grooming fees', b.earned['grooming'] ?? 0),
              _money('Travel reimbursement', b.earned['travel'] ?? 0),
              _money('Extra time (grooming)', b.earned['extraTime'] ?? 0),
              _money('Total earned this month', b.base),
              DailyPayBreakdown(employeeId: e.id, period: _period),
            ] else
              _money('Monthly salary', b.base),
            _money('Bonus & approved overtime', b.bonus),
            _money('Deductions', -b.deductions),
            _money('Advances paid', -b.advances),
            _money('Salary already paid', -b.paid),
            const Divider(),
            _money(
              b.balance < 0 ? 'Overpaid' : 'Salary balance',
              b.balance.abs(),
              strong: true,
            ),
            if (b.pending > 0)
              Text('${inr(b.pending)} requested · waiting for approval'),
            if (widget.staff) ...[
              const SizedBox(height: 8),
              Text('Available advance: ${inr(allowed)}'),
              if (_period == payPeriod())
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (policy.staffCanRequest)
                      FilledButton(
                        onPressed: b.base > 0 && allowed > 0
                            ? () => _entry(
                                e,
                                'advance',
                                title:
                                    policy.approval == AdvanceApproval.automatic
                                    ? 'Record advance taken'
                                    : 'Request an advance',
                                hint:
                                    policy.approval == AdvanceApproval.automatic
                                    ? 'Only record money you have received. It is deducted immediately and the owner is notified.'
                                    : 'The owner reviews this before it is paid.',
                              )
                            : null,
                        child: Text(
                          policy.approval == AdvanceApproval.automatic
                              ? 'Take advance'
                              : 'Request advance',
                        ),
                      ),
                    OutlinedButton(
                      onPressed: b.base > 0
                          ? () => _entry(
                              e,
                              'overtime',
                              title: 'Request overtime pay',
                              hint: 'Add the extra pay amount and explain the overtime worked. Salary increases only after owner approval.',
                            )
                          : null,
                      child: const Text('Request overtime pay'),
                    ),
                  ],
                ),
            ] else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: b.balance > 0
                        ? () => _entry(
                            e,
                            'payment',
                            title: 'Record salary payment',
                            hint: 'Record only money already given to this employee.',
                          )
                        : null,
                    child: const Text('Pay salary'),
                  ),
                  OutlinedButton(
                    onPressed: () => _entry(
                      e,
                      'bonus',
                      title: 'Add bonus or overtime',
                      hint: 'This adds to the employee’s salary balance.',
                    ),
                    child: const Text('Add bonus / overtime'),
                  ),
                  TextButton(
                    onPressed: () => _entry(
                      e,
                      'advance',
                      title: 'Record advance paid',
                      hint: 'Confirm the money has already been given. It will be deducted from salary.',
                    ),
                    child: const Text('Give advance'),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Salary options',
                    onSelected: (type) => _entry(
                      e,
                      type,
                      title: type == 'base'
                          ? 'Set this month’s salary'
                          : 'Add a deduction',
                      hint: type == 'base'
                          ? 'This sets the agreed salary for the selected month. Attendance will not change it.'
                          : 'Explain why this amount is deducted.',
                    ),
                    itemBuilder: (_) => [
                      if (!b.daily &&
                          !((ref.read(paySetupsProvider).valueOrNull ?? {})
                              .containsKey(e.id)))
                        const PopupMenuItem(
                          value: 'base',
                          child: Text('Set monthly salary'),
                        ),
                      const PopupMenuItem(
                        value: 'deduction',
                        child: Text('Add deduction'),
                      ),
                    ],
                  ),
                ],
              ),
            if (entries.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Payment & request history'),
                children: [
                  for (final a in entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${payEntryLabel(a)} · ${inr(a.amount)}'),
                      subtitle: Text(
                        '${a.reason}\n${a.status.toLowerCase()}${['advance', 'payment'].contains(a.kind) && a.status == 'APPROVED' ? ' · ${a.data['method']}' : ''}',
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _money(String label, int amount, {bool strong = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(
          inr(amount),
          style: strong ? Theme.of(context).textTheme.titleLarge : null,
        ),
      ],
    ),
  );
  Future<void> _entry(
    Employee employee,
    String type, {
    required String title,
    required String hint,
  }) async {
    final repo = ref.read(monthlyPayRepositoryProvider)!;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PayEntryForm(
        title: title,
        hint: hint,
        requireMethod: ['advance', 'payment'].contains(type),
        onSave: (id, amount, reason, method) => repo.record(
          id: id,
          employeeId: employee.id,
          period: _period,
          type: type,
          amount: amount,
          reason: reason,
          method: method,
        ),
      ),
    );
  }

  Future<void> _decide(PayEntry entry, bool approve) async {
    var method = 'cash';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (d, setDialog) => AlertDialog(
          title: Text(
            approve
                ? (entry.kind == 'advance'
                      ? 'Approve & record advance paid?'
                      : 'Approve overtime pay?')
                : 'Decline this request?',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${entry.employeeName} · ${inr(entry.amount)}\n${entry.reason}\n\n${approve ? (entry.kind == 'advance' ? 'Confirm you have given this amount to the employee. It will be deducted from salary.' : 'This amount will be added to the employee’s salary.') : 'No money will be added or deducted.'}',
              ),
              if (approve && entry.kind == 'advance')
                DropdownButtonFormField<String>(
                  initialValue: method,
                  decoration: const InputDecoration(
                    labelText: 'Payment method',
                  ),
                  items: const [
                    DropdownMenuItem(value: 'cash', child: Text('Cash')),
                    DropdownMenuItem(value: 'upi', child: Text('UPI')),
                    DropdownMenuItem(value: 'other', child: Text('Other')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialog(() => method = v);
                  },
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: Text(approve ? 'Confirm' : 'Decline'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    try {
      await ref
          .read(monthlyPayRepositoryProvider)!
          .record(
            employeeId: entry.employeeId,
            period: entry.period,
            type: entry.kind,
            amount: entry.amount,
            reason: entry.reason,
            decision: entry,
            approve: approve,
            method: method,
          );
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not save: $e')));
    }
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({required this.entry, required this.onDecision});
  final PayEntry entry;
  final void Function(bool) onDecision;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${entry.employeeName} · ${payEntryLabel(entry)}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            inr(entry.amount),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text(entry.reason),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: () => onDecision(true),
                child: Text(
                  entry.kind == 'advance'
                      ? 'Approve & mark paid'
                      : 'Approve overtime',
                ),
              ),
              TextButton(
                onPressed: () => onDecision(false),
                child: const Text('Decline'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _PayEntryForm extends StatefulWidget {
  const _PayEntryForm({
    required this.title,
    required this.hint,
    required this.requireMethod,
    required this.onSave,
  });
  final String title, hint;
  final bool requireMethod;
  final Future<void> Function(String, int, String, String) onSave;
  @override
  State<_PayEntryForm> createState() => _PayEntryFormState();
}

class _PayEntryFormState extends State<_PayEntryForm> {
  final _amount = TextEditingController(), _reason = TextEditingController();
  final _id = 'salary_${newDraftId()}';
  bool _busy = false;
  String? _error;
  String _method = 'cash';
  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      20,
      20,
      20,
      MediaQuery.viewInsetsOf(context).bottom + 24,
    ),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(widget.hint),
          const SizedBox(height: 16),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reason,
            minLines: 2,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Reason / payment note (required)',
            ),
          ),
          if (widget.requireMethod)
            DropdownButtonFormField<String>(
              initialValue: _method,
              decoration: const InputDecoration(labelText: 'Payment method'),
              items: const [
                DropdownMenuItem(value: 'cash', child: Text('Cash')),
                DropdownMenuItem(value: 'upi', child: Text('UPI')),
                DropdownMenuItem(value: 'other', child: Text('Other')),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _method = v);
              },
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(_busy ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    ),
  );
  Future<void> _save() async {
    final amount = parseInrToPaise(_amount.text);
    if (amount == null || amount <= 0 || _reason.text.trim().isEmpty) {
      setState(() => _error = 'Enter an amount and a reason.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(_id, amount, _reason.text.trim(), _method);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not save: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class SalaryActivityScreen extends ConsumerWidget {
  const SalaryActivityScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(salaryInboxProvider);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const ScreenHeader(
          title: 'Salary activity',
          subtitle: 'Advance requests, auto-approved advances and overtime decisions.',
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () async {
              final rows = entries.valueOrNull ?? [];
              final dates =
                  rows.map((e) => e.updated).whereType<DateTime>().toList()
                    ..sort();
              final repo = ref.read(monthlyPayRepositoryProvider);
              if (repo != null && dates.isNotEmpty) {
                await ref
                    .read(cloudStoreProvider)
                    .markSalaryInboxRead(repo.studioId, dates.last);
                ref.invalidate(salaryInboxReadProvider);
              }
            },
            child: const Text('Mark all read'),
          ),
        ),
        ...entries.when(
          data: (rows) => rows.isEmpty
              ? [const Text('No salary activity yet.')]
              : [
                  for (final e in rows)
                    Card(
                      child: ListTile(
                        leading: Icon(
                          e.kind == 'overtime'
                              ? Icons.more_time
                              : Icons.account_balance_wallet_outlined,
                        ),
                        title: Text('${e.employeeName} · ${payEntryLabel(e)}'),
                        subtitle: Text('${inr(e.amount)} · ${e.reason}'),
                        trailing: e.pending
                            ? const Icon(Icons.chevron_right)
                            : null,
                        onTap: () => context.push('/advances'),
                      ),
                    ),
                ],
          loading: () => [const Center(child: CircularProgressIndicator())],
          error: (_, __) => [
            TextButton(
              onPressed: () => ref.invalidate(salaryInboxProvider),
              child: const Text('Could not load activity. Retry'),
            ),
          ],
        ),
      ],
    );
  }
}

class SalaryPhoneNotifications extends ConsumerWidget {
  const SalaryPhoneNotifications({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(pushProvider);
    return SwitchListTile(
      title: const Text('Alerts on this phone'),
      subtitle: Text(
        state.message ??
            (state.phase == PushPhase.unavailable
                ? 'Phone alerts need the notification service to be activated. Your activity inbox remains available.'
                : 'Advance requests, auto approvals and overtime. Allow notifications when Android asks.'),
      ),
      value: state.phase == PushPhase.on,
      onChanged:
          state.phase == PushPhase.busy || state.phase == PushPhase.unavailable
          ? null
          : (on) {
              final controller = ref.read(pushProvider.notifier);
              if (on) {
                controller.enable();
              } else {
                controller.disable();
              }
            },
    );
  }
}
