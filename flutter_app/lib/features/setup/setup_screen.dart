import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../branding/brand_logo.dart';
import '../../branding/studio_branding.dart';
import '../../core/breakpoints.dart';
import '../../core/motion.dart';
import '../../data/owner_service.dart';
import '../../data/providers.dart';
import '../../data/repositories_impl.dart';
import '../../domain/models.dart';
import '../shared/studio_pickers.dart';
import 'data_actions.dart';
import 'starter_menus.dart';
import 'welcome_screen.dart';

/// How the catalog starts after setup.
enum StartingData {
  /// A ready-made, editable menu for the chosen business type.
  starterMenu,

  /// The full demo (sample services + sample team) to explore the app.
  demo,

  /// Nothing — the owner adds everything.
  empty,

  /// The device already holds a catalog/team: leave it untouched.
  keepExisting,
}

/// First-run setup: four short steps that turn the generic app into THIS
/// studio — name & type, look, details, and how to start. Nothing is
/// written until the owner taps Finish, so an abandoned setup leaves no
/// half-configured studio behind (it simply runs again next launch).
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  static const _stepCount = 4;

  late StudioBranding _draft;
  int _step = 0;
  bool _saving = false;
  bool _hasExistingData = false;
  StartingData _starting = StartingData.starterMenu;

  /// Whether the owner also does services (and so bills as one of the
  /// team). Many owners don't, so it starts off.
  bool _ownerWorks = false;

  /// On a fresh install that can sign in online, the welcome choice
  /// (new studio / open my studio / join a team) comes first.
  bool _welcomeDone = false;

  late final TextEditingController _name;
  late final TextEditingController _tagline;
  late final TextEditingController _phone;
  late final TextEditingController _email;
  late final TextEditingController _address;
  late final TextEditingController _taxId;
  late final TextEditingController _firstStaff;
  String? _nameError;

  @override
  void initState() {
    super.initState();
    final current = ref.read(brandingProvider);
    // Never start setup from the demo brand.
    _draft = current.logoAssetPath == poiseLogoAssetKey
        ? genericStudioBranding
        : current;
    _name = TextEditingController(
      text: _draft.businessName == genericStudioBranding.businessName
          ? ''
          : _draft.businessName,
    );
    _tagline = TextEditingController(text: _draft.tagline ?? '');
    _phone = TextEditingController(text: _draft.phone);
    _email = TextEditingController(text: _draft.email ?? '');
    _address = TextEditingController(text: _draft.address);
    _taxId = TextEditingController(text: _draft.gstin ?? '');
    _firstStaff = TextEditingController();
    _checkExistingData();
  }

  Future<void> _checkExistingData() async {
    try {
      final db = ref.read(appDatabaseProvider);
      final services = await db.select(db.services).get();
      final employees = await db.select(db.employees).get();
      if (!mounted) return;
      if (services.isNotEmpty || employees.isNotEmpty) {
        setState(() {
          _hasExistingData = true;
          _starting = StartingData.keepExisting;
        });
      }
    } catch (_) {
      // No storage — setup still works; seeding will be skipped.
    }
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _tagline,
      _phone,
      _email,
      _address,
      _taxId,
      _firstStaff,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _update(StudioBranding next) => setState(() => _draft = next);

  StudioBranding _withTextFields(StudioBranding b) {
    String? opt(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    return b.copyWith(
      businessName: _name.text.trim().isEmpty ? null : _name.text.trim(),
      tagline: opt(_tagline),
      phone: _phone.text.trim(),
      email: opt(_email),
      address: _address.text.trim(),
      gstin: opt(_taxId),
    );
  }

  void _next() {
    if (_step == 0 && _name.text.trim().isEmpty) {
      setState(() => _nameError = 'Enter your studio name.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _nameError = null;
      _draft = _withTextFields(_draft);
      if (_step < _stepCount - 1) _step++;
    });
  }

  void _back() {
    FocusScope.of(context).unfocus();
    if (_step > 0) setState(() => _step--);
  }

  void _selectType(BusinessType type) {
    _update(
      _draft.copyWith(
        businessType: type,
        staffTerm: type.defaultStaffTerm,
        customerTerm: type.defaultCustomerTerm,
        serviceTerm: type.defaultServiceTerm,
      ),
    );
  }

  void _selectCurrency(String code) {
    // India-specific defaults follow the currency; everything stays
    // editable in Settings.
    final india = code == 'INR';
    final tax = india ? taxPresets[0] : taxPresets[1];
    _update(
      _draft.copyWith(
        currencyCode: code,
        phoneFormat: india ? PhoneFormat.india : PhoneFormat.international,
        taxName: tax.name,
        taxIdLabel: tax.idLabel,
        taxRatesBp: tax.ratesBp,
        defaultTaxBp: 0,
      ),
    );
  }

  Future<void> _finish() async {
    if (_saving) return;
    final branding = _withTextFields(_draft);
    if (branding.businessName.trim().isEmpty) {
      setState(() {
        _step = 0;
        _nameError = 'Enter your studio name.';
      });
      return;
    }
    setState(() => _saving = true);
    try {
      final db = ref.read(appDatabaseProvider);
      switch (_starting) {
        case StartingData.starterMenu:
          await seedStarterMenu(
            db,
            branding.businessType,
            currencyCode: branding.currencyCode,
          );
        case StartingData.demo:
          await seedSampleDataIfEmpty(db);
        case StartingData.empty:
        case StartingData.keepExisting:
          break;
      }
      // Whoever sets the studio up is its owner. They join the team only
      // if they also do services.
      final ownerName = _firstStaff.text.trim();
      var owner = OwnerProfile(name: ownerName, configured: true);
      if (_ownerWorks) {
        final record = Employee(
          id: newOwnerEmployeeId(),
          name: owner.displayName,
          role: OwnerProfile.ownerRole,
          joiningDate: DateTime.now(),
        );
        await ref.read(employeeRepositoryProvider).upsert(record);
        owner = owner.copyWith(employeeId: record.id, worksAsStaff: true);
      }
      final saved = branding.copyWith(owner: owner);
      await ref.read(studioConfigRepositoryProvider).save(saved);
      if (!mounted) return;
      ref.read(brandingProvider.notifier).state = saved;
      ref.read(setupRequiredProvider.notifier).state = false;
      await reloadStudioData(ref);
      if (!mounted) return;
      context.go('/billing');
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not finish setup. Please retry.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_welcomeDone &&
        ref.watch(setupRequiredProvider) &&
        ref.watch(onlineSignInAvailableProvider)) {
      return StudioWelcome(
        onNewStudio: () => setState(() => _welcomeDone = true),
      );
    }
    final preview = _withTextFields(_draft);
    return BrandingThemePreview(
      branding: preview,
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final wide = context.layoutClass == LayoutClass.expanded;
          final form = _StepBody(
            step: _step,
            child: switch (_step) {
              0 => _identityStep(context),
              1 => _lookStep(context),
              2 => _detailsStep(context),
              _ => _startStep(context),
            },
          );
          return Scaffold(
            backgroundColor: theme.scaffoldBackgroundColor,
            body: SafeArea(
              child: Column(
                children: [
                  _SetupHeader(step: _step, stepCount: _stepCount),
                  Expanded(
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 6, child: form),
                              Expanded(
                                flex: 4,
                                child: Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(8, 24, 32, 24),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Text(
                                        'Live preview',
                                        style: theme.textTheme.labelLarge,
                                      ),
                                      const SizedBox(height: 10),
                                      BrandPreviewCard(branding: preview),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          )
                        : form,
                  ),
                  _SetupFooter(
                    step: _step,
                    stepCount: _stepCount,
                    saving: _saving,
                    onBack: _step == 0 ? null : _back,
                    onNext: _step == _stepCount - 1 ? _finish : _next,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // --- Step 1: name & type ---
  Widget _identityStep(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Welcome! Let’s set up your studio',
            style: theme.textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          'StudioFlow works for any studio — beauty parlours, spas, '
          'gyms, tattoo parlours, photo studios and more. Everything '
          'here can be changed later in Settings.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 24),
        TextField(
          key: const ValueKey('setup_name_field'),
          controller: _name,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() => _nameError = null),
          decoration: InputDecoration(
            labelText: 'Studio name',
            hintText: 'e.g. Urban Edge Salon',
            prefixIcon: const Icon(Icons.storefront_outlined),
            errorText: _nameError,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tagline,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Tagline (optional)',
            hintText: 'e.g. Hair · Beauty · Spa',
            prefixIcon: Icon(Icons.short_text_rounded),
          ),
        ),
        const SizedBox(height: 24),
        Text('What kind of studio is it?', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          'Sets sensible defaults for your menu and wording.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        BusinessTypeGrid(
          selected: _draft.businessType,
          onChanged: _selectType,
        ),
      ],
    );
  }

  // --- Step 2: look & feel ---
  Widget _lookStep(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preview = _withTextFields(_draft);
    final wide = context.layoutClass == LayoutClass.expanded;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Make it yours', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          'Your logo and colour appear on every screen, receipt and invoice.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 22),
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
                    key: const ValueKey('setup_upload_logo'),
                    onPressed: () async {
                      final logo = await pickStudioLogo(context);
                      if (logo != null) {
                        _update(_draft.copyWith(logoAssetPath: logo));
                      }
                    },
                    icon: const Icon(Icons.upload_outlined),
                    label: Text(
                      _draft.logoAssetPath == null
                          ? 'Upload logo'
                          : 'Change logo',
                    ),
                  ),
                  if (_draft.logoAssetPath != null)
                    TextButton(
                      onPressed: () =>
                          _update(_draft.copyWith(logoAssetPath: null)),
                      child: const Text('Remove'),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 26),
        Text('Accent colour', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        AccentPicker(
          selected: _draft.primaryColor,
          onChanged: (color) => _update(
            _draft.copyWith(
              primaryColor: color,
              secondaryColor: Color.lerp(color, Colors.white, 0.45),
            ),
          ),
        ),
        const SizedBox(height: 26),
        Text('Appearance', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        ThemePreferenceSelector(
          value: _draft.themePreference,
          onChanged: (p) => _update(_draft.withThemePreference(p)),
        ),
        if (!wide) ...[
          const SizedBox(height: 26),
          Text('Preview', style: theme.textTheme.labelLarge),
          const SizedBox(height: 10),
          BrandPreviewCard(branding: preview),
        ],
      ],
    );
  }

  // --- Step 3: details ---
  Widget _detailsStep(BuildContext context) {
    final theme = Theme.of(context);
    final terms = _draft.terms;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Studio details', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          'Shown on receipts. All optional — add them whenever you like.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 22),
        CurrencyDropdown(code: _draft.currencyCode, onChanged: _selectCurrency),
        const SizedBox(height: 12),
        _TwoUp(
          left: TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Phone',
              prefixIcon: Icon(Icons.call_outlined),
            ),
          ),
          right: TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Email',
              prefixIcon: Icon(Icons.alternate_email_rounded),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _address,
          textCapitalization: TextCapitalization.words,
          maxLines: 2,
          minLines: 1,
          decoration: const InputDecoration(
            labelText: 'Address',
            prefixIcon: Icon(Icons.place_outlined),
          ),
        ),
        const SizedBox(height: 22),
        Text('Tax', style: theme.textTheme.titleMedium),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in taxPresets)
              ChoiceChip(
                label: Text(preset.name),
                selected: _draft.taxName == preset.name,
                onSelected: (_) => _update(
                  _draft.copyWith(
                    taxName: preset.name,
                    taxIdLabel: preset.idLabel,
                    taxRatesBp: preset.ratesBp,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _taxId,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: '${_draft.taxIdLabel} (optional)',
            prefixIcon: const Icon(Icons.badge_outlined),
          ),
        ),
        const SizedBox(height: 22),
        Text('Your words', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          'How the app talks about your people, ${terms.customerLower}s '
          'and what you sell.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        TermDropdown(
          label: 'Team members are called',
          value: _draft.staffTerm,
          options: staffTermOptions,
          onChanged: (v) => _update(_draft.copyWith(staffTerm: v)),
        ),
        const SizedBox(height: 12),
        _TwoUp(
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
      ],
    );
  }

  // --- Step 4: how to start ---
  Widget _startStep(BuildContext context) {
    final theme = Theme.of(context);
    final terms = _draft.terms;
    final menu = starterMenuFor(_draft.businessType);
    final menuCount = menu.fold<int>(0, (sum, c) => sum + c.items.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('How would you like to start?',
            style: theme.textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          'You can add, edit and remove ${terms.servicePluralLower} any '
          'time from the ${terms.servicePlural} screen.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 20),
        if (_hasExistingData)
          _StartOption(
            key: const ValueKey('start_keep'),
            icon: Icons.inventory_2_outlined,
            title: 'Keep my existing data',
            subtitle: 'This device already has ${terms.servicePluralLower} '
                'or ${terms.staffPluralLower}. Nothing will be changed.',
            selected: _starting == StartingData.keepExisting,
            onTap: () =>
                setState(() => _starting = StartingData.keepExisting),
          ),
        _StartOption(
          key: const ValueKey('start_starter'),
          icon: _draft.businessType.icon,
          title: 'Starter menu for ${_draft.businessType.label.toLowerCase()}',
          subtitle: '$menuCount common ${terms.servicePluralLower} in '
              '${menu.length} categories with placeholder prices '
              '(${menu.expand((c) => c.items).take(3).map((i) => i.name).join(', ')}…).',
          badge: _hasExistingData ? null : 'Recommended',
          selected: _starting == StartingData.starterMenu,
          onTap: () => setState(() => _starting = StartingData.starterMenu),
        ),
        _StartOption(
          key: const ValueKey('start_demo'),
          icon: Icons.science_outlined,
          title: 'Explore with demo data',
          subtitle: 'A sample grooming menu and a sample team so you can '
              'try billing, attendance and payroll right away.',
          selected: _starting == StartingData.demo,
          onTap: () => setState(() => _starting = StartingData.demo),
        ),
        _StartOption(
          key: const ValueKey('start_empty'),
          icon: Icons.edit_note_rounded,
          title: 'Start from scratch',
          subtitle: 'An empty menu — add your own ${terms.servicePluralLower}.',
          selected: _starting == StartingData.empty,
          onTap: () => setState(() => _starting = StartingData.empty),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Icon(Icons.workspace_premium_rounded,
                color: theme.colorScheme.primary, size: 22),
            const SizedBox(width: 8),
            Text("You're the owner", style: theme.textTheme.titleMedium),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'The owner has full access: prices, ${terms.staffPluralLower}, '
          'salaries and settings.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('setup_owner_name'),
          controller: _firstStaff,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Your name',
            prefixIcon: Icon(Icons.person_outline_rounded),
          ),
        ),
        const SizedBox(height: 6),
        SwitchListTile(
          key: const ValueKey('setup_owner_works'),
          contentPadding: EdgeInsets.zero,
          value: _ownerWorks,
          onChanged: (v) => setState(() => _ownerWorks = v),
          title: Text('I also work as ${terms.aStaff}'),
          subtitle: Text(
            _ownerWorks
                ? "You'll appear first in Who's billing, and bills can "
                    'record you as the one who did the work.'
                : 'Leave off if you only run the studio. You can change '
                    'this later in Settings.',
          ),
        ),
      ],
    );
  }
}

class _StepBody extends StatelessWidget {
  const _StepBody({required this.step, required this.child});

  final int step;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: Motion.durationOf(context, Motion.standard),
      switchInCurve: Motion.curve,
      child: SingleChildScrollView(
        key: ValueKey('setup_step_$step'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _SetupHeader extends StatelessWidget {
  const _SetupHeader({required this.step, required this.stepCount});

  final int step;
  final int stepCount;

  static const _labels = ['Studio', 'Look', 'Details', 'Start'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step ${step + 1} of $stepCount · ${_labels[step]}',
            style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 0; i < stepCount; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: AnimatedContainer(
                    duration: Motion.durationOf(context, Motion.standard),
                    height: 5,
                    decoration: BoxDecoration(
                      color: i <= step
                          ? scheme.primary
                          : scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _SetupFooter extends StatelessWidget {
  const _SetupFooter({
    required this.step,
    required this.stepCount,
    required this.saving,
    required this.onBack,
    required this.onNext,
  });

  final int step;
  final int stepCount;
  final bool saving;
  final VoidCallback? onBack;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final last = step == stepCount - 1;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: Row(
        children: [
          if (onBack != null)
            OutlinedButton(
              onPressed: saving ? null : onBack,
              child: const Text('Back'),
            ),
          const Spacer(),
          FilledButton.icon(
            key: const ValueKey('setup_next'),
            onPressed: saving ? null : onNext,
            icon: saving
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: scheme.onPrimary,
                    ),
                  )
                : Icon(last ? Icons.check_rounded : Icons.arrow_forward_rounded),
            label: Text(last ? 'Finish setup' : 'Continue'),
          ),
        ],
      ),
    );
  }
}

class _StartOption extends StatelessWidget {
  const _StartOption({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: selected ? scheme.primaryContainer : scheme.surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected ? scheme.primary : scheme.outline,
                width: selected ? 1.6 : 1,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: selected
                        ? scheme.primary
                        : scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    icon,
                    size: 22,
                    color: selected ? scheme.onPrimary : scheme.onSurface,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(title, style: theme.textTheme.titleSmall),
                          if (badge != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                badge!,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: scheme.onPrimary,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(subtitle, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: selected ? scheme.primary : scheme.outline,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Two fields side by side on wide screens, stacked on phones.
class _TwoUp extends StatelessWidget {
  const _TwoUp({required this.left, required this.right});

  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [left, const SizedBox(height: 12), right],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 12),
            Expanded(child: right),
          ],
        );
      },
    );
  }
}
