import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/daily_pay_engine.dart';
import '../../core/format.dart';
import '../../core/price_parse.dart';
import '../../data/monthly_pay.dart';
import '../../data/daily_pay.dart';
import '../../domain/models.dart';

class DailyPaySetupButton extends ConsumerWidget {
  const DailyPaySetupButton({
    super.key,
    required this.employee,
    required this.period,
  });
  final Employee employee;
  final int period;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final setup = ref.watch(paySetupsProvider).valueOrNull?[employee.id];
    return OutlinedButton.icon(
      icon: const Icon(Icons.tune),
      label: Text(
        setup == null
            ? 'Set daily pay grade'
            : '${payProfile(setup['grade'] as String).name} · Pay settings',
      ),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) =>
            _SetupForm(employee: employee, setup: setup, period: period),
      ),
    );
  }
}

class _SetupForm extends ConsumerStatefulWidget {
  const _SetupForm({
    required this.employee,
    required this.setup,
    required this.period,
  });
  final Employee employee;
  final Map<String, dynamic>? setup;
  final int period;
  @override
  ConsumerState<_SetupForm> createState() => _SetupFormState();
}

class _SetupFormState extends ConsumerState<_SetupForm> {
  late String grade = widget.setup?['grade'] as String? ?? 'senior';
  late bool grooming = widget.setup?['groomingEnabled'] as bool? ?? true;
  bool saving = false;
  String? error;
  @override
  Widget build(BuildContext context) {
    final profile = payProfile(grade);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${widget.employee.name} · Daily pay',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: grade,
              decoration: const InputDecoration(labelText: 'Employee grade'),
              items: [
                for (final p in DailyPayProfile.profiles)
                  DropdownMenuItem(value: p.id, child: Text(p.name)),
              ],
              onChanged: saving
                  ? null
                  : (v) {
                      if (v != null)
                        setState(() {
                          grade = v;
                          grooming = v != 'junior';
                        });
                    },
            ),
            const SizedBox(height: 12),
            Text(
              'Daily target: ${inr(profile.incentiveTarget)}\nIncentive: 10% of regular sales minus that day’s full wage, once the target is reached.',
            ),
            for (var i = 0; i < profile.wages.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${i == 0 ? 'Starting wage' : 'From ${inr(profile.thresholds[i])} sales'}: ${inr(profile.wages[i])} / day',
                ),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Allow grooming bills'),
              subtitle: const Text('Same package earnings for every grade.'),
              value: grooming,
              onChanged: saving ? null : (v) => setState(() => grooming = v),
            ),
            const Text(
              'Present: full wage. Half day: half wage with the full daily target and incentive formula. Absent, leave or unmarked: no regular wage or incentive.',
            ),
            const SizedBox(height: 12),
            Text(
              widget.setup == null
                  ? 'Starts today. Daily earnings replace the fixed salary in this month’s balance. Existing advances, payments, bonuses and deductions stay recorded. The previous fixed amount is kept for reference.'
                  : 'Grade changes apply when a new day starts. Days already calculated keep their grade. The grooming switch applies to new bills.',
            ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      setState(() {
                        saving = true;
                        error = null;
                      });
                      try {
                        final repo = ref.read(dailyPayRepositoryProvider)!;
                        await repo.saveSetup(
                          widget.employee.id,
                          grade,
                          grooming,
                        );
                        await repo.refreshMonth(
                          widget.employee.id,
                          widget.period,
                        );
                        if (context.mounted) Navigator.pop(context);
                      } catch (e) {
                        if (mounted)
                          setState(() {
                            saving = false;
                            error = 'Could not save: $e';
                          });
                      }
                    },
              child: Text(saving ? 'Saving…' : 'Save daily pay'),
            ),
          ],
        ),
      ),
    );
  }
}

class GroomingRateSettings extends ConsumerWidget {
  const GroomingRateSettings({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rates = ref.watch(groomingRatesProvider);
    return ListTile(
      title: const Text('Grooming travel & extra time'),
      subtitle: Text(
        rates.hasError
            ? 'Could not load rates'
            : rates.hasValue
            ? '${inr(rates.value!.perKm)} / km · ${inr(rates.value!.perHalfHour)} / 30 min'
            : 'Loading rates…',
      ),
      trailing: const Icon(Icons.edit_outlined),
      onTap: !rates.hasValue
          ? null
          : () async {
              final km = TextEditingController(
                text: (rates.value!.perKm / 100).toStringAsFixed(2),
              );
              final extra = TextEditingController(
                text: (rates.value!.perHalfHour / 100).toStringAsFixed(2),
              );
              final result = await showDialog<GroomingRates>(
                context: context,
                builder: (d) => AlertDialog(
                  title: const Text('Grooming reimbursements'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: km,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Rupees per kilometre',
                        ),
                      ),
                      TextField(
                        controller: extra,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Rupees per 30 minutes',
                        ),
                      ),
                      const Text(
                        'New bills use these rates. Finalized bills keep their recorded rates.',
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(d),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () {
                        final a = parseInrToPaise(km.text),
                            b = parseInrToPaise(extra.text);
                        if (a != null &&
                            b != null &&
                            a >= 0 &&
                            b >= 0 &&
                            a <= 100000 &&
                            b <= 10000000)
                          Navigator.pop(
                            d,
                            GroomingRates(perKm: a, perHalfHour: b),
                          );
                      },
                      child: const Text('Save'),
                    ),
                  ],
                ),
              );
              km.dispose();
              extra.dispose();
              if (result != null) {
                try {
                  await ref.read(dailyPayRepositoryProvider)!.saveRates(result);
                } catch (e) {
                  if (context.mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Could not save rates: $e')),
                    );
                }
              }
            },
    );
  }
}

class DailyPayBreakdown extends ConsumerWidget {
  const DailyPayBreakdown({
    super.key,
    required this.employeeId,
    required this.period,
  });
  final String employeeId;
  final int period;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = ref.watch(payDaysProvider(period));
    if (source.hasError)
      return const Text(
        'Daily details could not load. Check your connection and retry.',
      );
    if (source.isLoading) return const LinearProgressIndicator();
    final days = source.value!
        .where((d) => d['employeeId'] == employeeId)
        .toList();
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Daily earnings breakdown'),
      subtitle: Text('${days.length} days recorded'),
      children: [
        for (final d in days)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${d['date']} · ${inr(d['total'] as int)}'),
            subtitle: Text(
              '${payProfile(d['grade'] as String).name} · ${d['units'] == 10000
                  ? 'Present'
                  : d['units'] == 5000
                  ? 'Half day'
                  : 'No regular wage'}\n'
              'Regular sales ${inr(d['sales'] as int)}\nWage ${inr(d['wage'] as int)} · Incentive ${inr(d['incentive'] as int)}\n'
              'Grooming ${inr(d['grooming'] as int)} · Travel ${inr(d['travel'] as int)} · Extra time ${inr(d['extraTime'] as int)}',
            ),
          ),
      ],
    );
  }
}
