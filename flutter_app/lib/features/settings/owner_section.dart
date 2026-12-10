import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state.dart';
import '../../data/owner_service.dart';

/// Settings → Owner: the owner's name, and whether they also do services
/// (and so appear first in Who's billing). Saves as soon as it changes.
class OwnerSection extends ConsumerStatefulWidget {
  const OwnerSection({super.key});

  @override
  ConsumerState<OwnerSection> createState() => _OwnerSectionState();
}

class _OwnerSectionState extends ConsumerState<OwnerSection> {
  late final TextEditingController _name;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final profile = ref.read(brandingProvider).owner;
    final owner = ref.read(ownerProvider);
    _name = TextEditingController(
      text: profile.configured ? profile.name : _legacyName(owner.name),
    );
  }

  /// Unnamed owners show as "Owner"; don't put that in the box.
  static String _legacyName(String name) => name == 'Owner' ? '' : name;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _apply({String? name, bool? works}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await updateOwner(ref, name: name, worksAsStaff: works);
      if (name != null) {
        messenger.showSnackBar(const SnackBar(content: Text('Name saved.')));
      }
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not save. Please retry.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final terms = ref.watch(termsProvider);
    final owner = ref.watch(ownerProvider);
    final saved = _legacyName(owner.name);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'The owner has full access and unlocks with the owner PIN.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _name,
          builder: (context, value, _) {
            final changed = value.text.trim() != saved;
            return TextField(
              key: const ValueKey('owner_name_field'),
              controller: _name,
              textCapitalization: TextCapitalization.words,
              onSubmitted: (v) => changed ? _apply(name: v) : null,
              decoration: InputDecoration(
                labelText: 'Owner name',
                prefixIcon: const Icon(Icons.workspace_premium_outlined),
                suffixIcon: changed
                    ? IconButton(
                        key: const ValueKey('owner_name_save'),
                        tooltip: 'Save name',
                        onPressed: _busy ? null : () => _apply(name: value.text),
                        icon: const Icon(Icons.check_rounded),
                      )
                    : null,
              ),
            );
          },
        ),
        const SizedBox(height: 6),
        SwitchListTile(
          key: const ValueKey('owner_works_switch'),
          contentPadding: EdgeInsets.zero,
          value: owner.worksAsStaff,
          onChanged: _busy ? null : (v) => _apply(works: v),
          title: Text('I also work as ${terms.aStaff}'),
          subtitle: Text(
            owner.worksAsStaff
                ? "You're first in Who's billing, and bills can record you "
                    'as the one who did the work.'
                : "You're not in Who's billing. Turn on if you also do "
                    '${terms.servicePluralLower}.',
          ),
        ),
      ],
    );
  }
}
