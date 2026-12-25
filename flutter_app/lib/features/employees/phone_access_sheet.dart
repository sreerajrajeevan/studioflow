import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/state.dart';
import '../../core/format.dart';
import '../../data/cloud/cloud_api.dart';
import '../../data/cloud/sync_controller.dart';
import '../../domain/models.dart';

/// A team member's sign-in on their own phone, as the server reports it.
@immutable
class PhoneAccess {
  const PhoneAccess({this.email, this.lastSignIn, this.inviteExpiresAt});

  final String? email;
  final DateTime? lastSignIn;
  final DateTime? inviteExpiresAt;

  bool get joined => email != null;
  bool get invited => inviteExpiresAt != null;
}

/// Everyone's phone access, keyed by team id (owner, signed in online).
final phoneAccessProvider =
    FutureProvider.autoDispose<Map<String, PhoneAccess>>((ref) async {
  final api = ref.watch(cloudProvider.notifier).api;
  if (api == null) return const {};
  final rows = await api.get('/team/access') as List<dynamic>;
  DateTime? at(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
  return {
    for (final r in rows.cast<Map<String, dynamic>>())
      '${r['employeeId']}': PhoneAccess(
        email: r['email'] as String?,
        lastSignIn: at(r['lastSignIn']),
        inviteExpiresAt: at(r['inviteExpiresAt']),
      ),
  };
});

/// Opens the phone-access sheet for [employee].
Future<void> showPhoneAccessSheet(BuildContext context, Employee employee) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => PhoneAccessSheet(employee: employee),
    );

/// Invite a team member to use StudioFlow on their own phone (a one-time
/// code they enter after "Join my studio's team"), or remove their access.
class PhoneAccessSheet extends ConsumerStatefulWidget {
  const PhoneAccessSheet({super.key, required this.employee});

  final Employee employee;

  @override
  ConsumerState<PhoneAccessSheet> createState() => _PhoneAccessSheetState();
}

class _PhoneAccessSheetState extends ConsumerState<PhoneAccessSheet> {
  String? _code;
  DateTime? _expires;
  bool _busy = false;
  String? _error;

  Employee get _e => widget.employee;

  Future<void> _invite() async {
    final api = ref.read(cloudProvider.notifier).api;
    if (api == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // The server needs the team member before it can invite them.
      await ref.read(cloudProvider.notifier).syncNow();
      final body = await api.post('/employees/${Uri.encodeComponent(_e.id)}/invite')
          as Map<String, dynamic>;
      setState(() {
        _code = body['code'] as String?;
        _expires = DateTime.tryParse('${body['expiresAt']}')?.toLocal();
      });
      ref.invalidate(phoneAccessProvider);
    } on CloudApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final api = ref.read(cloudProvider.notifier).api;
    if (api == null || _busy) return;
    final first = _e.name.split(' ').first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Remove $first’s phone access?'),
        content: Text('$first is signed out on their phone. Their bills and '
            'pay stay as they are. You can invite them again any time.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('Remove access'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await api.delete('/employees/${Uri.encodeComponent(_e.id)}/access');
      ref.invalidate(phoneAccessProvider);
      setState(() => _code = null);
    } on CloudApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(String code) {
    final studio = ref.read(brandingProvider).businessName;
    return 'Join $studio on StudioFlow:\n'
        '1. Install the StudioFlow app\n'
        '2. Tap "Join my studio’s team"\n'
        '3. Enter code $code and pick your Google account\n'
        'The code works once and expires in 7 days.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final access = ref.watch(phoneAccessProvider).valueOrNull?[_e.id];
    final first = _e.name.split(' ').first;
    final code = _code;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            24, 0, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('$first’s phone', style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              access?.joined ?? false
                  ? 'Signed in as ${access!.email}'
                      '${access.lastSignIn == null ? '' : ', last on ${formatShortDate(access.lastSignIn!)}'}.'
                  : '$first can use StudioFlow on their own phone: their '
                      'bills, pay and advances. They never see other salaries or '
                      'your settings.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 18),
            if (code != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(vertical: 18),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: [
                    SelectableText(
                      code,
                      key: const ValueKey('invite_code'),
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: code.length > 9 ? 0 : 4,
                        fontSize: code.length > 9 ? 19 : null,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    if (_expires != null)
                      Text('Works once · until ${formatShortDate(_expires!)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onPrimaryContainer)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const ValueKey('invite_share'),
                onPressed: () => SharePlus.instance
                    .share(ShareParams(text: _message(code))),
                icon: const Icon(Icons.share_rounded),
                label: Text('Send to $first'),
              ),
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: code));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Code copied.')));
                  }
                },
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Copy code'),
              ),
            ] else
              FilledButton.icon(
                key: const ValueKey('invite_create'),
                onPressed: _busy ? null : _invite,
                icon: const Icon(Icons.phone_android_rounded),
                label: Text(access?.joined ?? false
                    ? 'Move to a new phone (new code)'
                    : access?.invited ?? false
                        ? 'Make a new code'
                        : 'Invite $first'),
              ),
            if (access?.joined ?? false) ...[
              const SizedBox(height: 4),
              TextButton.icon(
                key: const ValueKey('access_remove'),
                onPressed: _busy ? null : _remove,
                icon: Icon(Icons.block_rounded, color: scheme.error),
                label: Text('Remove access',
                    style: TextStyle(color: scheme.error)),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: scheme.error)),
            ],
            if (_busy) ...[
              const SizedBox(height: 12),
              const Center(child: CircularProgressIndicator()),
            ],
          ],
        ),
      ),
    );
  }
}
