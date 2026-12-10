import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../branding/brand_logo.dart';
import '../../data/cloud/cloud_api.dart';
import '../../data/cloud/google_accounts.dart';
import '../../data/cloud/sync_controller.dart';
import '../../data/owner_service.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import 'pin_pad.dart';

/// "Who's using StudioFlow?" — shown at start when the owner has set a
/// PIN, and whenever someone taps Lock. Each person unlocks with their own
/// PIN; the owner's PIN opens owner screens.
class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  Set<String> _withPins = const {};
  int _failures = 0;
  DateTime? _coolDownUntil;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final pins = await ref.read(securityStoreProvider).staffWithPins();
    if (mounted) setState(() => _withPins = pins);
  }

  String? _coolDownMessage() {
    final until = _coolDownUntil;
    if (until == null || DateTime.now().isAfter(until)) return null;
    final seconds = until.difference(DateTime.now()).inSeconds + 1;
    return 'Too many wrong PINs — wait $seconds s';
  }

  Future<String?> _check(Future<bool> Function() verify) async {
    final wait = _coolDownMessage();
    if (wait != null) return wait;
    if (await verify()) {
      _failures = 0;
      return null;
    }
    _failures++;
    if (_failures >= 5) {
      _failures = 0;
      _coolDownUntil = DateTime.now().add(const Duration(seconds: 30));
      return 'Too many wrong PINs — wait 30 s';
    }
    return 'Wrong PIN';
  }

  bool _checking = false;

  void _enter({required AppRole role, ActiveUser? staff}) {
    ref.read(roleProvider.notifier).state = role;
    ref.read(activeStaffProvider.notifier).state = staff;
    ref.read(unlockedProvider.notifier).state = true;
    context.go('/billing');
  }

  /// Counter mode: the owner proves it's them with their Google account.
  Future<void> _ownerWithGoogle() async {
    if (_checking) return;
    setState(() => _checking = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final ok = await ref.read(cloudProvider.notifier).confirmOwner();
      if (!mounted || ok == null) return;
      if (ok) {
        _enter(role: AppRole.owner);
      } else {
        messenger.showSnackBar(const SnackBar(
          content: Text('That Google account isn’t this studio’s owner.'),
        ));
      }
    } on CloudApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on GoogleSignInException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _unlock({Employee? staff}) async {
    if (staff == null && ref.read(counterModeProvider)) {
      return _ownerWithGoogle();
    }
    final store = ref.read(securityStoreProvider);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: PinPad(
            title: staff == null
                ? 'Hi ${ref.read(ownerProvider).name.split(' ').first}'
                : 'Hi ${staff.name.split(' ').first}',
            subtitle: 'Enter your PIN',
            onSubmit: (pin) async {
              final error = await _check(() => staff == null
                  ? store.verifyOwnerPin(pin)
                  : store.verifyStaffPin(staff.id, pin));
              if (error == null && sheetContext.mounted) {
                Navigator.of(sheetContext).pop(true);
              }
              return error;
            },
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    ref.read(roleProvider.notifier).state =
        staff == null ? AppRole.owner : AppRole.staff;
    ref.read(activeStaffProvider.notifier).state = staff == null
        ? null
        : ActiveUser(employeeId: staff.id, name: staff.name);
    ref.read(unlockedProvider.notifier).state = true;
    context.go('/billing');
  }

  @override
  Widget build(BuildContext context) {
    final branding = ref.watch(brandingProvider);
    final terms = branding.terms;
    final team = ref.watch(staffListProvider).valueOrNull ?? const <Employee>[];
    final owner = ref.watch(ownerProvider);
    final counter = ref.watch(counterModeProvider);
    // The owner unlocks with the owner PIN, never as one of the team.
    final unlockable = team
        .where((e) => _withPins.contains(e.id) && !owner.isOwner(e))
        .toList();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
              children: [
                Center(child: BrandLogo(branding: branding, size: 72)),
                const SizedBox(height: 14),
                Text(
                  branding.businessName,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 28),
                Text(
                  'Who’s using StudioFlow?',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: 6),
                Text(
                  counter
                      ? 'This phone is the studio counter.'
                      : 'Tap your name and enter your PIN.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                OwnerUnlockCard(
                  key: const ValueKey('lock_owner'),
                  name: owner.name,
                  hint: counter ? 'Confirm with Google' : 'Studio owner',
                  onTap: _checking ? () {} : () => _unlock(),
                ),
                if (counter) ...[
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 64,
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('counter_start_billing'),
                      onPressed: () => _enter(role: AppRole.staff),
                      icon: const Icon(Icons.point_of_sale_rounded),
                      label: const Text('Start billing'),
                      style: FilledButton.styleFrom(
                        textStyle: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Anyone can bill and mark attendance. Owner screens '
                    'need the owner’s Google account.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (_checking) ...[
                  const SizedBox(height: 16),
                  const Center(child: CircularProgressIndicator()),
                ],
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final e in unlockable)
                      _PersonTile(
                        key: ValueKey('lock_staff_${e.id}'),
                        name: e.name,
                        subtitle: e.role.isEmpty ? terms.staff : e.role,
                        onTap: () => _unlock(staff: e),
                      ),
                  ],
                ),
                if (unlockable.isEmpty && !counter) ...[
                  const SizedBox(height: 18),
                  Text(
                    'No ${terms.staffLower} PINs yet — the owner can add them '
                    'in Settings → Security.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PersonTile extends StatelessWidget {
  const _PersonTile({
    super.key,
    required this.name,
    required this.subtitle,
    required this.onTap,
  });

  final String name;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final initials = name
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();
    return SizedBox(
      width: 140,
      child: Card(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 10),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: scheme.primaryContainer,
                  foregroundColor: scheme.onPrimaryContainer,
                  child: Text(
                    initials,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 18,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The owner's way in: full width, filled with the studio colour and
/// marked with a crown so it never looks like one of the team.
class OwnerUnlockCard extends StatelessWidget {
  const OwnerUnlockCard({
    super.key,
    required this.name,
    required this.onTap,
    this.hint = 'Studio owner',
  });

  final String name;
  final VoidCallback onTap;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: '$name, owner. $hint.',
      excludeSemantics: true,
      child: Material(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: scheme.onPrimary,
                  foregroundColor: scheme.primary,
                  child: const Icon(Icons.workspace_premium_rounded, size: 28),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: scheme.onPrimary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        hint,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onPrimary.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.lock_open_rounded, color: scheme.onPrimary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
