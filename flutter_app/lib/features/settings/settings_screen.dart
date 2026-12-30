import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../branding/brand_logo.dart';
import '../../branding/studio_branding.dart';
import '../../core/breakpoints.dart';
import '../../data/providers.dart';
import '../setup/data_actions.dart';
import '../shared/studio_pickers.dart';
import '../billing/invoice_document.dart' show isValidUpiId;
import '../../data/cloud/sync_controller.dart';
import 'backup_section.dart';
import 'cloud_section.dart';
import 'owner_section.dart';
import 'security_section.dart';
import '../whatsapp/whatsapp_screen.dart';
import '../whatsapp/whatsapp_service.dart';

/// Studio configuration. Every customisation the generic app offers lives
/// here: identity, look, wording, money & tax, customer rules, payments,
/// invoices and data. Edits are collected in a draft (with a live
/// preview) and persisted together on Save.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late StudioBranding _draft;
  late final TextEditingController _name;
  late final TextEditingController _tagline;
  late final TextEditingController _address;
  late final TextEditingController _phone;
  late final TextEditingController _email;
  late final TextEditingController _gstin;
  late final TextEditingController _taxIdLabel;
  late final TextEditingController _taxRates;
  late final TextEditingController _upiId;
  late final TextEditingController _upiPayee;
  late final TextEditingController _prefix;
  late final TextEditingController _footer;
  bool _saving = false;
  bool _dirty = false;
  String? _taxRatesError;

  @override
  void initState() {
    super.initState();
    final b = ref.read(brandingProvider);
    _draft = b;
    _name = TextEditingController(text: b.businessName);
    _tagline = TextEditingController(text: b.tagline ?? '');
    _address = TextEditingController(text: b.address);
    _phone = TextEditingController(text: b.phone);
    _email = TextEditingController(text: b.email ?? '');
    _gstin = TextEditingController(text: b.gstin ?? '');
    _taxIdLabel = TextEditingController(text: b.taxIdLabel);
    _taxRates = TextEditingController(text: _ratesToText(b.taxRatesBp));
    _upiId = TextEditingController(text: b.upiId ?? '');
    _upiPayee = TextEditingController(text: b.upiPayeeName ?? '');
    _prefix = TextEditingController(text: b.invoicePrefix);
    _footer = TextEditingController(text: b.invoiceFooter ?? '');
    for (final c in _controllers) {
      c.addListener(_markDirty);
    }
  }

  List<TextEditingController> get _controllers => [
        _name,
        _tagline,
        _address,
        _phone,
        _email,
        _gstin,
        _taxIdLabel,
        _taxRates,
        _upiId,
        _upiPayee,
        _prefix,
        _footer,
      ];

  void _markDirty() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  static String _ratesToText(List<int> bps) => bps.map(_bpLabel).join(', ');

  static String _bpLabel(int bp) => bp % 100 == 0
      ? '${bp ~/ 100}'
      : (bp / 100).toStringAsFixed(bp % 10 == 0 ? 1 : 2);

  /// Parses "0, 5, 12.5, 18" into basis points; null when invalid.
  static List<int>? _parseRates(String text) {
    final parts = text
        .split(RegExp(r'[,\s]+'))
        .where((p) => p.trim().isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;
    final out = <int>[];
    for (final raw in parts) {
      final p = raw.replaceAll('%', '');
      final match = RegExp(r'^(\d{1,3})(?:\.(\d{1,2}))?$').firstMatch(p);
      if (match == null) return null;
      final whole = int.parse(match.group(1)!);
      final frac = int.parse((match.group(2) ?? '0').padRight(2, '0'));
      final bp = whole * 100 + frac;
      if (bp > 10000) return null;
      if (!out.contains(bp)) out.add(bp);
    }
    out.sort();
    return out;
  }

  void _update(StudioBranding next) => setState(() {
        _draft = next;
        _dirty = true;
      });

  StudioBranding _collect() {
    String? opt(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    final rates = _parseRates(_taxRates.text) ?? _draft.taxRatesBp;
    final defaultTax =
        rates.contains(_draft.defaultTaxBp) ? _draft.defaultTaxBp : 0;
    var logo = _draft.logoAssetPath;
    // The embedded D POISE artwork belongs to that brand only.
    if (logo == poiseLogoAssetKey && _name.text.trim() != 'D POISE') {
      logo = null;
    }
    return _draft.copyWith(
      businessName: _name.text.trim().isEmpty ? null : _name.text.trim(),
      tagline: opt(_tagline),
      address: _address.text.trim(),
      phone: _phone.text.trim(),
      email: opt(_email),
      gstin: opt(_gstin),
      taxIdLabel: _taxIdLabel.text.trim().isEmpty
          ? _draft.taxIdLabel
          : _taxIdLabel.text.trim(),
      taxRatesBp: rates,
      defaultTaxBp: defaultTax,
      upiId: opt(_upiId),
      upiPayeeName: opt(_upiPayee),
      invoicePrefix:
          _prefix.text.trim().isEmpty ? 'INV' : _prefix.text.trim(),
      invoiceFooter: opt(_footer),
      logoAssetPath: logo,
      // Saved straight away by their own screens; never roll them back
      // to what they were when Settings opened.
      owner: ref.read(brandingProvider).owner,
      advancePolicy: ref.read(brandingProvider).advancePolicy,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final messenger = ScaffoldMessenger.of(context);
    if (_name.text.trim().isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Enter a studio name.')),
      );
      return;
    }
    if (_upiId.text.trim().isNotEmpty && !isValidUpiId(_upiId.text)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Check the UPI ID (name@bank).')),
      );
      return;
    }
    if (_parseRates(_taxRates.text) == null) {
      setState(() => _taxRatesError = 'Use numbers like 0, 5, 12, 18');
      return;
    }
    setState(() {
      _saving = true;
      _taxRatesError = null;
    });
    final updated = _collect();
    try {
      await ref.read(studioConfigRepositoryProvider).save(updated);
      if (!mounted) return;
      ref.read(brandingProvider.notifier).state = updated;
      setState(() {
        _draft = updated;
        _dirty = false;
      });
      messenger.showSnackBar(
        const SnackBar(content: Text('Saved on this device.')),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not save settings. Please retry.')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _applyPreset(BrandingPreset preset) {
    var next = _draft.copyWith(
      primaryColor: preset.primary,
      secondaryColor: preset.secondary,
      dark: preset.dark,
      followSystemTheme: false,
    );
    if (preset.isDemo) {
      // Only the demo preset may set the name and the embedded logo;
      // colour presets never rename a studio.
      next = next.copyWith(
        businessName: preset.businessName,
        tagline: preset.tagline,
        logoAssetPath: preset.logoAssetPath,
      );
      _name.text = preset.businessName ?? _name.text;
      _tagline.text = preset.tagline ?? '';
    } else if (next.logoAssetPath == poiseLogoAssetKey) {
      next = next.copyWith(logoAssetPath: null);
    }
    _update(next);
  }

  Future<void> _runDataAction(
    Future<String> Function() action,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final message = await action();
      messenger.showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Something went wrong. Please retry.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(brandingProvider);
    final theme = Theme.of(context);
    final preview = _collect();
    final terms = preview.terms;
    final wide = context.layoutClass != LayoutClass.compact;

    final sections = <Widget>[
      _Section(
        icon: Icons.storefront_outlined,
        title: 'Studio details',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                BrandLogo(branding: preview, size: 64),
                const SizedBox(width: 16),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _saving
                            ? null
                            : () async {
                                final logo = await pickStudioLogo(context);
                                if (logo != null) {
                                  _update(_draft.copyWith(logoAssetPath: logo));
                                }
                              },
                        icon: const Icon(Icons.upload_outlined),
                        label: const Text('Upload logo'),
                      ),
                      if (_draft.logoAssetPath != null)
                        TextButton(
                          onPressed: _saving
                              ? null
                              : () => _update(
                                    _draft.copyWith(logoAssetPath: null),
                                  ),
                          child: const Text('Remove logo'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _Pair(
              wide: wide,
              left: TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Studio name'),
              ),
              right: TextField(
                controller: _tagline,
                decoration:
                    const InputDecoration(labelText: 'Tagline (optional)'),
              ),
            ),
            const SizedBox(height: 12),
            _Pair(
              wide: wide,
              left: TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Phone'),
              ),
              right: TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email'),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _address,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Address'),
            ),
            const SizedBox(height: 18),
            Text('Type of studio', style: theme.textTheme.labelLarge),
            const SizedBox(height: 10),
            BusinessTypeGrid(
              selected: _draft.businessType,
              onChanged: (t) => _update(_draft.copyWith(businessType: t)),
            ),
          ],
        ),
      ),
      _Section(
        icon: Icons.palette_outlined,
        title: 'Appearance',
        subtitle: 'Colours and light/dark mode re-theme the whole app.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Accent colour', style: theme.textTheme.labelLarge),
            const SizedBox(height: 10),
            AccentPicker(
              selected: _draft.primaryColor,
              onChanged: (c) => _update(
                _draft.copyWith(
                  primaryColor: c,
                  secondaryColor: Color.lerp(c, Colors.white, 0.45),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text('Theme', style: theme.textTheme.labelLarge),
            const SizedBox(height: 10),
            ThemePreferenceSelector(
              value: _draft.themePreference,
              onChanged: (p) => _update(_draft.withThemePreference(p)),
            ),
            const SizedBox(height: 18),
            Text('Presets', style: theme.textTheme.labelLarge),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in brandingPresets)
                  _PresetChip(
                    preset: preset,
                    selected: _draft.primaryColor.toARGB32() ==
                            preset.primary.toARGB32() &&
                        _draft.secondaryColor.toARGB32() ==
                            preset.secondary.toARGB32(),
                    onTap: () => _applyPreset(preset),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            Text('Preview', style: theme.textTheme.labelLarge),
            const SizedBox(height: 10),
            BrandingThemePreview(
              branding: preview,
              child: BrandPreviewCard(branding: preview),
            ),
          ],
        ),
      ),
      _Section(
        icon: Icons.translate_rounded,
        title: 'Names & labels',
        subtitle: 'The words used across the app for your people, '
            '${terms.customerLower}s and offerings.',
        child: Column(
          children: [
            TermDropdown(
              label: 'Team members are called',
              value: _draft.staffTerm,
              options: staffTermOptions,
              onChanged: (v) => _update(_draft.copyWith(staffTerm: v)),
            ),
            const SizedBox(height: 12),
            _Pair(
              wide: wide,
              left: TermDropdown(
                label: 'Customers are called',
                value: _draft.customerTerm,
                options: customerTermOptions,
                onChanged: (v) => _update(_draft.copyWith(customerTerm: v)),
              ),
              right: TermDropdown(
                label: 'You sell',
                value: _draft.serviceTerm,
                options: serviceTermOptions,
                onChanged: (v) => _update(_draft.copyWith(serviceTerm: v)),
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _update(
                  _draft.copyWith(
                    staffTerm: _draft.businessType.defaultStaffTerm,
                    customerTerm: _draft.businessType.defaultCustomerTerm,
                    serviceTerm: _draft.businessType.defaultServiceTerm,
                  ),
                ),
                icon: const Icon(Icons.auto_fix_high_outlined),
                label: Text(
                  'Use defaults for ${_draft.businessType.label.toLowerCase()}',
                ),
              ),
            ),
          ],
        ),
      ),
      _Section(
        icon: Icons.percent_rounded,
        title: 'Currency & tax',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CurrencyDropdown(
              code: _draft.currencyCode,
              onChanged: (code) => _update(_draft.copyWith(currencyCode: code)),
            ),
            const SizedBox(height: 16),
            Text('Tax name', style: theme.textTheme.labelLarge),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in taxPresets)
                  ChoiceChip(
                    label: Text(preset.name),
                    selected: _draft.taxName == preset.name,
                    onSelected: (_) {
                      _taxIdLabel.text = preset.idLabel;
                      _taxRates.text = _ratesToText(preset.ratesBp);
                      _update(
                        _draft.copyWith(
                          taxName: preset.name,
                          taxIdLabel: preset.idLabel,
                          taxRatesBp: preset.ratesBp,
                          defaultTaxBp: 0,
                        ),
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _Pair(
              wide: wide,
              left: TextField(
                controller: _taxIdLabel,
                decoration: const InputDecoration(
                  labelText: 'Registration label',
                  hintText: 'GSTIN, VAT No., TRN…',
                ),
              ),
              right: TextField(
                controller: _gstin,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: '${preview.taxIdLabel} (optional)',
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _taxRates,
              keyboardType: TextInputType.text,
              onChanged: (_) => setState(() => _taxRatesError = null),
              decoration: InputDecoration(
                labelText: 'Quick tax rates (%)',
                hintText: '0, 5, 12, 18',
                helperText: 'Offered when adjusting a bill.',
                errorText: _taxRatesError,
              ),
            ),
            const SizedBox(height: 16),
            Text('Default tax on new bills', style: theme.textTheme.labelLarge),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final bp in preview.taxRatesBp)
                  ChoiceChip(
                    label: Text(bp == 0 ? 'None' : '${_bpLabel(bp)}%'),
                    selected: preview.defaultTaxBp == bp,
                    onSelected: (_) =>
                        _update(_draft.copyWith(defaultTaxBp: bp)),
                  ),
              ],
            ),
          ],
        ),
      ),
      _Section(
        icon: Icons.person_search_outlined,
        title: '${terms.customer} details',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Mobile number format', style: theme.textTheme.labelLarge),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<PhoneFormat>(
                segments: const [
                  ButtonSegment(
                    value: PhoneFormat.india,
                    label: Text('India (10-digit)'),
                  ),
                  ButtonSegment(
                    value: PhoneFormat.international,
                    label: Text('International'),
                  ),
                ],
                selected: {_draft.phoneFormat},
                showSelectedIcon: false,
                onSelectionChanged: (s) =>
                    _update(_draft.copyWith(phoneFormat: s.first)),
              ),
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Require a ${terms.customerLower} mobile number'),
              subtitle: const Text(
                'Turn off for walk-ins who prefer not to share one.',
              ),
              value: _draft.requireCustomerPhone,
              onChanged: (v) =>
                  _update(_draft.copyWith(requireCustomerPhone: v)),
            ),
          ],
        ),
      ),
      _Section(
        icon: Icons.qr_code_2_rounded,
        title: 'Payments',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Pair(
              wide: wide,
              left: TextField(
                controller: _upiId,
                keyboardType: TextInputType.emailAddress,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Studio UPI ID',
                  hintText: 'yourstudio@okbank',
                  errorText: _upiId.text.trim().isEmpty ||
                          isValidUpiId(_upiId.text)
                      ? null
                      : 'Looks wrong — expected name@bank',
                ),
              ),
              right: TextField(
                controller: _upiPayee,
                decoration: const InputDecoration(labelText: 'UPI payee name'),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'With a UPI ID set, checkout shows a real UPI QR for the '
              'exact amount, paid straight into the studio\'s own account. '
              'Staff confirm each payment once the money arrives (a QR is '
              'never proof of payment). The payee name defaults to the '
              'studio name. Studios outside India can leave these empty.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      _Section(
        icon: Icons.description_outlined,
        title: 'Bill settings',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Pair(
              wide: wide,
              leftFlex: 1,
              rightFlex: 2,
              left: TextField(
                controller: _prefix,
                decoration:
                    const InputDecoration(labelText: 'Invoice prefix'),
              ),
              right: TextField(
                controller: _footer,
                decoration: const InputDecoration(
                  labelText: 'Footer message',
                  hintText: 'Thank you for visiting!',
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Official invoice numbers are assigned by the backend, never '
              'generated on this device. Issued invoices keep a frozen '
              'snapshot of studio details.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      const _Section(
        icon: Icons.workspace_premium_outlined,
        title: 'Owner access',
        child: OwnerSection(),
      ),
      const _Section(
        icon: Icons.cloud_outlined,
        title: 'Account & phones',
        child: CloudSection(),
      ),
      if (ref.watch(whatsappEnabledProvider))
      Card(
        child: ListTile(
          leading: const Icon(Icons.chat_outlined),
          title: const Text('WhatsApp'),
          subtitle: const Text('Automatic receipts, thank-you messages and customer offers'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const WhatsappScreen()),
          ),
        ),
      ),
      // Signed in online: counter mode (Cloud account) replaces PINs.
      if (ref.watch(cloudProvider).account == null ||
          (ref.watch(lockEnabledProvider) && !ref.watch(counterModeProvider)))
        const _Section(
          icon: Icons.admin_panel_settings_outlined,
          title: 'App lock',
          child: SecuritySection(),
        ),
      _Section(
        icon: Icons.storage_outlined,
        title: 'Backup & data',
        subtitle: 'Business records are stored on this device, with an '
            'automatic daily backup kept on the device. Use "Back up now" '
            'to save a copy somewhere safe (Drive, email) — that is what '
            'protects you if the device is lost.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const BackupActions(),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 12),
            Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('add_starter_menu'),
              onPressed: () => _runDataAction(() async {
                final added = await addStarterMenu(ref);
                final type = ref.read(brandingProvider).businessType;
                return added == 0
                    ? 'The ${type.label.toLowerCase()} starter menu is already in your catalog.'
                    : 'Added $added ${pluralize(terms.serviceLower)} from the '
                        '${type.label.toLowerCase()} starter menu.';
              }),
              icon: const Icon(Icons.playlist_add_rounded),
              label: Text(
                'Add ${ref.watch(brandingProvider).businessType.label.toLowerCase()} starter menu',
              ),
            ),
            OutlinedButton.icon(
              key: const ValueKey('load_demo_data'),
              onPressed: () => _runDataAction(() async {
                final loaded = await loadDemoData(ref);
                return loaded
                    ? 'Demo data loaded.'
                    : 'Demo data can only be loaded into an empty catalog.';
              }),
              icon: const Icon(Icons.science_outlined),
              label: const Text('Load demo data'),
            ),
            TextButton.icon(
              onPressed: () {
                ref.read(setupRequiredProvider.notifier).state = true;
                context.go('/setup');
              },
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('Run setup again'),
            ),
          ],
        ),
          ],
        ),
      ),
    ];

    const sectionOrder = <String, int>{
      'Studio details': 0, 'Account & phones': 1, 'Backup & data': 2,
      'Payments': 3, 'Owner access': 4, 'App lock': 5,
      'Currency & tax': 7, 'Bill settings': 8, 'Appearance': 9, 'Names & labels': 10,
    };
    int order(Widget widget) => widget is _Section ? sectionOrder[widget.title] ?? 6 : 11;
    sections.sort((a, b) => order(a).compareTo(order(b)));

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
            children: [
              Text('Settings', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text(
                'Choose a section to make changes.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 18),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 860),
                  child: Column(children: sections),
                ),
              ),
            ],
          ),
        ),
        _SaveBar(
          dirty: _dirty,
          saving: _saving,
          onSave: _save,
          onDiscard: () {
            final b = ref.read(brandingProvider);
            setState(() {
              _draft = b;
              _name.text = b.businessName;
              _tagline.text = b.tagline ?? '';
              _address.text = b.address;
              _phone.text = b.phone;
              _email.text = b.email ?? '';
              _gstin.text = b.gstin ?? '';
              _taxIdLabel.text = b.taxIdLabel;
              _taxRates.text = _ratesToText(b.taxRatesBp);
              _upiId.text = b.upiId ?? '';
              _upiPayee.text = b.upiPayeeName ?? '';
              _prefix.text = b.invoicePrefix;
              _footer.text = b.invoiceFooter ?? '';
              _dirty = false;
              _taxRatesError = null;
            });
          },
        ),
      ],
    );
  }
}

class _SaveBar extends StatelessWidget {
  const _SaveBar({
    required this.dirty,
    required this.saving,
    required this.onSave,
    required this.onDiscard,
  });

  final bool dirty;
  final bool saving;
  final VoidCallback onSave;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (!dirty && !saving) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(children: [
          Icon(Icons.check_circle_outline, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Text('All changes saved', style: theme.textTheme.bodySmall),
        ]),
      );
    }
    final status = Text(
      dirty ? 'You have unsaved changes' : 'All changes saved',
      style: theme.textTheme.bodySmall,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final save = FilledButton(
      key: const ValueKey('apply_settings_button'),
      onPressed: saving || !dirty ? null : onSave,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(saving ? 'Saving…' : 'Save changes'),
      ),
    );
    final discard = TextButton(
      onPressed: saving || !dirty ? null : onDiscard,
      child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Discard')),
    );
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        10,
        20,
        10 + MediaQuery.paddingOf(context).bottom,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Phones: the two actions share the row; the status line sits
          // above them. Wider: status, then actions on the right.
          if (constraints.maxWidth < 520) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                status,
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (dirty) ...[
                      Expanded(child: discard),
                      const SizedBox(width: 8),
                    ],
                    Expanded(flex: 2, child: save),
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: status),
              if (dirty) discard,
              const SizedBox(width: 8),
              save,
            ],
          );
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.icon,
    required this.title,
    required this.child,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const summaries = {
      'Studio details': 'Name, logo and contact details',
      'Appearance': 'Colours and light or dark mode',
      'Names & labels': 'Names for your staff, services and customers',
      'Currency & tax': 'Currency and tax rates',
      'Payments': 'UPI details for customer payments',
      'Bill settings': 'Bill numbers and receipt footer',
      'Owner access': 'Your profile and owner access',
      'Account & phones': 'Sign in and connect your other phones',
      'App lock': 'PINs and access to the app',
      'Backup & data': 'Back up, restore and setup options',
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        key: PageStorageKey('settings_section_$title'),
        maintainState: true,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        shape: const Border(), collapsedShape: const Border(),
        leading: Icon(icon, color: scheme.primary),
        title: Text(title, style: theme.textTheme.titleSmall),
        subtitle: Text(summaries[title] ?? 'Phone number and customer preferences',
            style: theme.textTheme.bodySmall),
        children: [Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (subtitle != null) ...[
              Text(subtitle!, style: theme.textTheme.bodySmall),
              const SizedBox(height: 14),
            ],
            child,
          ]),
        )],
      ),
    );
  }
}

/// Two controls side by side when there is room, stacked otherwise.
class _Pair extends StatelessWidget {
  const _Pair({
    required this.wide,
    required this.left,
    required this.right,
    this.leftFlex = 1,
    this.rightFlex = 1,
  });

  final bool wide;
  final Widget left;
  final Widget right;
  final int leftFlex;
  final int rightFlex;

  @override
  Widget build(BuildContext context) {
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [left, const SizedBox(height: 12), right],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: leftFlex, child: left),
        const SizedBox(width: 12),
        Expanded(flex: rightFlex, child: right),
      ],
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final BrandingPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: selected ? scheme.primaryContainer : scheme.surface,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? scheme.primary : scheme.outline,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 34,
                height: 22,
                child: Stack(
                  children: [
                    Positioned(
                      left: 0,
                      child: _Dot(
                        color: preset.dark
                            ? const Color(0xFF141619)
                            : preset.primary,
                      ),
                    ),
                    Positioned(
                      left: 12,
                      child: _Dot(
                        color: preset.dark ? preset.primary : preset.secondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text(preset.label, style: theme.textTheme.labelLarge),
            ],
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color: Theme.of(context).colorScheme.surface,
          width: 2,
        ),
      ),
    );
  }
}
