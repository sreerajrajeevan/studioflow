import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router.dart';
import '../../app/state.dart';
import '../../data/cloud/cloud_api.dart';
import '../../data/cloud/device_gate.dart';
import '../../data/cloud/google_accounts.dart';
import '../../data/cloud/sync_controller.dart';

/// Covers the whole app whenever the device may not be used: studio
/// locked by the admin, offline past the limit, not online yet, or this
/// team member removed. There is no way past it except the server.
class DeviceGateView extends ConsumerWidget {
  const DeviceGateView({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(deviceGateProvider);
    return Stack(
      children: [
        // The app underneath is kept alive but can't be reached.
        ExcludeSemantics(
          excluding: state != GateState.open,
          child: AbsorbPointer(absorbing: state != GateState.open, child: child),
        ),
        if (state != GateState.open)
          Positioned.fill(
            child: PopScope(
              canPop: false,
              child: switch (state) {
                GateState.locked => const _LockedScreen(),
                GateState.needsInternet => const _NeedsInternetScreen(),
                GateState.goOnline => const _GoOnlineScreen(),
                GateState.removed => const _RemovedScreen(),
                GateState.open => const SizedBox.shrink(),
              },
            ),
          ),
      ],
    );
  }
}

class _GateScaffold extends StatelessWidget {
  const _GateScaffold({
    required this.icon,
    required this.title,
    required this.body,
    required this.actions,
    this.iconColor,
  });

  final IconData icon;
  final String title;
  final List<Widget> body;
  final List<Widget> actions;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(28),
              children: [
                Icon(icon, size: 64, color: iconColor ?? scheme.primary),
                const SizedBox(height: 20),
                Text(title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                ...body,
                const SizedBox(height: 24),
                ...actions,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Re-runs the check-in, showing a spinner while it waits.
class _CheckAgainButton extends ConsumerStatefulWidget {
  const _CheckAgainButton({required this.label, this.filled = true});

  final String label;
  final bool filled;

  @override
  ConsumerState<_CheckAgainButton> createState() => _CheckAgainButtonState();
}

class _CheckAgainButtonState extends ConsumerState<_CheckAgainButton> {
  bool _busy = false;

  Future<void> _check() async {
    setState(() => _busy = true);
    try {
      await ref.read(deviceGateProvider.notifier).checkIn();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    final stillBlocked = ref.read(deviceGateProvider) != GateState.open;
    if (stillBlocked) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        content: Text('Couldn’t reach the server yet. Check the connection.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final child = _busy
        ? const SizedBox(
            width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
        : Text(widget.label);
    final style = FilledButton.styleFrom(minimumSize: const Size.fromHeight(54));
    return widget.filled
        ? FilledButton(
            key: const ValueKey('gate_check_again'),
            onPressed: _busy ? null : _check,
            style: style,
            child: child,
          )
        : OutlinedButton(
            key: const ValueKey('gate_check_again'),
            onPressed: _busy ? null : _check,
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
            child: child,
          );
  }
}

class _LockedScreen extends ConsumerWidget {
  const _LockedScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(deviceGateProvider);
    final lease = ref.read(deviceGateProvider.notifier).lease;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final studio = ref.watch(brandingProvider).businessName;
    final message = lease.message.trim().isEmpty
        ? 'This studio is locked. Contact admin to continue using the app.'
        : lease.message.trim();
    return _GateScaffold(
      icon: Icons.lock_rounded,
      iconColor: scheme.error,
      title: '$studio is locked',
      body: [
        Text(message,
            key: const ValueKey('gate_locked_message'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge),
        if (lease.contact.trim().isNotEmpty) ...[
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                Text('Contact admin', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                SelectableText(
                  lease.contact.trim(),
                  key: const ValueKey('gate_contact'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                        ClipboardData(text: lease.contact.trim()));
                    if (context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                          const SnackBar(content: Text('Copied.')));
                    }
                  },
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Copy'),
                ),
              ],
            ),
          ),
        ],
      ],
      actions: const [_CheckAgainButton(label: 'Check again', filled: false)],
    );
  }
}

class _NeedsInternetScreen extends ConsumerWidget {
  const _NeedsInternetScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final hours = ref.read(deviceGateProvider.notifier).lease.maxOfflineHours;
    final limit = hours == 24
        ? 'once a day'
        : hours % 24 == 0
            ? 'once every ${hours ~/ 24} days'
            : 'once every $hours hours';
    return _GateScaffold(
      icon: Icons.wifi_off_rounded,
      title: 'Turn on the internet',
      body: [
        Text(
          'StudioFlow needs to check in with the server at least $limit. '
          'Turn on Wi-Fi or mobile data and keep it on until this screen '
          'closes.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: 10),
        Text(
          'Nothing is lost: your bills are safe on this phone.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
      ],
      actions: const [_CheckAgainButton(label: 'I’m connected — check now')],
    );
  }
}

class _GoOnlineScreen extends ConsumerStatefulWidget {
  const _GoOnlineScreen();

  @override
  ConsumerState<_GoOnlineScreen> createState() => _GoOnlineScreenState();
}

class _GoOnlineScreenState extends ConsumerState<_GoOnlineScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _go() async {
    final server = ref.read(serverAddressProvider);
    if (server.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final cloud = ref.read(cloudProvider.notifier);
    try {
      var outcome = await cloud.continueWithGoogle(serverUrl: server);
      // No studio online for this account: this phone's studio becomes it.
      if (outcome == GoogleOutcome.noAccount) {
        outcome = await cloud.createStudioWithGoogle(serverUrl: server);
      }
    } on CloudApiException catch (e) {
      setState(() => _error = e.message);
    } on GoogleSignInException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final studio = ref.watch(brandingProvider).businessName;
    return _GateScaffold(
      icon: Icons.cloud_upload_outlined,
      title: 'Put $studio online',
      body: [
        Text(
          'Sign in with Google once to keep using StudioFlow. Your studio '
          'stays on this phone and is also backed up, so you can add more '
          'phones and your team.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge,
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!,
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.error)),
        ],
      ],
      actions: [
        FilledButton.icon(
          key: const ValueKey('gate_go_online'),
          onPressed: _busy ? null : _go,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
          icon: _busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.5))
              : const Icon(Icons.account_circle_outlined),
          label: const Text('Continue with Google'),
        ),
      ],
    );
  }
}

class _RemovedScreen extends ConsumerWidget {
  const _RemovedScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return _GateScaffold(
      icon: Icons.person_off_outlined,
      title: 'You’ve been signed out',
      body: [
        Text(
          'The studio owner removed your access, so the studio’s data was '
          'erased from this phone. If that’s a mistake, ask them for a new '
          'invite code.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge,
        ),
      ],
      actions: [
        FilledButton(
          key: const ValueKey('gate_removed_ok'),
          onPressed: () {
            ref.read(deviceGateProvider.notifier).acknowledgeRemoval();
            ref.read(routerProvider).go('/setup');
          },
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
