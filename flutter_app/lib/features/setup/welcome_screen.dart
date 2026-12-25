import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../data/cloud/cloud_api.dart';
import '../../data/cloud/cloud_store.dart';
import '../../data/cloud/google_accounts.dart';
import '../../data/cloud/sync_controller.dart';

/// True when this build can sign in online (a server and Google sign-in).
final onlineSignInAvailableProvider = Provider<bool>(
  (ref) =>
      defaultServerUrl.isNotEmpty &&
      ref.watch(googleAccountsProvider).available,
);

/// First screen of a fresh install when the studio can be online:
/// set up a new studio, open an existing one, or join as a team member.
class StudioWelcome extends ConsumerStatefulWidget {
  const StudioWelcome({super.key, required this.onNewStudio});

  final VoidCallback onNewStudio;

  @override
  ConsumerState<StudioWelcome> createState() => _StudioWelcomeState();
}

class _StudioWelcomeState extends ConsumerState<StudioWelcome> {
  bool _busy = false;

  void _say(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _run(
    Future<GoogleOutcome> Function() action, {
    String? noAccount,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final outcome = await action();
      if (!mounted) return;
      switch (outcome) {
        case GoogleOutcome.cancelled:
          break;
        case GoogleOutcome.noAccount:
          _say(noAccount ?? 'No studio is linked to that Google account.');
        case GoogleOutcome.signedIn:
          if (ref.read(setupRequiredProvider)) {
            _say(
              'Signed in, but the studio didn’t download. Check the '
              'internet connection and try again.',
            );
          } else {
            context.go('/billing');
          }
      }
    } on CloudApiException catch (e) {
      _say(e.message);
    } on GoogleSignInException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openExisting() => _run(
    () => ref
        .read(cloudProvider.notifier)
        .continueWithGoogle(serverUrl: defaultServerUrl),
    noAccount:
        'No studio is linked to that Google account. Set up a new '
        'studio, or ask your owner for an invite code.',
  );

  Future<void> _join() async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const JoinCodeDialog(),
    );
    if (code == null || !mounted) return;
    await _run(
      () => ref
          .read(cloudProvider.notifier)
          .joinWithCode(serverUrl: defaultServerUrl, code: code),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
              children: [
                Icon(Icons.storefront_rounded, size: 44, color: scheme.primary),
                const SizedBox(height: 16),
                Text(
                  'Welcome to StudioFlow',
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  'Billing, team, attendance and pay for your studio.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 28),
                _Choice(
                  key: const ValueKey('welcome_new_studio'),
                  icon: Icons.workspace_premium_rounded,
                  title: 'Set up a new studio',
                  subtitle: 'You’ll be the owner. Takes about a minute.',
                  filled: true,
                  onTap: _busy ? null : widget.onNewStudio,
                ),
                const SizedBox(height: 12),
                _Choice(
                  key: const ValueKey('welcome_existing'),
                  icon: Icons.login_rounded,
                  title: 'Open my studio',
                  subtitle:
                      'Already set up on another phone? Continue with '
                      'Google.',
                  onTap: _busy ? null : _openExisting,
                ),
                const SizedBox(height: 12),
                _Choice(
                  key: const ValueKey('welcome_join'),
                  icon: Icons.group_add_outlined,
                  title: 'Join my studio’s team',
                  subtitle: 'Enter the code your owner sent you.',
                  onTap: _busy ? null : _join,
                ),
                if (_busy) ...[
                  const SizedBox(height: 24),
                  const Center(child: CircularProgressIndicator()),
                ],
                if (!usingFirestore) const SizedBox(height: 28),
                if (!usingFirestore)
                  Center(
                    child: TextButton(
                      key: const ValueKey('welcome_admin'),
                      onPressed: _busy ? null : () => context.push('/admin'),
                      child: const Text('Admin sign-in'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.filled = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = filled ? scheme.onPrimary : scheme.onSurface;
    return Material(
      color: filled ? scheme.primary : scheme.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: filled ? null : Border.all(color: scheme.outline),
          ),
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
          child: Row(
            children: [
              Icon(icon, color: filled ? scheme.onPrimary : scheme.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: ink.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: ink),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks for the owner's invite code ("K7QM-3XPA"); returns it or null.
class JoinCodeDialog extends StatefulWidget {
  const JoinCodeDialog({super.key});

  @override
  State<JoinCodeDialog> createState() => _JoinCodeDialogState();
}

class _JoinCodeDialogState extends State<JoinCodeDialog> {
  final _code = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    final cleaned = _code.text.toUpperCase().replaceAll(
      RegExp('[^A-Z0-9]'),
      '',
    );
    if (cleaned.length != (usingFirestore ? 16 : 8)) {
      setState(
        () => _error = usingFirestore
            ? 'Enter the 16 letters and numbers from your invite.'
            : 'The code has 8 letters and numbers.',
      );
      return;
    }
    Navigator.of(context).pop(cleaned);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Join your studio'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Enter the code from your owner, then pick your Google '
            'account.',
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('join_code_field'),
            controller: _code,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            onSubmitted: (_) => _submit(),
            style: const TextStyle(
              fontSize: 22,
              letterSpacing: 3,
              fontWeight: FontWeight.w700,
            ),
            decoration: InputDecoration(
              hintText: usingFirestore ? 'Paste the invite code' : 'K7QM-3XPA',
              errorText: _error,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('join_code_continue'),
          onPressed: _submit,
          child: const Text('Continue with Google'),
        ),
      ],
    );
  }
}
