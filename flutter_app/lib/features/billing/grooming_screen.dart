import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../core/daily_pay_engine.dart';
import '../../core/format.dart';
import '../../core/money.dart' show newDraftId;
import '../../core/phone_validation.dart';
import '../../data/monthly_pay.dart';
import '../../data/providers.dart';
import '../../data/cloud/sync_controller.dart';
import '../../branding/studio_branding.dart';
import '../shared/sample_badge.dart';

/// A package-only customer invoice. Travel and extra time are employee
/// earnings; they never become customer invoice lines.
class GroomingScreen extends ConsumerStatefulWidget {
  const GroomingScreen({super.key});
  @override
  ConsumerState<GroomingScreen> createState() => _GroomingScreenState();
}

class _GroomingScreenState extends ConsumerState<GroomingScreen> {
  final name = TextEditingController(),
      phone = TextEditingController(),
      km = TextEditingController(text: '0');
  String? employee;
  int price = 350000, halfHours = 0;
  String method = 'CASH';
  bool busy = false, loading = true;
  String? error, invoice;
  Map<String, dynamic>? pending;
  String get draftKey {
    final a = ref.read(monthlyPayRepositoryProvider)!;
    return '${a.studioId}.${a.uid}';
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    final repo = ref.read(monthlyPayRepositoryProvider);
    if (repo != null) {
      final saved = await ref.read(cloudStoreProvider).groomingDraft(draftKey);
      if (mounted) setState(() => pending = saved);
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    km.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(monthlyPayRepositoryProvider);
    if (repo == null)
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Text(
          'Connect this phone to your studio to make a grooming bill.',
        ),
      );
    final setups = ref.watch(paySetupsProvider),
        rates = ref.watch(groomingRatesProvider);
    final employees = ref
        .watch(employeesAdminProvider)
        .where(
          (e) =>
              e.isActive &&
              (repo.owner || e.id == repo.employeeId) &&
              setups.valueOrNull?[e.id]?['groomingEnabled'] == true,
        )
        .toList();
    final editable = !busy && pending == null && invoice == null;
    final distance = double.tryParse(km.text.trim());
    final validDistance =
        distance != null &&
        distance.isFinite &&
        distance >= 0 &&
        distance <= 100000;
    final quote = rates.hasValue && validDistance
        ? groomingEarnings(
            DailyPayProfile.senior,
            rates.value!,
            packagePrice: price,
            kmHundredths: (distance * 100).round(),
            halfHours: halfHours,
          )
        : null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
      children: [
        const ScreenHeader(
          title: 'Grooming bill',
          subtitle: 'Package for the customer. Earnings for the employee.',
          padding: EdgeInsets.symmetric(vertical: 20),
        ),
        if (loading || setups.isLoading || rates.isLoading)
          const LinearProgressIndicator(),
        if (setups.hasError || rates.hasError)
          const Text(
            'Could not load grooming settings. Check your connection and reopen this screen.',
          ),
        if (invoice != null) ...[
          Text(
            'Bill finalized · $invoice',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const Text(
            'Grooming, travel and extra-time earnings are recorded for monthly salary. Salary payment is recorded separately.',
          ),
          FilledButton(
            onPressed: () => context.go('/history'),
            child: const Text('View bills'),
          ),
        ] else if (pending != null) ...[
          const Text(
            'A grooming bill is awaiting confirmation. Retry safely using the same bill number; it will be recorded once.',
          ),
          Text(
            '${pending!['customerName']} · ${inr(pending!['totalMinor'] as int)}',
          ),
          FilledButton(
            onPressed: busy ? null : _submit,
            child: Text(busy ? 'Checking bill…' : 'Retry finalization'),
          ),
        ] else ...[
          if (employees.isEmpty && !setups.isLoading)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'No employee has grooming enabled. The owner can enable it under Salary → Employee pay settings.',
                ),
              ),
            ),
          DropdownButtonFormField<String>(
            initialValue: employee,
            decoration: const InputDecoration(labelText: 'Employee'),
            items: [
              for (final e in employees)
                DropdownMenuItem(value: e.id, child: Text(e.name)),
            ],
            onChanged: editable ? (v) => setState(() => employee = v) : null,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: name,
            enabled: editable,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Customer name'),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: phone,
            enabled: editable,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Customer phone'),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<int>(
            initialValue: price,
            decoration: const InputDecoration(labelText: 'Grooming package'),
            items: [
              for (final p in DailyPayProfile.senior.groomingFees.keys)
                DropdownMenuItem(value: p, child: Text(inr(p))),
            ],
            onChanged: editable
                ? (v) {
                    if (v != null) setState(() => price = v);
                  }
                : null,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: km,
            enabled: editable,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Travel · total kilometres',
              helperText: 'Enter the total distance to reimburse',
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<int>(
            initialValue: halfHours,
            decoration: const InputDecoration(labelText: 'Extra time'),
            items: [
              for (var i = 0; i <= 48; i++)
                DropdownMenuItem(
                  value: i,
                  child: Text(
                    i == 0 ? 'None' : i==1?'30 min':'${i ~/ 2} hr${i.isOdd ? ' 30 min' : ''}',
                  ),
                ),
            ],
            onChanged: editable
                ? (v) {
                    if (v != null) setState(() => halfHours = v);
                  }
                : null,
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: method,
            decoration: const InputDecoration(labelText: 'Customer payment'),
            items: const [
              DropdownMenuItem(value: 'CASH', child: Text('Cash received')),
              DropdownMenuItem(
                value: 'UPI',
                child: Text('UPI · confirm in bills'),
              ),
            ],
            onChanged: editable
                ? (v) {
                    if (v != null) setState(() => method = v);
                  }
                : null,
          ),
          if (quote != null)
            Card(
              margin: const EdgeInsets.symmetric(vertical: 20),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Customer pays ${inr(quote.customerTotal)}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const Divider(),
                    Text(
                      'Added to monthly salary\nGrooming fee: ${inr(quote.fee)}\nTravel: ${inr(quote.travel)}\nExtra time: ${inr(quote.extraTime)}',
                    ),
                    const SizedBox(height: 8),
                    Text('Employee earns ${inr(quote.employeeTotal)}'),
                    const Text(
                      'These earnings are separate from regular daily targets.',
                    ),
                  ],
                ),
              ),
            ),
          FilledButton(
            onPressed:
                editable &&
                    !loading &&
                    employees.any((e) => e.id == employee) &&
                    quote != null
                ? _submit
                : null,
            child: Text(busy ? 'Finalizing…' : 'Finalize grooming bill'),
          ),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }

  Future<void> _submit() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final account = ref.read(cloudProvider).account!;
      final brand = ref.read(brandingProvider);
      if (pending == null) {
        final normalized = brand.phoneFormat == PhoneFormat.india
            ? normalizeIndianMobile(phone.text)
            : normalizeInternationalPhone(phone.text);
        if (name.text.trim().isEmpty || name.text.trim().length > 120)
          throw StateError('Enter the customer name.');
        if ((brand.requireCustomerPhone || phone.text.trim().isNotEmpty) &&
            normalized == null)
          throw StateError('Enter a valid customer phone number.');
        final e = ref
            .read(employeesAdminProvider)
            .firstWhere((e) => e.id == employee);
        final id = 'groom_${newDraftId()}',
            at = DateTime.now().toUtc().toIso8601String();
        final payload = <String, dynamic>{
          'id': id,
          'customerName': name.text.trim(),
          'customerPhone': normalized ?? '',
          'customerNotes': 'Grooming package',
          'billingEmployeeId': e.id,
          'billingEmployeeName': e.name,
          'lines': [
            {
              'serviceId': 'grooming_package_$price',
              'serviceName': 'Grooming package',
              'priceMinor': price,
              'quantity': 1,
              'durationMinutes': 0,
              'employeeId': e.id,
              'employeeName': e.name,
              'customReason': null,
            },
          ],
          'discountPercent': 0,
          'flatDiscountMinor': 0,
          'taxBasisPoints': 0,
          'totalMinor': price,
          'currency': brand.currencyCode,
          'createdAt': at,
          'payments': [
            {
              'id': '${id}_payment',
              'method': method,
              'amountMinor': price,
              'status': method == 'CASH' ? 'CONFIRMED_MANUAL' : 'PENDING',
              'confirmedBy': null,
              'confirmedAt': null,
              'createdAt': at,
            },
          ],
          'groomingRequest': {
            'packagePrice': price,
            'kmHundredths': (double.parse(km.text) * 100).round(),
            'halfHours': halfHours,
          },
          'studioSnapshot': {
            'businessName': brand.businessName,
            'tagline': brand.tagline,
            'address': brand.address,
            'phone': brand.phone,
            'email': brand.email,
            'gstin': brand.gstin,
            'upiId': brand.upiId,
            'invoiceFooter': brand.invoiceFooter,
            'primaryColor': brand.primaryColor.toARGB32(),
          },
        };
        await ref.read(cloudStoreProvider).saveGroomingDraft(draftKey, payload);
        pending = payload;
      }
      final api = ref.read(cloudApiFactoryProvider)(account.serverUrl);
      final result = await api.post('/bills', pending) as Map;
      await ref.read(cloudStoreProvider).saveGroomingDraft(draftKey, null);
      if (mounted)
        setState(() {
          invoice =
              result['invoiceNumber'] as String? ?? result['id'] as String;
          pending = null;
        });
      await ref.read(cloudProvider.notifier).syncNow();
    } catch (e) {
      if (mounted) setState(() => error = 'Could not finalize: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
