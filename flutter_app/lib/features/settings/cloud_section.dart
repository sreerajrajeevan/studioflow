import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/cloud/cloud_api.dart';
import '../../app/state.dart';
import '../../data/cloud/cloud_store.dart';
import '../../data/cloud/google_accounts.dart';
import '../../data/cloud/sync_controller.dart';
import '../../data/providers.dart';

/// Settings → Cloud account: connect this device to the studio's account
/// so bills get official invoice numbers and every device shares the same
/// menu, team, attendance and history.
class CloudSection extends ConsumerStatefulWidget {
  const CloudSection({super.key});

  @override
  ConsumerState<CloudSection> createState() => _CloudSectionState();
}

class _CloudSectionState extends ConsumerState<CloudSection> {
  late final TextEditingController _server = TextEditingController(
    text: defaultServerUrl,
  );

  @override
  void dispose() {
    _server.dispose();
    super.dispose();
  }

  bool _validServer() {
    if (usingFirestore) return true;
    final uri = Uri.tryParse(_server.text.trim());
    final ok =
        uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter the server address, e.g. https://api.yourstudio.com',
          ),
        ),
      );
    }
    return ok;
  }

  Future<void> _openForm({required bool create}) async {
    if (!_validServer()) return;
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _AccountDialog(create: create, serverUrl: _server.text.trim()),
    );
  }

  bool _busy = false;

  void _say(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  /// The owner's way online: open their studio, or put this one online.
  Future<void> _google() async {
    if (!_validServer() || _busy) return;
    final server = _server.text.trim();
    final cloud = ref.read(cloudProvider.notifier);
    setState(() => _busy = true);
    try {
      var outcome = await cloud.continueWithGoogle(serverUrl: server);
      if (outcome == GoogleOutcome.noAccount && mounted) {
        final studio = ref.read(brandingProvider).businessName;
        final create = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: Text('Put $studio online?'),
            content: const Text(
              'No studio is linked to this Google account yet. Create it '
              'from this device? You’ll be its owner, and this device’s '
              'menu, team and bills are uploaded.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(d).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('cloud_google_create'),
                onPressed: () => Navigator.of(d).pop(true),
                child: const Text('Create studio'),
              ),
            ],
          ),
        );
        if (create == true) {
          outcome = await cloud.createStudioWithGoogle(serverUrl: server);
        }
      }
      if (outcome == GoogleOutcome.signedIn && mounted) _say('Signed in.');
    } on CloudApiException catch (e) {
      _say(e.message);
    } on GoogleSignInException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setCounter(bool on) async {
    await ref.read(cloudStoreProvider).setCounterMode(on);
    ref.read(counterModeProvider.notifier).state = on;
    final pinLock = await ref.read(securityStoreProvider).isLockEnabled();
    ref.read(lockEnabledProvider.notifier).state = on || pinLock;
    // Whoever turned it on is the owner and stays in for now.
    ref.read(unlockedProvider.notifier).state = true;
    _say(
      on
          ? 'Counter mode on. Lock the phone to hand it to the team.'
          : 'Counter mode off.',
    );
  }

  Future<void> _signOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Sign out of the cloud account?'),
        content: const Text(
          'Data stays on this device, but it stops syncing. Bills made '
          'while signed out sync after you sign in again.',
        ),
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
    if (confirmed == true) await ref.read(cloudProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = AppPalette.of(context);
    final cloud = ref.watch(cloudProvider);
    final account = cloud.account;

    if (account == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Connect to your studio account to get official invoice numbers, '
            'keep an off-device copy of your data, and use several devices '
            'together. Everything keeps working offline.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 14),
          if (!usingFirestore)
            TextField(
              key: const ValueKey('cloud_server_field'),
              controller: _server,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Server address',
                hintText: 'https://api.yourstudio.com',
                prefixIcon: Icon(Icons.dns_outlined),
              ),
            ),
          const SizedBox(height: 12),
          if (ref.watch(googleAccountsProvider).available) ...[
            FilledButton.icon(
              key: const ValueKey('cloud_google'),
              onPressed: _busy ? null : _google,
              icon: const Icon(Icons.account_circle_outlined),
              label: const Text('Continue with Google'),
            ),
            const SizedBox(height: 6),
            Text(
              'Team members join on their own phones with an invite from '
              'the Team screen.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
          ],
          if (!usingFirestore)
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                TextButton.icon(
                  key: const ValueKey('cloud_admin'),
                  onPressed: () => context.push('/admin'),
                  icon: const Icon(Icons.admin_panel_settings_outlined),
                  label: const Text('Admin sign-in'),
                ),
                TextButton.icon(
                  key: const ValueKey('cloud_create'),
                  onPressed: () => _openForm(create: true),
                  icon: const Icon(Icons.alternate_email_rounded),
                  label: const Text('Create with email'),
                ),
                TextButton.icon(
                  key: const ValueKey('cloud_sign_in'),
                  onPressed: () => _openForm(create: false),
                  icon: const Icon(Icons.login_rounded),
                  label: const Text('Sign in with email'),
                ),
              ],
            ),
        ],
      );
    }

    final (icon, color, status) = switch (cloud.phase) {
      SyncPhase.syncing => (Icons.sync_rounded, scheme.primary, 'Syncing…'),
      SyncPhase.offline => (
        Icons.cloud_off_outlined,
        palette.warning,
        cloud.message ?? 'Offline',
      ),
      SyncPhase.error => (
        Icons.error_outline_rounded,
        scheme.error,
        cloud.message ?? 'Sync problem',
      ),
      _ => (
        Icons.cloud_done_outlined,
        palette.success,
        cloud.lastSync == null
            ? 'Connected'
            : 'Synced ${formatShortDate(cloud.lastSync!)} '
                  '${formatTime(cloud.lastSync!)}',
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    account.isStaff
                        ? '${account.email} · ${account.ownerName}'
                        : account.email,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    status,
                    style: theme.textTheme.bodySmall?.copyWith(color: color),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (cloud.problems.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final p in cloud.problems.take(5))
            Text('• $p', style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 6),
        Text(
          account.serverUrl == firebaseEndpoint
              ? 'Firebase · Cloud Firestore'
              : account.serverUrl,
          style: theme.textTheme.bodySmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (!account.isStaff && account.serverUrl != firebaseEndpoint) ...[
          const SizedBox(height: 6),
          SwitchListTile(
            key: const ValueKey('counter_mode_switch'),
            contentPadding: EdgeInsets.zero,
            value: ref.watch(counterModeProvider),
            onChanged: _setCounter,
            title: const Text('Counter mode'),
            subtitle: const Text(
              'For the phone or tablet at the counter: anyone can bill, '
              'owner screens need your Google account. No PINs.',
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton.tonalIcon(
              key: const ValueKey('cloud_sync_now'),
              onPressed: cloud.phase == SyncPhase.syncing
                  ? null
                  : () => ref.read(cloudProvider.notifier).syncNow(),
              icon: const Icon(Icons.sync_rounded),
              label: const Text('Sync now'),
            ),
            if (cloud.phase == SyncPhase.error &&
                (cloud.message ?? '').contains('Sign in'))
              OutlinedButton(
                onPressed: () {
                  _server.text = account.serverUrl;
                  if (account.serverUrl == firebaseEndpoint) {
                    _google();
                  } else {
                    _openForm(create: false);
                  }
                },
                child: const Text('Sign in again'),
              ),
            TextButton(onPressed: _signOut, child: const Text('Sign out')),
          ],
        ),
      ],
    );
  }
}

class _AccountDialog extends ConsumerStatefulWidget {
  const _AccountDialog({required this.create, required this.serverUrl});

  final bool create;
  final String serverUrl;

  @override
  ConsumerState<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends ConsumerState<_AccountDialog> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (widget.create && _name.text.trim().isEmpty) {
      setState(() => _error = 'Enter your name.');
      return;
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email.');
      return;
    }
    if (password.length < 8) {
      setState(() => _error = 'The password needs at least 8 characters.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final controller = ref.read(cloudProvider.notifier);
    try {
      if (widget.create) {
        await controller.createAccount(
          serverUrl: widget.serverUrl,
          ownerName: _name.text.trim(),
          email: email,
          password: password,
        );
      } else {
        await controller.signIn(
          serverUrl: widget.serverUrl,
          email: email,
          password: password,
        );
      }
      if (mounted) Navigator.of(context).pop();
    } on CloudApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.create ? 'Create studio account' : 'Sign in'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.create) ...[
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Your name'),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              key: const ValueKey('cloud_email'),
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'Email'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('cloud_password'),
              controller: _password,
              obscureText: _obscure,
              autofillHints: [
                widget.create
                    ? AutofillHints.newPassword
                    : AutofillHints.password,
              ],
              decoration: InputDecoration(
                labelText: 'Password',
                helperText: widget.create ? 'At least 8 characters' : null,
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _obscure = !_obscure),
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (widget.create) ...[
              const SizedBox(height: 12),
              Text(
                'Everything on this device is uploaded to the new account.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('cloud_submit'),
          onPressed: _busy ? null : _submit,
          child: Text(
            _busy
                ? 'Please wait…'
                : (widget.create ? 'Create account' : 'Sign in'),
          ),
        ),
      ],
    );
  }
}
