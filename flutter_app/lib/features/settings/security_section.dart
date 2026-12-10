import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../data/owner_service.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import '../lock/pin_pad.dart';

/// Settings → Security: the owner PIN (turns the device lock on) and a
/// PIN for each team member.
class SecuritySection extends ConsumerStatefulWidget {
  const SecuritySection({super.key});

  @override
  ConsumerState<SecuritySection> createState() => _SecuritySectionState();
}

class _SecuritySectionState extends ConsumerState<SecuritySection> {
  Set<String> _withPins = const {};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final store = ref.read(securityStoreProvider);
    final pins = await store.staffWithPins();
    final enabled = await store.isLockEnabled();
    if (!mounted) return;
    ref.read(lockEnabledProvider.notifier).state = enabled;
    setState(() => _withPins = pins);
  }

  void _toast(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  /// Confirms the current owner PIN before a sensitive change.
  Future<bool> _confirmOwner() async {
    final store = ref.read(securityStoreProvider);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: PinPad(
            title: 'Current owner PIN',
            onSubmit: (pin) async {
              if (await store.verifyOwnerPin(pin)) {
                if (sheetContext.mounted) Navigator.of(sheetContext).pop(true);
                return null;
              }
              return 'Wrong PIN';
            },
          ),
        ),
      ),
    );
    return ok == true;
  }

  Future<void> _setOwnerPin({required bool change}) async {
    if (change && !await _confirmOwner()) return;
    if (!mounted) return;
    final pin = await askNewPin(
      context,
      title: change ? 'New owner PIN' : 'Choose an owner PIN',
    );
    if (pin == null) return;
    await ref.read(securityStoreProvider).setOwnerPin(pin);
    // The person setting the PIN is the owner: keep them unlocked.
    ref.read(unlockedProvider.notifier).state = true;
    ref.read(roleProvider.notifier).state = AppRole.owner;
    await _reload();
    _toast(change
        ? 'Owner PIN changed.'
        : 'Lock is on. The app will ask who is using it each time it opens.');
  }

  Future<void> _disableLock() async {
    if (!await _confirmOwner() || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Turn off the lock?'),
        content: const Text(
          'Everyone will have owner access on this device, and all team '
          'PINs are removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Keep lock'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('Turn off'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(securityStoreProvider).disableLock();
    await _reload();
    _toast('Lock turned off.');
  }

  Future<void> _setStaffPin(Employee e) async {
    final pin = await askNewPin(context, title: 'PIN for ${e.name}');
    if (pin == null) return;
    await ref.read(securityStoreProvider).setStaffPin(e.id, pin);
    await _reload();
    _toast('PIN set for ${e.name}.');
  }

  Future<void> _clearStaffPin(Employee e) async {
    await ref.read(securityStoreProvider).clearStaffPin(e.id);
    await _reload();
    _toast('PIN removed for ${e.name}.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = ref.watch(lockEnabledProvider);
    final terms = ref.watch(termsProvider);
    final owner = ref.watch(ownerProvider);
    // The owner uses the owner PIN, so their team record gets no staff PIN.
    final team = ref
        .watch(employeesAdminProvider)
        .where((e) => e.isActive && !owner.isOwner(e))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          enabled
              ? 'The app opens on a lock screen. ${terms.staffPlural} unlock '
                  'with their own PIN and can bill, mark attendance and see '
                  'history; settings, prices, ${terms.staffPluralLower} and '
                  'salary need the owner PIN.'
              : 'Set an owner PIN to lock owner screens (settings, prices, '
                  '${terms.staffPluralLower}, salary). Until then everyone '
                  'using this device has owner access.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (!enabled)
              FilledButton.icon(
                key: const ValueKey('set_owner_pin'),
                onPressed: () => _setOwnerPin(change: false),
                icon: const Icon(Icons.lock_outline_rounded),
                label: const Text('Set owner PIN'),
              )
            else ...[
              OutlinedButton.icon(
                onPressed: () => _setOwnerPin(change: true),
                icon: const Icon(Icons.password_rounded),
                label: const Text('Change owner PIN'),
              ),
              FilledButton.tonalIcon(
                onPressed: () {
                  ref.read(unlockedProvider.notifier).state = false;
                  ref.read(activeStaffProvider.notifier).state = null;
                  context.go('/lock');
                },
                icon: const Icon(Icons.lock_rounded),
                label: const Text('Lock now'),
              ),
              TextButton(
                onPressed: _disableLock,
                child: const Text('Turn off lock'),
              ),
            ],
          ],
        ),
        if (enabled) ...[
          const SizedBox(height: 18),
          Text('${terms.staff} PINs', style: theme.textTheme.labelLarge),
          const SizedBox(height: 6),
          if (team.isEmpty)
            Text('No ${terms.staffPluralLower} yet.',
                style: theme.textTheme.bodySmall),
          for (final e in team)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                _withPins.contains(e.id)
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: _withPins.contains(e.id)
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outline,
              ),
              title: Text(e.name),
              subtitle: Text(
                _withPins.contains(e.id) ? 'Can unlock' : 'No PIN yet',
              ),
              trailing: Wrap(
                spacing: 4,
                children: [
                  TextButton(
                    onPressed: () => _setStaffPin(e),
                    child: Text(_withPins.contains(e.id) ? 'Change' : 'Set PIN'),
                  ),
                  if (_withPins.contains(e.id))
                    IconButton(
                      tooltip: 'Remove PIN',
                      onPressed: () => _clearStaffPin(e),
                      icon: const Icon(Icons.close_rounded),
                    ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
