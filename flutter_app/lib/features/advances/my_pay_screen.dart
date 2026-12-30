import '../../data/monthly_pay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../branding/advance_policy.dart';
import '../../core/format.dart';
import '../../core/money.dart' show newDraftId;
import '../../core/motion_kit.dart';
import '../../core/price_parse.dart';
import '../../core/studio_time.dart';
import '../../data/advance_service.dart';
import '../../data/cloud/sync_controller.dart';
import '../../data/cloud/cloud_store.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import '../shared/sample_badge.dart';
import 'advance_widgets.dart';
import '../payroll/monthly_salary_screen.dart';

/// Everything "My pay" shows for the signed-in staff member.
class _MyPayData {
  const _MyPayData(this.allowance, this.entries);
  final AdvanceAllowance allowance;
  final List<SalaryAdvance> entries;
}

/// A staff member's own page: what they have earned this month, what
/// they have taken as advances, and — when the studio allows it — a form
/// to take (or ask for) an advance. Every figure comes from the same
/// rules payroll uses, so what they see is what they will be paid.
class MyPayScreen extends ConsumerStatefulWidget {
  const MyPayScreen({super.key});

  @override
  ConsumerState<MyPayScreen> createState() => _MyPayScreenState();
}

class _MyPayScreenState extends ConsumerState<MyPayScreen> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _requestId = _newRequestId();
  String? _error;
  String? _loadKey;
  Future<_MyPayData>? _future;

  static String _newRequestId() =>
      'adv_${newDraftId().substring('draft-'.length)}';

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  AdvancePolicy get _policy {
    final policy = ref.read(brandingProvider).advancePolicy;
    return ref.read(cloudProvider).account?.serverUrl == firebaseEndpoint
        ? policy.copyWith(approval: AdvanceApproval.ownerApproves) : policy;
  }

  Future<_MyPayData> _load(String employeeId) async {
    final policy = _policy;
    final allowance =
        await ref.read(advanceServiceProvider).allowanceFor(employeeId, policy);
    final today = StudioTime.todayKey();
    final entries = await ref.read(advanceRepositoryProvider).listForEmployee(
          employeeId,
          fromKey: '${today.substring(0, 7)}-01',
        );
    return _MyPayData(allowance, entries);
  }

  @override
  Widget build(BuildContext context) {
    if (usingFirestore || ref.watch(monthlyPayRepositoryProvider) != null) return const MonthlySalaryScreen(staff: true);
    final staff = ref.watch(activeStaffProvider);
    ref.watch(advancesRevisionProvider);
    final policy = ref.watch(brandingProvider).advancePolicy;
    if (staff == null) {
      return const Center(
        child: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'Unlock with your PIN',
          message: 'My pay shows your own earnings and advances. Lock the '
              'app and unlock it with your PIN to see them.',
        ),
      );
    }
    // Reload only when the data or the rules change — not on every
    // keystroke in the form.
    final loadKey = '${staff.employeeId}|'
        '${ref.read(advancesRevisionProvider)}|${policy.hashCode}';
    if (loadKey != _loadKey) {
      _loadKey = loadKey;
      _future = _load(staff.employeeId);
    }
    return FutureBuilder<_MyPayData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: EmptyState(
              icon: Icons.error_outline_rounded,
              title: 'Could not load your pay',
              message: '${snapshot.error}',
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return _content(context, staff, snapshot.data!);
      },
    );
  }

  Future<void> _signOut(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Sign out of this phone?'),
        content: const Text('You can sign in again with Google any time.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(cloudProvider.notifier).signOut();
    ref.read(setupRequiredProvider.notifier).state = true;
    if (context.mounted) context.go('/setup');
  }

  Widget _content(BuildContext context, ActiveUser staff, _MyPayData data) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final a = data.allowance;
    final (y, m, _) = StudioTime.parseKey('${a.periodKey}-01');
    final month = formatMonthName(m);
    final c = a.counts;
    final days = [
      if (c.present > 0) '${c.present} present',
      if (c.halfDays > 0) '${c.halfDays} half',
      if (c.leave > 0) '${c.leave} leave',
      if (c.absent > 0) '${c.absent} absent',
    ].join(' · ');
    final reversedIds = {
      for (final e in data.entries)
        if (e.reversalOfId != null) e.reversalOfId!,
    };

    return ListView(
      key: const ValueKey('my_pay_list'),
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        ScreenHeader(
          title: 'My pay',
          subtitle: '${staff.name} · $month $y so far',
        ),
        ...revealEach([
          // What they can take now — the number that matters.
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: Card(
              color: scheme.primary,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.policy.staffCanRequest
                          ? 'Available advance'
                          : 'Salary balance',
                      style: theme.textTheme.titleSmall
                          ?.copyWith(color: scheme.onPrimary),
                    ),
                    const SizedBox(height: 6),
                    CountUpText(
                      key: const ValueKey('my_pay_available'),
                      value: a.policy.staffCanRequest
                          ? a.availablePaise
                          : a.balancePaise,
                      format: inr,
                      style: theme.textTheme.displaySmall?.copyWith(
                        color: scheme.onPrimary,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      a.blockedReason ??
                          'Up to ${a.policy.limitPercent}% of what you have '
                              'earned this month'
                              '${a.dailyRemainingPaise != null ? ' · ${inr(a.dailyRemainingPaise!)} left today' : ''}.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onPrimary.withValues(alpha: 0.85),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
                child: Column(
                  children: [
                    MoneyRow(
                      label: 'Earned so far',
                      caption: days.isEmpty ? null : days,
                      value: inr(a.earnedPaise),
                      valueKey: const ValueKey('my_pay_earned'),
                    ),
                    MoneyRow(
                      label: 'Advances taken',
                      value:
                          a.takenPaise == 0 ? inr(0) : '− ${inr(a.takenPaise)}',
                      valueKey: const ValueKey('my_pay_taken'),
                    ),
                    if (a.pendingPaise > 0)
                      MoneyRow(
                        label: 'Waiting for owner',
                        value: inr(a.pendingPaise),
                        valueKey: const ValueKey('my_pay_pending'),
                      ),
                    const Divider(height: 18),
                    MoneyRow(
                      label: 'Balance so far',
                      caption: 'Paid with your salary, after any other '
                          'deductions',
                      value: inr(a.balancePaise),
                      strong: true,
                      valueKey: const ValueKey('my_pay_balance'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (a.policy.staffCanRequest && a.canRequest)
            _RequestForm(
              key: ValueKey('form_$_requestId'),
              amount: _amount,
              note: _note,
              allowance: a,
              error: _error,
              onAmountChanged: () => setState(() => _error = null),
              onSubmit: () => _submit(staff, a),
              onDone: _reset,
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 6),
            child: Text('This month', style: theme.textTheme.titleMedium),
          ),
          if (data.entries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'No advances this month.',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
        ]),
        for (final e in data.entries)
          ListTile(
            key: ValueKey('my_advance_${e.id}'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            title: Text(
              '${e.isReversal ? '+ ' : ''}${inr(e.amountPaise)}',
              style: theme.textTheme.titleMedium,
            ),
            subtitle: Text(
              [
                advanceWhen(e),
                if (e.notes != null && !e.isReversal) e.notes!,
                if (e.status == AdvanceStatus.declined &&
                    e.decisionNote != null)
                  'Owner: ${e.decisionNote}',
              ].join(' · '),
            ),
            trailing: AdvanceStatusPill(
              advance: e,
              reversed: reversedIds.contains(e.id),
            ),
          ),
        // A team member's own phone: they can sign out here.
        if (ref.watch(cloudProvider).account?.isStaff ?? false)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
            child: Center(
              child: TextButton.icon(
                key: const ValueKey('staff_sign_out'),
                onPressed: () => _signOut(context),
                icon: const Icon(Icons.logout_rounded),
                label: const Text('Sign out of this phone'),
              ),
            ),
          ),
      ],
    );
  }

  /// Validates, then saves. Returns true when the request is stored
  /// (the swipe then shows its success state).
  Future<bool> _submit(ActiveUser staff, AdvanceAllowance a) async {
    final paise = parseInrToPaise(_amount.text);
    if (paise == null || paise <= 0) {
      setState(() => _error = 'Enter an amount.');
      return false;
    }
    if (paise > a.availablePaise) {
      setState(() => _error = 'You can take up to ${inr(a.availablePaise)}.');
      return false;
    }
    try {
      await ref.read(advanceServiceProvider).request(
            id: _requestId,
            employeeId: staff.employeeId,
            amountPaise: paise,
            policy: _policy,
            actor: ref.read(actorProvider),
            note: _note.text,
          );
      return true;
    } on AdvanceRequestException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return false;
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save. Try again.');
      return false;
    }
  }

  /// After the success animation: a fresh form and fresh figures.
  void _reset() {
    if (!mounted) return;
    setState(() {
      _requestId = _newRequestId();
      _amount.clear();
      _note.clear();
      _error = null;
    });
    ref.read(advancesRevisionProvider.notifier).state++;
  }
}

class _RequestForm extends StatelessWidget {
  const _RequestForm({
    super.key,
    required this.amount,
    required this.note,
    required this.allowance,
    required this.error,
    required this.onAmountChanged,
    required this.onSubmit,
    required this.onDone,
  });

  final TextEditingController amount;
  final TextEditingController note;
  final AdvanceAllowance allowance;
  final String? error;
  final VoidCallback onAmountChanged;
  final Future<bool> Function() onSubmit;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final automatic = allowance.policy.approval == AdvanceApproval.automatic;
    final available = allowance.availablePaise;
    // Round quick amounts the person can actually take, plus "max".
    final quick = <int>[
      for (final rupees in const [100, 200, 500, 1000, 2000])
        if (rupees * 100 < available) rupees * 100,
    ].take(3).toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            automatic ? 'Take an advance' : 'Ask for an advance',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            automatic
                ? 'It is recorded straight away and taken off your salary '
                    'this month. The owner is notified.'
                : 'The owner approves it and gives you the money. It is '
                    'taken off your salary this month.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: amount,
            builder: (context, value, _) {
              final paise = parseInrToPaise(value.text);
              final valid = paise != null && paise > 0 && paise <= available;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('my_advance_amount'),
                    controller: amount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => onAmountChanged(),
                    decoration: InputDecoration(
                      labelText: 'Amount (${currencySymbol()})',
                      helperText: 'Up to ${inr(available)}',
                      errorText: error ??
                          (paise != null && paise > available
                              ? 'More than you can take now'
                              : null),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final q in quick)
                        ActionChip(
                          key: ValueKey('my_advance_quick_$q'),
                          label: Text(inr(q)),
                          onPressed: () {
                            amount.text = (q ~/ 100).toString();
                            onAmountChanged();
                          },
                        ),
                      ActionChip(
                        key: const ValueKey('my_advance_quick_max'),
                        label: Text('Max ${inr(available)}'),
                        onPressed: () {
                          amount.text = (available ~/ 100).toString();
                          onAmountChanged();
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('my_advance_note'),
                    controller: note,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Reason (optional)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  SwipeToConfirm(
                    key: const ValueKey('take_advance_button'),
                    enabled: valid,
                    label: valid
                        ? (automatic
                            ? 'Swipe to take ${inr(paise)}'
                            : 'Swipe to ask for ${inr(paise)}')
                        : 'Enter an amount',
                    busyLabel: 'Saving…',
                    doneLabel: automatic
                        ? 'Taken · ${inr(paise ?? 0)}'
                        : 'Sent to owner · ${inr(paise ?? 0)}',
                    onConfirm: onSubmit,
                    onCelebrated: onDone,
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
