import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../branding/studio_branding.dart';
import '../../core/motion_kit.dart';
import '../../core/phone_validation.dart';
import 'cart.dart';
import '../whatsapp/whatsapp_service.dart';

/// Screen 2 of the billing flow (Task 5.1): Customer Details.
///
/// Exactly three fields — name (required), mobile (required, validated
/// and normalized), notes (optional). The values are stored on the
/// billing session (the draft) and frozen into the invoice snapshot at
/// finalization. Going Back never clears the employee selection.
class CustomerDetailsScreen extends ConsumerStatefulWidget {
  const CustomerDetailsScreen({super.key});

  @override
  ConsumerState<CustomerDetailsScreen> createState() =>
      _CustomerDetailsScreenState();
}

class _CustomerDetailsScreenState extends ConsumerState<CustomerDetailsScreen> {
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _notes;
  String? _nameError;
  String? _phoneError;
  bool _initialized = false;
  // Ticked for a new customer. Staff untick it when the customer says no.
  bool _receipt = true;
  String _offers = 'unchanged';
  bool _saving = false;
  bool _consentEdited = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController();
    _phone = TextEditingController();
    _notes = TextEditingController();
    _restoreConsent();
  }

  Future<void> _restoreConsent() async {
    if (!ref.read(whatsappEnabledProvider)) return;
    final cart = ref.read(cartProvider);
    if (cart.draftId == null) return;
    final saved = await ref.read(whatsappConsentProvider).load(cart.draftId!);
    if (!mounted || _saving || _consentEdited) return;
    if (saved == null) {
      // A number with no saved choice was unticked earlier on this bill.
      if (cart.customerPhone.isNotEmpty) setState(() => _receipt = false);
      return;
    }
    final india = ref.read(brandingProvider).phoneFormat == PhoneFormat.india;
    if (saved['phone'] != whatsappPhone(cart.customerPhone, india: india))
      return;
    setState(() {
      _receipt = saved['receipt'] == true;
      _offers = saved['offers'] as String? ?? 'unchanged';
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    if (_saving) return;
    final branding = ref.read(brandingProvider);
    final terms = branding.terms;
    final name = _name.text.trim();
    final rawPhone = _phone.text.trim();
    final india = branding.phoneFormat == PhoneFormat.india;
    final normalized = india
        ? normalizeIndianMobile(rawPhone)
        : normalizeInternationalPhone(rawPhone);
    setState(() {
      _nameError =
          name.isEmpty ? 'Enter the ${terms.customerLower} name.' : null;
      if (rawPhone.isEmpty) {
        _phoneError =
            branding.requireCustomerPhone ? 'Enter the mobile number.' : null;
      } else if (normalized == null) {
        _phoneError = india
            ? 'Enter a valid 10-digit mobile number.'
            : 'Enter a valid phone number (7–15 digits).';
      } else {
        _phoneError = null;
      }
    });
    if (_nameError != null || _phoneError != null) return;
    final messaging = ref.read(whatsappEnabledProvider);
    final receipt = messaging && _receipt && rawPhone.isNotEmpty;
    if (messaging && (receipt || _offers != 'unchanged') &&
        whatsappPhone(rawPhone, india: india) == null) {
      setState(() => _phoneError =
          'Enter the WhatsApp number with its country code, such as +91.');
      return;
    }
    ref.read(cartProvider.notifier).setCustomer(
          name: name,
          phone: normalized ?? '',
          notes: _notes.text,
        );
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await ref.read(whatsappConsentProvider).save(
            draftId: ref.read(cartProvider).draftId!,
            phone: normalized ?? '',
            india: india,
            receipt: receipt,
            offers: messaging ? _offers : 'unchanged',
            actor: ref.read(actorProvider),
          );
      if (mounted) context.go('/billing/services');
    } catch (_) {
      if (mounted)
        setState(() => _saveError =
            'Could not save the messaging choice. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cart = ref.watch(cartProvider);
    final branding = ref.watch(brandingProvider);
    final terms = branding.terms;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (!_initialized) {
      _initialized = true;
      _name.text = cart.customerName;
      _phone.text = cart.customerPhone;
      _notes.text = cart.customerNotes;
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(children: [
          Expanded(
              child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
            // The form deals in field by field.
            children: revealEach([
              Row(
                children: [
                  IconButton(
                    key: const ValueKey('customer_back'),
                    tooltip: 'Back',
                    icon: const Icon(Icons.arrow_back),
                    // Back preserves the employee selection and anything
                    // already typed is kept in the session on Continue;
                    // the flow simply returns to Screen 1.
                    onPressed: () => context.go('/billing'),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '${terms.customer} Details',
                      style: theme.textTheme.headlineSmall,
                    ),
                  ),
                ],
              ),
              if (cart.billingEmployeeName != null) ...[
                const SizedBox(height: 18),
                Card(
                  child: ListTile(
                    leading: Icon(Icons.badge_outlined, color: scheme.primary),
                    title: Text('Billing: ${cart.billingEmployeeName}'),
                    subtitle: Text('${terms.staff} handling this bill'),
                    trailing: TextButton(
                      key: const ValueKey('change_employee'),
                      onPressed: () => context.go('/billing'),
                      child: const Text('Change'),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              TextField(
                key: const ValueKey('customer_name_field'),
                controller: _name,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: '${terms.customer} Name',
                  prefixIcon: const Icon(Icons.person_outline),
                  errorText: _nameError,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const ValueKey('customer_phone_field'),
                controller: _phone,
                onChanged: (_) => setState(() {
                  _consentEdited = true;
                  _receipt = false;
                  _offers = 'unchanged';
                }),
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: branding.requireCustomerPhone
                      ? 'Mobile Number'
                      : 'Mobile Number (optional)',
                  prefixIcon: const Icon(Icons.phone_outlined),
                  errorText: _phoneError,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const ValueKey('customer_notes_field'),
                controller: _notes,
                maxLength: 200,
                maxLines: 2,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Additional Notes (optional)',
                  prefixIcon: Icon(Icons.notes_outlined),
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 24),
              if (ref.watch(whatsappEnabledProvider))
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('WhatsApp messages',
                          style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        key: const ValueKey('whatsapp_receipt_consent'),
                        contentPadding: EdgeInsets.zero,
                        value: _receipt,
                        onChanged: _saving
                            ? null
                            : (v) => setState(() {
                                  _consentEdited = true;
                                  _receipt = v ?? false;
                                }),
                        controlAffinity: ListTileControlAffinity.leading,
                        title:
                            const Text('Send this bill on WhatsApp'),
                        subtitle: Text(
                            'Tell the customer, and untick this if they say no. ${branding.businessName} sends the bill and asks for feedback once the payment is confirmed.'),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        key: ValueKey('whatsapp_offers_$_offers'),
                        value: _offers,
                        isExpanded: true,
                        decoration: const InputDecoration(
                            labelText: 'Offers and promotions'),
                        items: const [
                          DropdownMenuItem(
                              value: 'unchanged',
                              child: Text('Keep existing preference')),
                          DropdownMenuItem(
                              value: 'optIn',
                              child: Text('Customer agreed to receive offers')),
                          DropdownMenuItem(
                              value: 'optOut',
                              child: Text('Customer declined offers')),
                        ],
                        onChanged: _saving
                            ? null
                            : (v) => setState(() {
                                  _consentEdited = true;
                                  _offers = v ?? 'unchanged';
                                }),
                      ),
                      const SizedBox(height: 10),
                      Text(
                          'Ask the customer before selecting. Receipt permission is separate from promotional messages.',
                          style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_saveError != null)
                Text(_saveError!, style: TextStyle(color: scheme.error)),
            ]),
          )),
          SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const ValueKey('continue_to_billing'),
                      onPressed: _saving ? null : _continue,
                      child:
                          Text(_saving ? 'Saving…' : 'Continue to Billing  →'),
                    )),
              ))
        ]),
      ),
    );
  }
}
