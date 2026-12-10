import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state.dart';
import '../../branding/studio_branding.dart';
import '../providers.dart';
import 'cloud_api.dart';
import 'cloud_store.dart';
import 'sync_service.dart';
import 'token_store.dart';

enum SyncPhase { signedOut, idle, syncing, offline, error }

class CloudState {
  const CloudState({
    this.account,
    this.phase = SyncPhase.signedOut,
    this.lastSync,
    this.message,
    this.problems = const [],
  });

  final CloudAccount? account;
  final SyncPhase phase;
  final DateTime? lastSync;
  final String? message;
  final List<String> problems;

  bool get signedIn => account != null;

  CloudState copyWith({
    CloudAccount? account,
    SyncPhase? phase,
    DateTime? lastSync,
    String? message,
    List<String>? problems,
    bool clearMessage = false,
  }) =>
      CloudState(
        account: account ?? this.account,
        phase: phase ?? this.phase,
        lastSync: lastSync ?? this.lastSync,
        message: clearMessage ? null : (message ?? this.message),
        problems: problems ?? this.problems,
      );
}

/// Secure token storage. Overridden with [MemoryTokenStore] in tests.
final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

final cloudStoreProvider = Provider<CloudStore>(
  (ref) => CloudStore(ref.watch(appDatabaseProvider)),
);

/// Builds the API client for a server URL. Overridable in tests.
final cloudApiFactoryProvider = Provider<CloudApi Function(String url)>(
  (ref) =>
      (url) => CloudApi(baseUrl: url, tokens: ref.read(tokenStoreProvider)),
);

/// The studio's cloud account and sync state. Runs a sync shortly after
/// changes (bills, settings) and every few minutes while signed in;
/// offline periods are normal — everything keeps working locally and the
/// next successful sync catches up.
class CloudController extends StateNotifier<CloudState> {
  CloudController(this._ref) : super(const CloudState());

  final Ref _ref;
  CloudApi? _api;
  Timer? _periodic;
  Timer? _debounce;
  Future<void>? _running;
  bool _again = false;

  static const period = Duration(minutes: 3);

  CloudStore get _store => _ref.read(cloudStoreProvider);

  Future<void> load() async {
    final account = await _store.account();
    if (account == null) return;
    _api = _ref.read(cloudApiFactoryProvider)(account.serverUrl);
    if (!await _api!.hasSession()) {
      state = CloudState(
        account: account,
        phase: SyncPhase.error,
        message: 'Signed out on this device. Sign in again to resume sync.',
      );
      return;
    }
    state = CloudState(
      account: account,
      phase: SyncPhase.idle,
      lastSync: await _store.lastSync(),
    );
    _startTimer();
    syncSoon(delay: const Duration(seconds: 5));
  }

  /// Creates the studio on the server from this device and uploads all of
  /// this device's data.
  Future<void> createAccount({
    required String serverUrl,
    required String ownerName,
    required String email,
    required String password,
  }) async {
    final branding = _ref.read(brandingProvider);
    final api = _ref.read(cloudApiFactoryProvider)(serverUrl);
    final user = await api.register(
      studioName: branding.businessName,
      ownerName: ownerName,
      email: email,
      password: password,
      profile: branding.toCloudJson(),
    );
    await _connected(api, serverUrl, email, user);
  }

  /// Signs this device in to an existing studio account. This device's
  /// data is merged into the account on the first sync.
  Future<void> signIn({
    required String serverUrl,
    required String email,
    required String password,
  }) async {
    final api = _ref.read(cloudApiFactoryProvider)(serverUrl);
    final user = await api.login(email: email, password: password);
    await _connected(api, serverUrl, email, user);
  }

  Future<void> _connected(
    CloudApi api,
    String serverUrl,
    String email,
    Map<String, dynamic> user,
  ) async {
    final previous = await _store.account();
    if (previous == null || previous.studioId != user['studioId']) {
      // A different studio: start bookkeeping from scratch.
      await _store.clear();
    }
    final account = CloudAccount(
      serverUrl: serverUrl.trim(),
      email: email.trim(),
      studioId: '${user['studioId']}',
      studioName: '${user['studioName'] ?? ''}',
      ownerName: '${user['name'] ?? ''}',
    );
    await _store.saveAccount(account);
    _api = api;
    state = CloudState(account: account, phase: SyncPhase.idle);
    _startTimer();
    await syncNow();
  }

  Future<void> signOut() async {
    _periodic?.cancel();
    _debounce?.cancel();
    // This phone stops getting the studio's notifications.
    final api = _api;
    if (api != null && await _store.pushEnabled()) {
      try {
        await api
            .delete('/devices/${Uri.encodeComponent(await _store.deviceId())}');
      } catch (_) {
        // Offline: the server forgets the token once FCM reports it gone.
      }
    }
    await _api?.logout();
    await _store.clear();
    _api = null;
    state = const CloudState();
  }

  /// The signed-in API client (null when not signed in).
  CloudApi? get api => _api;

  void _startTimer() {
    _periodic?.cancel();
    _periodic = Timer.periodic(period, (_) => syncSoon(delay: Duration.zero));
  }

  /// Schedules a sync (coalescing bursts of changes).
  void syncSoon({Duration delay = const Duration(seconds: 3)}) {
    if (_api == null) return;
    _debounce?.cancel();
    _debounce = Timer(delay, () => unawaited(syncNow()));
  }

  Future<void> syncNow() {
    if (_api == null) return Future.value();
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _run().whenComplete(() {
      _running = null;
      if (_again) {
        _again = false;
        syncSoon(delay: const Duration(seconds: 1));
      }
    });
  }

  Future<void> _run() async {
    final api = _api;
    if (api == null || !mounted) return;
    state = state.copyWith(phase: SyncPhase.syncing, clearMessage: true);
    final service = SyncService(
      db: _ref.read(appDatabaseProvider),
      store: _store,
      api: api,
      deviceId: await _store.deviceId(),
    );
    try {
      final result = await service.sync(
        branding: _ref.read(brandingProvider),
        onStudio: _applyStudio,
      );
      await _reloadCaches(result);
      if (!mounted) return;
      state = state.copyWith(
        phase: SyncPhase.idle,
        lastSync: DateTime.now(),
        problems: result.problems,
        message: result.problems.isEmpty
            ? null
            : '${result.problems.length} item(s) could not be synced',
      );
    } on CloudApiException catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        phase: e.isOffline ? SyncPhase.offline : SyncPhase.error,
        message:
            e.isOffline ? 'Offline — will sync when connected.' : e.message,
      );
    } catch (e) {
      if (!mounted) return;
      state =
          state.copyWith(phase: SyncPhase.error, message: 'Sync failed: $e');
    }
  }

  Future<void> _applyStudio(StudioBranding remote) async {
    await _ref.read(studioConfigRepositoryProvider).save(remote);
    _ref.read(brandingProvider.notifier).state = remote;
  }

  Future<void> _reloadCaches(SyncResult result) async {
    if (result.pulled == 0 && result.billsUploaded == 0) return;
    await _ref.read(catalogProvider.notifier).refreshFromRepository();
    await _ref.read(catalogAdminProvider.notifier).load();
    await _ref.read(employeesAdminProvider.notifier).refresh();
    _ref.invalidate(staffListProvider);
    await _ref.read(attendanceProvider.notifier).load();
    await _ref.read(billingHistoryProvider.notifier).refresh();
    _ref.read(advancesRevisionProvider.notifier).state++;
  }

  @override
  void dispose() {
    _periodic?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}

final cloudProvider = StateNotifierProvider<CloudController, CloudState>(
  (ref) => CloudController(ref),
);
