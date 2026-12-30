import '../../data/monthly_pay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state.dart';
import '../../branding/advance_policy.dart';
import '../../core/format.dart';
import '../../core/money.dart' show newDraftId;
import '../../core/motion_kit.dart';
import '../../core/price_parse.dart';
import '../../core/studio_time.dart';
import '../../data/advance_service.dart';
import '../../data/cloud/push_service.dart';
import '../../data/cloud/cloud_store.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import '../shared/sample_badge.dart';
import 'advance_widgets.dart';
import '../payroll/monthly_salary_screen.dart';

/// Everything the owner's Advances screen shows.
class _AdvancesData {
  const _AdvancesData({
    required this.pending,
    required this.allowances,
    required this.ledger,
  });

  /// Requests waiting for the owner, oldest first.
  final List<SalaryAdvance> pending;

  /// Each requester's current allowance (context for the decision).
  final Map<String, AdvanceAllowance> allowances;

  /// The selected month's entries (all staff or one), newest first.
  final List<SalaryAdvance> ledger;
}

/// Salary advances, owner side (Task 4 + staff requests).
///
/// - Requests staff made from "My pay" wait at the top with what that
///   person has earned and already taken, to approve (choosing how the
///   money was given) or decline with a reason.
/// - The owner can also give an advance directly.
/// - The ledger is immutable: mistakes are reversed, never edited or
///   deleted. Saving is single-flight and idempotent on the entry id.
/// - The rules for staff advances (on/off, approval, limits) live here.
class AdvancesScreen extends ConsumerStatefulWidget {
  const AdvancesScreen({super.key});

  @override
  ConsumerState<AdvancesScreen> createState() => _AdvancesScreenState();
}

class _AdvancesScreenState extends ConsumerState<AdvancesScreen> {
  String? _employeeId; // the give-an-advance form
  String? _filterEmployeeId; // the ledger: null = everyone
  final TextEditingController _amount = TextEditingController();
  final TextEditingController _notes = TextEditingController();
  AdvanceMethod _method = AdvanceMethod.cash;
  String _dateKey = StudioTime.todayKey();
  String _entryId = _newEntryId();
  bool _saving = false;
  String? _error;
  String? _loadKey;
  Future<_AdvancesData>? _future;

  static String _newEntryId() =>
      'adv_${newDraftId().substring('draft-'.length)}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(employeesAdminProvider.notifier).refresh();
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _notes.dispose();
    super.dispose();
  }

  String get _actor => ref.read(actorProvider);

  void _changed() => ref.read(advancesRevisionProvider.notifier).state++;

  Future<_AdvancesData> _load() async {
    final repo = ref.read(advanceRepositoryProvider);
    final service = ref.read(advanceServiceProvider);
    final policy = ref.read(brandingProvider).advancePolicy;
    final pending =
        (await repo.listAll(status: AdvanceStatus.pending)).reversed.toList();
    final allowances = <String, AdvanceAllowance>{};
    for (final id in {for (final p in pending) p.employeeId}) {
      allowances[id] = await service.allowanceFor(id, policy);
    }
    final (y, m, _) = StudioTime.parseKey(_dateKey);
    final from = '$y-${m.toString().padLeft(2, '0')}-01';
    final to = StudioTime.dateKeysOfMonth(y, m).last;
    final ledger = _filterEmployeeId == null
        ? await repo.listAll(fromKey: from, toKey: to)
        : await repo.listForEmployee(
            _filterEmployeeId!,
            fromKey: from,
            toKey: to,
          );
    return _AdvancesData(
      pending: pending,
      allowances: allowances,
      ledger: ledger,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (usingFirestore || ref.watch(monthlyPayRepositoryProvider) != null) return const MonthlySalaryScreen(requests: true);
    final theme = Theme.of(context);
    final revision = ref.watch(advancesRevisionProvider);
    final branding = ref.watch(brandingProvider);
    final employees = ref.watch(employeesAdminProvider);
    final active = employees.where((e) => e.isActive).toList();
    final names = {for (final e in employees) e.id: e.name};
    final employeeId =
        _employeeId ?? (active.isNotEmpty ? active.first.id : null);
    final terms = branding.terms;

    final loadKey = '$revision|$_dateKey|$_filterEmployeeId|'
        '${branding.advancePolicy.hashCode}';
    if (loadKey != _loadKey) {
      _loadKey = loadKey;
      _future = _load();
    }
    return FutureBuilder<_AdvancesData>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        return ListView(
          key: const ValueKey('advances_list'),
          padding: const EdgeInsets.only(bottom: 28),
          children: [
            const ScreenHeader(
              title: 'Salary advances',
              subtitle: 'Give an advance or review a request.',
            ),
            if (data != null && data.pending.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
                child: Text(
                  'Waiting for you (${data.pending.length})',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              for (final (i, request) in data.pending.indexed)
                Reveal(
                  key: ValueKey('reveal_request_${request.id}'),
                  index: i,
                  child: _RequestCard(
                    request: request,
                    name: names[request.employeeId] ?? terms.staff,
                    allowance: data.allowances[request.employeeId],
                    onApprove: () => _approve(request, names),
                    onDecline: () => _decline(request, names),
                  ),
                ),
              const SizedBox(height: 8),
            ],
            _giveForm(context, active, employeeId, terms.staff),
            const Divider(height: 36),
            _ledgerHeader(context, active, data),
            if (data == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              if (data.ledger.isEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
                  child: Text('No advances in this month.'),
                ),
              ..._ledgerRows(context, data.ledger, names),
            ],
            const Divider(height: 36),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Card(child: ExpansionTile(
                key: const ValueKey('advance_options'),
                title: const Text('Advance settings'),
                subtitle: const Text('Limits, approvals and phone alerts'),
                children: [_PolicyCard(
              policy: branding.advancePolicy,
              lockEnabled: ref.watch(lockEnabledProvider),
              staffWord: terms.staffPlural.toLowerCase(),
              onChanged: (policy) {
                ref.read(brandingProvider.notifier).state =
                    ref.read(brandingProvider).copyWith(advancePolicy: policy);
              },
            ),],
              )),
            ),
          ],
        );
      },
    );
  }

  Widget _giveForm(
    BuildContext context,
    List<Employee> active,
    String? employeeId,
    String staffWord,
  ) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Give an advance', style: theme.textTheme.titleMedium),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: const ValueKey('advance_employee'),
            initialValue: employeeId,
            decoration: InputDecoration(labelText: staffWord),
            items: [
              for (final e in active)
                DropdownMenuItem(value: e.id, child: Text(e.name)),
            ],
            onChanged: (value) => setState(() => _employeeId = value),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('advance_amount'),
                  controller: _amount,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Amount (${currencySymbol()})',
                    errorText: _error,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(_dateKey),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _MethodPicker(
            value: _method,
            onChanged: (m) => setState(() => _method = m),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notes,
            decoration: const InputDecoration(labelText: 'Notes (optional)'),
          ),
          const SizedBox(height: 14),
          FilledButton(
            key: const ValueKey('save_advance_button'),
            onPressed:
                _saving || employeeId == null ? null : () => _save(employeeId),
            child: Text(_saving ? 'Saving…' : 'Save advance'),
          ),
        ],
      ),
    );
  }

  Widget _ledgerHeader(
    BuildContext context,
    List<Employee> active,
    _AdvancesData? data,
  ) {
    final theme = Theme.of(context);
    final (y, m, _) = StudioTime.parseKey(_dateKey);
    final given =
        data == null ? 0 : data.ledger.fold(0, (sum, e) => sum + e.takenPaise);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${formatMonthName(m)} $y',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Text(
                'Given ${inr(given)}',
                key: const ValueKey('advances_month_total'),
                style: theme.textTheme.titleMedium,
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  key: const ValueKey('ledger_filter_all'),
                  label: const Text('Everyone'),
                  selected: _filterEmployeeId == null,
                  onSelected: (_) => setState(() => _filterEmployeeId = null),
                ),
                for (final e in active) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    key: ValueKey('ledger_filter_${e.id}'),
                    label: Text(e.name),
                    selected: _filterEmployeeId == e.id,
                    onSelected: (_) => setState(() => _filterEmployeeId = e.id),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _ledgerRows(
    BuildContext context,
    List<SalaryAdvance> entries,
    Map<String, String> names,
  ) {
    final reversedIds = {
      for (final e in entries)
        if (e.reversalOfId != null) e.reversalOfId!,
    };
    return [
      for (final (i, entry) in entries.indexed)
        Reveal(
          key: ValueKey('reveal_ledger_${entry.id}'),
          index: i,
          child: ListTile(
            key: ValueKey('ledger_${entry.id}'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            title: Text(
              '${names[entry.employeeId] ?? 'Unknown'} · '
              '${entry.isReversal ? '+ ' : ''}${inr(entry.amountPaise)}',
            ),
            subtitle: Text(
              [
                advanceWhen(entry),
                if (entry.isApproved && !entry.isReversal)
                  entry.method.name.toUpperCase(),
                entry.recordedBy,
                if (entry.decidedBy != null &&
                    entry.decidedBy != entry.recordedBy)
                  '${entry.isApproved ? 'approved' : 'declined'} by '
                      '${entry.decidedBy}',
                if (entry.notes != null && entry.notes!.isNotEmpty)
                  entry.notes!,
                if (entry.decisionNote != null) entry.decisionNote!,
              ].join(' · '),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AdvanceStatusPill(
                  advance: entry,
                  reversed: reversedIds.contains(entry.id),
                ),
                if (entry.isApproved &&
                    !entry.isReversal &&
                    !reversedIds.contains(entry.id))
                  IconButton(
                    key: ValueKey('reverse_${entry.id}'),
                    tooltip: 'Reverse',
                    onPressed: () => _reverse(entry),
                    icon: const Icon(Icons.undo_rounded),
                  ),
              ],
            ),
          ),
        ),
    ];
  }

  Future<void> _pickDate() async {
    final (y, m, d) = StudioTime.parseKey(_dateKey);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(y, m, d),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        _dateKey = StudioTime.dateKeyOf(
          DateTime.utc(picked.year, picked.month, picked.day, 12),
        );
      });
    }
  }

  Future<void> _save(String employeeId) async {
    final paise = parseInrToPaise(_amount.text);
    if (paise == null || paise <= 0) {
      setState(() => _error = 'Enter a valid amount.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(advanceRepositoryProvider).record(
            SalaryAdvance(
              id: _entryId,
              employeeId: employeeId,
              amountPaise: paise,
              businessDateKey: _dateKey,
              recordedAt: DateTime.now(),
              method: _method,
              notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
              recordedBy: _actor,
            ),
          );
      if (!mounted) return;
      setState(() {
        _entryId = _newEntryId(); // next entry gets a fresh id
        _amount.clear();
        _notes.clear();
      });
      _changed();
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not save. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _approve(
    SalaryAdvance request,
    Map<String, String> names,
  ) async {
    final method = await showModalBottomSheet<AdvanceMethod>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ApproveSheet(
        name: names[request.employeeId] ?? 'them',
        amountPaise: request.amountPaise,
      ),
    );
    if (method == null || !mounted) return;
    try {
      final (_, moved) = await ref
          .read(advanceServiceProvider)
          .approve(request, actor: _actor, method: method);
      if (!mounted) return;
      _changed();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            moved
                ? 'Approved. That month is already paid out, so it is '
                    "taken off this month's salary instead."
                : 'Approved · ${inr(request.amountPaise)} given to '
                    '${names[request.employeeId] ?? 'them'}.',
          ),
        ),
      );
    } on StateError catch (e) {
      _changed();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _decline(
    SalaryAdvance request,
    Map<String, String> names,
  ) async {
    // The dialog owns its text field, so nothing is disposed while its
    // closing animation still shows it. Null = cancelled.
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _DeclineDialog(
        title: 'Decline ${inr(request.amountPaise)} for '
            '${names[request.employeeId] ?? 'them'}?',
      ),
    );
    if (text == null || !mounted) return;
    try {
      await ref
          .read(advanceServiceProvider)
          .decline(request, actor: _actor, reason: text);
    } on StateError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    _changed();
  }

  Future<void> _reverse(SalaryAdvance entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Reverse this advance?'),
        content: Text(
          'A reversal entry of ${inr(entry.amountPaise)} will be added. '
          'The original stays in the ledger — nothing is deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm_reverse'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reverse advance'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(advanceRepositoryProvider).reverse(entry.id, actor: _actor);
    _changed();
  }
}

/// A request from "My pay", with the context the owner needs.
class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.request,
    required this.name,
    required this.allowance,
    required this.onApprove,
    required this.onDecline,
  });

  final SalaryAdvance request;
  final String name;
  final AdvanceAllowance? allowance;
  final VoidCallback onApprove;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final a = allowance;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Card(
        key: ValueKey('request_${request.id}'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(name, style: theme.textTheme.titleMedium),
                  ),
                  Text(
                    inr(request.amountPaise),
                    style: theme.textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                [
                  'Asked ${advanceWhen(request)}',
                  if (request.notes != null) '“${request.notes}”',
                ].join(' · '),
                style: theme.textTheme.bodySmall,
              ),
              if (a != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Earned this month ${inr(a.earnedPaise)} · already '
                  'taken ${inr(a.takenPaise)}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: ValueKey('decline_${request.id}'),
                      onPressed: onDecline,
                      child: const Text('Decline'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      key: ValueKey('approve_${request.id}'),
                      onPressed: onApprove,
                      child: const Text('Approve'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeclineDialog extends StatefulWidget {
  const _DeclineDialog({required this.title});

  final String title;

  @override
  State<_DeclineDialog> createState() => _DeclineDialogState();
}

class _DeclineDialogState extends State<_DeclineDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const ValueKey('decline_reason'),
        controller: _reason,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          labelText: 'Reason (they will see it)',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm_decline'),
          onPressed: () => Navigator.of(context).pop(_reason.text),
          child: const Text('Decline'),
        ),
      ],
    );
  }
}

/// "How did you give it?" before an approval is recorded.
class _ApproveSheet extends StatefulWidget {
  const _ApproveSheet({required this.name, required this.amountPaise});

  final String name;
  final int amountPaise;

  @override
  State<_ApproveSheet> createState() => _ApproveSheetState();
}

class _ApproveSheetState extends State<_ApproveSheet> {
  AdvanceMethod _method = AdvanceMethod.cash;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Give ${inr(widget.amountPaise)} to ${widget.name}',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              'Approve once the money is handed over. It is taken off '
              "this month's salary.",
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            _MethodPicker(
              value: _method,
              onChanged: (m) => setState(() => _method = m),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('confirm_approve'),
              onPressed: () => Navigator.of(context).pop(_method),
              child: const Text('Approve · money given'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MethodPicker extends StatelessWidget {
  const _MethodPicker({required this.value, required this.onChanged});

  final AdvanceMethod value;
  final ValueChanged<AdvanceMethod> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<AdvanceMethod>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: AdvanceMethod.cash, label: Text('Cash')),
        ButtonSegment(value: AdvanceMethod.upi, label: Text('UPI')),
        ButtonSegment(value: AdvanceMethod.other, label: Text('Other')),
      ],
      selected: {value},
      onSelectionChanged: (s) => onChanged(s.first),
    );
  }
}

/// The owner's rules for staff advances.
class _PolicyCard extends StatelessWidget {
  const _PolicyCard({
    required this.policy,
    required this.lockEnabled,
    required this.staffWord,
    required this.onChanged,
  });

  final AdvancePolicy policy;
  final bool lockEnabled;
  final String staffWord;
  final ValueChanged<AdvancePolicy> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                key: const ValueKey('policy_staff_can_request'),
                contentPadding: EdgeInsets.zero,
                title: Text(usingFirestore ? 'Let $staffWord request advances' : 'Let $staffWord take advances themselves'),
                subtitle: const Text(
                  usingFirestore ? 'Requests appear here for your approval after sync.' : 'From "My pay", after unlocking with their own PIN.',
                ),
                value: policy.staffCanRequest,
                onChanged: (v) =>
                    onChanged(policy.copyWith(staffCanRequest: v)),
              ),
              if (!lockEnabled && !usingFirestore)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'To use this, set your owner PIN and a PIN for each '
                    'person in Settings → Security. They unlock the app '
                    'with their PIN to see My pay.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (policy.staffCanRequest) ...[
                if (!usingFirestore) SwitchListTile(
                  key: const ValueKey('policy_require_approval'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ask me to approve each advance'),
                  subtitle: Text(
                    policy.approval == AdvanceApproval.ownerApproves
                        ? 'Requests wait for you. Your phone asks you to '
                            'approve or decline.'
                        : 'Off: they take it themselves within the limit. '
                            'Your phone tells you each time, and you can '
                            'reverse it.',
                  ),
                  value: policy.approval == AdvanceApproval.ownerApproves,
                  onChanged: (v) => onChanged(
                    policy.copyWith(
                      approval: v
                          ? AdvanceApproval.ownerApproves
                          : AdvanceApproval.automatic,
                    ),
                  ),
                ),
                if (!usingFirestore) const _NotifyThisPhone(),
                const SizedBox(height: 16),
                Text(
                  'Limit: up to ${policy.limitPercent}% of what they have '
                  'earned so far this month',
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final pct in const [25, 50, 75, 100])
                      ChoiceChip(
                        key: ValueKey('policy_limit_$pct'),
                        label: Text('$pct%'),
                        selected: policy.limitPercent == pct,
                        onSelected: (_) =>
                            onChanged(policy.copyWith(limitPercent: pct)),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                _DailyCapField(
                  key: ValueKey('daily_${policy.dailyLimitPaise}'),
                  paise: policy.dailyLimitPaise,
                  onChanged: (p) =>
                      onChanged(policy.copyWith(dailyLimitPaise: p)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Notify me on this phone" — the owner's phone hears when staff take
/// or ask for an advance, and when a bill has a custom amount line.
class _NotifyThisPhone extends ConsumerWidget {
  const _NotifyThisPhone();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final push = ref.watch(pushProvider);
    final controller = ref.read(pushProvider.notifier);
    final (subtitle, enabled) = switch (push.phase) {
      PushPhase.unavailable => (
          'Phone notifications aren\'t set up in this version of the app '
              '(see docs/NOTIFICATIONS.md). Requests still show on your '
              'dashboard.',
          false,
        ),
      PushPhase.needsCloud => (
          'Sign in to your cloud account on this phone first '
              '(Settings → Cloud), so notifications can reach it.',
          false,
        ),
      PushPhase.busy => ('Just a moment…', false),
      PushPhase.on => (
          'This phone is notified when staff take or ask for an advance, '
              'and when a bill has a custom amount.',
          true,
        ),
      PushPhase.off => (
          'Turn on to get a notification on this phone when staff take or '
              'ask for an advance, and when a bill has a custom amount.',
          true,
        ),
      PushPhase.denied || PushPhase.error => (push.message ?? '', true),
    };
    return SwitchListTile(
      key: const ValueKey('notify_this_phone'),
      contentPadding: EdgeInsets.zero,
      secondary: const Icon(Icons.notifications_active_outlined),
      title: const Text('Notify me on this phone'),
      subtitle: Text(
        subtitle,
        style: push.phase == PushPhase.denied || push.phase == PushPhase.error
            ? theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.error)
            : null,
      ),
      value: push.phase == PushPhase.on,
      onChanged: !enabled
          ? null
          : (v) => v ? controller.enable() : controller.disable(),
    );
  }
}

class _DailyCapField extends StatefulWidget {
  const _DailyCapField(
      {super.key, required this.paise, required this.onChanged});

  final int paise;
  final ValueChanged<int> onChanged;

  @override
  State<_DailyCapField> createState() => _DailyCapFieldState();
}

class _DailyCapFieldState extends State<_DailyCapField> {
  late final TextEditingController _c = TextEditingController(
    text: widget.paise > 0 ? '${widget.paise ~/ 100}' : '',
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _commit() {
    final paise = parseInrToPaise(_c.text) ?? 0;
    if (paise != widget.paise) widget.onChanged(paise < 0 ? 0 : paise);
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (has) {
        if (!has) _commit();
      },
      child: TextField(
        key: const ValueKey('policy_daily_limit'),
        controller: _c,
        keyboardType: TextInputType.number,
        onSubmitted: (_) => _commit(),
        decoration: InputDecoration(
          labelText: 'Most per person per day (${currencySymbol()})',
          helperText: 'Leave empty for no daily limit',
        ),
      ),
    );
  }
}
