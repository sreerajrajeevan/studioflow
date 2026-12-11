import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/format.dart';
import '../../data/cloud/cloud_api.dart';
import '../../data/cloud/device_gate.dart';
import '../../data/cloud/google_accounts.dart';

/// One studio as the platform admin sees it.
@immutable
class AdminStudio {
  const AdminStudio({
    required this.id,
    required this.name,
    this.ownerName,
    this.ownerEmail,
    this.activeTeam = 0,
    this.createdAt,
    this.lastSignIn,
    this.locked = false,
    this.lockReason,
  });

  final String id;
  final String name;
  final String? ownerName;
  final String? ownerEmail;
  final int activeTeam;
  final DateTime? createdAt;
  final DateTime? lastSignIn;
  final bool locked;
  final String? lockReason;

  static AdminStudio fromJson(Map<String, dynamic> j) {
    DateTime? at(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
    return AdminStudio(
      id: '${j['id']}',
      name: '${j['name'] ?? ''}',
      ownerName: j['ownerName'] as String?,
      ownerEmail: j['ownerEmail'] as String?,
      activeTeam: (j['activeTeam'] as num?)?.toInt() ?? 0,
      createdAt: at(j['createdAt']),
      lastSignIn: at(j['lastSignIn']),
      locked: j['locked'] == true,
      lockReason: j['lockReason'] as String?,
    );
  }
}

/// The platform admin's API session (12 hours, kept in memory only).
class AdminApi {
  AdminApi({required this.baseUrl, Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              validateStatus: (_) => true,
            ));

  final String baseUrl;
  final Dio _dio;
  String? _token;
  String? email;

  bool get signedIn => _token != null;

  String _url(String path) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    return '$base/api/v1$path';
  }

  Future<dynamic> _send(String method, String path, {Object? body}) async {
    Response<dynamic> r;
    try {
      r = await _dio.request<dynamic>(
        _url(path),
        data: body,
        options: Options(method: method, headers: {
          if (_token != null) 'Authorization': 'Bearer $_token',
        }),
      );
    } on DioException {
      throw CloudApiException(
          'Can’t reach the server. Check the internet connection.');
    }
    final status = r.statusCode ?? 0;
    if (status >= 200 && status < 300) return r.data;
    if (status == 401) _token = null;
    final data = r.data;
    throw CloudApiException(
      data is Map && data['detail'] is String
          ? data['detail'] as String
          : 'Request failed ($status).',
      status: status,
    );
  }

  Future<void> signIn(String idToken) async {
    final body = await _send('POST', '/auth/admin', body: {'idToken': idToken})
        as Map<String, dynamic>;
    _token = body['accessToken'] as String?;
    email = body['email'] as String?;
  }

  Future<List<AdminStudio>> studios() async {
    final rows = await _send('GET', '/admin/studios') as List<dynamic>;
    return [
      for (final r in rows) AdminStudio.fromJson((r as Map).cast<String, dynamic>())
    ];
  }

  Future<AdminStudio> lock(String id, String reason) async => AdminStudio.fromJson(
      ((await _send('POST', '/admin/studios/$id/lock', body: {'reason': reason}))
              as Map)
          .cast<String, dynamic>());

  Future<AdminStudio> unlock(String id) async => AdminStudio.fromJson(
      ((await _send('POST', '/admin/studios/$id/unlock')) as Map)
          .cast<String, dynamic>());
}

/// Overridable in tests.
final adminApiProvider = Provider<AdminApi>(
  (ref) => AdminApi(baseUrl: ref.watch(serverAddressProvider)),
);

const defaultLockMessage =
    'This studio is locked. Contact admin to continue using the app.';

/// The platform admin console: every studio, lock and unlock.
class AdminConsoleScreen extends ConsumerStatefulWidget {
  const AdminConsoleScreen({super.key});

  @override
  ConsumerState<AdminConsoleScreen> createState() => _AdminConsoleScreenState();
}

class _AdminConsoleScreenState extends ConsumerState<AdminConsoleScreen> {
  List<AdminStudio>? _studios;
  bool _busy = false;
  String? _error;
  String _query = '';

  AdminApi get _api => ref.read(adminApiProvider);

  @override
  void initState() {
    super.initState();
    // Still signed in from earlier in this session: show the list.
    if (ref.read(adminApiProvider).signedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _run(_load));
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on CloudApiException catch (e) {
      setState(() => _error = e.message);
    } on GoogleSignInException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn() => _run(() async {
        if (_api.baseUrl.isEmpty) {
          throw CloudApiException('This build has no server address.');
        }
        final google = ref.read(googleAccountsProvider);
        final token = await google.pick();
        if (token == null) return;
        try {
          await _api.signIn(token.idToken);
        } finally {
          await google.signOut();
        }
        await _load();
      });

  Future<void> _load() async {
    final list = await _api.studios();
    if (mounted) setState(() => _studios = list);
  }

  void _replace(AdminStudio updated) {
    setState(() {
      _studios = [
        for (final s in _studios ?? const <AdminStudio>[])
          s.id == updated.id ? updated : s,
      ];
    });
  }

  Future<void> _lock(AdminStudio studio) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _LockDialog(studio: studio),
    );
    if (reason == null) return;
    await _run(() async => _replace(await _api.lock(studio.id, reason)));
  }

  Future<void> _unlock(AdminStudio studio) =>
      _run(() async => _replace(await _api.unlock(studio.id)));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final studios = _studios;
    final q = _query.trim().toLowerCase();
    final shown = studios == null
        ? const <AdminStudio>[]
        : studios
            .where((s) =>
                q.isEmpty ||
                s.name.toLowerCase().contains(q) ||
                (s.ownerEmail ?? '').toLowerCase().contains(q) ||
                (s.ownerName ?? '').toLowerCase().contains(q))
            .toList();
    final lockedCount = studios?.where((s) => s.locked).length ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin'),
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/splash'),
        ),
        actions: [
          if (_api.signedIn)
            IconButton(
              key: const ValueKey('admin_refresh'),
              tooltip: 'Refresh',
              onPressed: _busy ? null : () => _run(_load),
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: !_api.signedIn
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.admin_panel_settings_outlined,
                        size: 56, color: scheme.primary),
                    const SizedBox(height: 16),
                    Text('StudioFlow admin', style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 8),
                    const Text(
                      'For the platform admin only: see every studio and lock '
                      'or unlock it.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      key: const ValueKey('admin_sign_in'),
                      onPressed: _busy ? null : _signIn,
                      icon: const Icon(Icons.account_circle_outlined),
                      label: const Text('Sign in with Google'),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!, style: TextStyle(color: scheme.error)),
                    ],
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Text(
                  _api.email == null ? '' : 'Signed in as ${_api.email}',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Text(
                  studios == null
                      ? 'Loading…'
                      : '${studios.length} studios · $lockedCount locked',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('admin_search'),
                  onChanged: (v) => setState(() => _query = v),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: 'Search studio, owner or email',
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, style: TextStyle(color: scheme.error)),
                ],
                if (_busy) const LinearProgressIndicator(),
                const SizedBox(height: 10),
                for (final s in shown)
                  _StudioCard(
                    studio: s,
                    onLock: _busy ? null : () => _lock(s),
                    onUnlock: _busy ? null : () => _unlock(s),
                  ),
              ],
            ),
    );
  }
}

class _StudioCard extends StatelessWidget {
  const _StudioCard({required this.studio, this.onLock, this.onUnlock});

  final AdminStudio studio;
  final VoidCallback? onLock;
  final VoidCallback? onUnlock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = studio;
    return Card(
      key: ValueKey('admin_studio_${s.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: s.locked
            ? BorderSide(color: scheme.error, width: 1.6)
            : BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(s.name,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ),
                if (s.locked)
                  Chip(
                    avatar: Icon(Icons.lock_rounded, size: 16, color: scheme.onError),
                    label: const Text('Locked'),
                    backgroundColor: scheme.error,
                    labelStyle: TextStyle(color: scheme.onError),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              [
                if ((s.ownerName ?? '').isNotEmpty) s.ownerName!,
                if ((s.ownerEmail ?? '').isNotEmpty) s.ownerEmail!,
              ].join(' · '),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 2),
            Text(
              [
                '${s.activeTeam} in team',
                if (s.lastSignIn != null)
                  'last sign-in ${formatShortDate(s.lastSignIn!)}',
                if (s.createdAt != null) 'since ${formatShortDate(s.createdAt!)}',
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
            if (s.locked && (s.lockReason ?? '').isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('“${s.lockReason}”',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(fontStyle: FontStyle.italic)),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: s.locked
                  ? FilledButton.tonalIcon(
                      key: ValueKey('admin_unlock_${s.id}'),
                      onPressed: onUnlock,
                      icon: const Icon(Icons.lock_open_rounded),
                      label: const Text('Unlock'),
                    )
                  : OutlinedButton.icon(
                      key: ValueKey('admin_lock_${s.id}'),
                      onPressed: onLock,
                      icon: Icon(Icons.lock_outline_rounded, color: scheme.error),
                      label: Text('Lock', style: TextStyle(color: scheme.error)),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Confirms a lock and the message every device of the studio will show.
class _LockDialog extends StatefulWidget {
  const _LockDialog({required this.studio});

  final AdminStudio studio;

  @override
  State<_LockDialog> createState() => _LockDialogState();
}

class _LockDialogState extends State<_LockDialog> {
  final _message = TextEditingController(text: defaultLockMessage);

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Lock ${widget.studio.name}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Every phone of this studio stops working, the owner’s included. '
            'Phones that are offline lock as soon as they connect, and none '
            'can stay offline for more than a day.',
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('admin_lock_message'),
            controller: _message,
            maxLines: 3,
            maxLength: 300,
            decoration: const InputDecoration(labelText: 'Message they see'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('admin_lock_confirm'),
          style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error),
          onPressed: () => Navigator.of(context).pop(_message.text.trim()),
          child: const Text('Lock studio'),
        ),
      ],
    );
  }
}
