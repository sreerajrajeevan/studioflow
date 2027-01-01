import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state.dart';
import '../../branding/studio_branding.dart';
import '../providers.dart';
import 'cloud_api.dart';
import 'cloud_store.dart';
import 'google_accounts.dart';
import 'firestore_api.dart';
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
  }) => CloudState(
    account: account ?? this.account,
    phase: phase ?? this.phase,
    lastSync: lastSync ?? this.lastSync,
    message: clearMessage ? null : (message ?? this.message),
    problems: problems ?? this.problems,
  );
}

/// What "Continue with Google" led to.
enum GoogleOutcome {
  /// The person backed out of the account picker.
  cancelled,

  /// Signed in to their studio (as owner or team member).
  signedIn,

  /// No studio is linked to this Google account yet: offer to create one
  /// (owner) or to join with a code (team member).
  noAccount,
}

/// True when this device is the studio counter (see [CloudStore.counterMode]).
final counterModeProvider = StateProvider<bool>((ref) => false);

/// Secure token storage. Overridden with [MemoryTokenStore] in tests.
final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

final cloudStoreProvider = Provider<CloudStore>(
  (ref) => CloudStore(ref.watch(appDatabaseProvider)),
);

/// Builds the API client for a server URL. Overridable in tests.
final cloudApiFactoryProvider = Provider<CloudApi Function(String url)>(
  (ref) =>
      (url) => url == firebaseEndpoint
      ? FirestoreApi(ref.read(cloudStoreProvider))
      : CloudApi(baseUrl: url, tokens: ref.read(tokenStoreProvider)),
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

  GoogleAccounts get _google => _ref.read(googleAccountsProvider);

  /// Called when the server says the studio is locked (set by the gate).
  void Function(CloudApiException e)? onStudioLocked;

  /// The Google account picked in the last [continueWithGoogle] that had
  /// no studio yet — used by [createStudioWithGoogle].
  GoogleToken? _pendingGoogle;

  /// Set when a sync brought the studio profile from the server.
  bool _gotStudio = false;

  Future<void>? _loading;

  /// Resumes the saved account. Safe to call more than once.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final account = await _store.account();
    if (account == null) return;
    _api = _ref.read(cloudApiFactoryProvider)(account.serverUrl);
    if (!await _api!.hasSession()) {
      if (_api is FirestoreApi) _api = null;
      state = CloudState(
        account: account,
        phase: SyncPhase.error,
        message: 'Signed out on this device. Sign in again to resume sync.',
      );
      return;
    }
    _applyRole(account);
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

  /// "Continue with Google": opens the studio linked to the account, as
  /// its owner or as a team member.
  Future<GoogleOutcome> continueWithGoogle({required String serverUrl}) async {
    _pendingGoogle = null;
    final token = await _google.pick();
    if (token == null) return GoogleOutcome.cancelled;
    final api = _ref.read(cloudApiFactoryProvider)(serverUrl);
    try {
      final user = await api.googleSignIn(token.idToken);
      await _connected(api, serverUrl, token.email, user, adoptServer: true);
      return GoogleOutcome.signedIn;
    } on CloudApiException catch (e) {
      if (e.status == 404) {
        _pendingGoogle = token;
        return GoogleOutcome.noAccount;
      }
      rethrow;
    }
  }

  /// Puts this device's studio online, owned by the Google account just
  /// picked in [continueWithGoogle] (or picks one now).
  Future<GoogleOutcome> createStudioWithGoogle({
    required String serverUrl,
  }) async {
    final token = _pendingGoogle ?? await _google.pick();
    _pendingGoogle = null;
    if (token == null) return GoogleOutcome.cancelled;
    final branding = _ref.read(brandingProvider);
    final api = _ref.read(cloudApiFactoryProvider)(serverUrl);
    final user = await api.googleRegister(
      idToken: token.idToken,
      studioName: branding.businessName,
      ownerName: branding.owner.name,
      profile: branding.toCloudJson(),
    );
    await _connected(api, serverUrl, token.email, user);
    return GoogleOutcome.signedIn;
  }

  /// A team member joins their studio on this phone with the owner's code.
  Future<GoogleOutcome> joinWithCode({
    required String serverUrl,
    required String code,
  }) async {
    _pendingGoogle = null;
    final token = await _google.pick();
    if (token == null) return GoogleOutcome.cancelled;
    final api = _ref.read(cloudApiFactoryProvider)(serverUrl);
    final user = await api.join(idToken: token.idToken, code: code);
    await _connected(api, serverUrl, token.email, user, adoptServer: true);
    return GoogleOutcome.signedIn;
  }

  /// The counter's "owner, confirm it's you": true only for the owner's
  /// Google account of THIS studio. Doesn't change the device's session.
  Future<bool?> confirmOwner() async {
    final account = state.account;
    final api = _api;
    if (account == null || api == null) return false;
    final token = await _google.pick();
    if (token == null) return null;
    try {
      final user = await api.whoIs(token.idToken);
      return user['role'] == 'OWNER' &&
          '${user['studioId']}' == account.studioId;
    } on CloudApiException catch (e) {
      if (e.status == 404 || e.status == 403) return false;
      rethrow;
    } finally {
      await _google.signOut();
    }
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

  /// [adoptServer]: this device is opening a studio that already exists
  /// online, so the server's studio profile wins over whatever this
  /// device has (a fresh phone must never overwrite the real studio).
  Future<void> _connected(
    CloudApi api,
    String serverUrl,
    String email,
    Map<String, dynamic> user, {
    bool adoptServer = false,
  }) async {
    if (api is FirestoreApi) {
      await api.bindLocal(
        user,
        fresh: _ref.read(setupRequiredProvider),
        opening: adoptServer,
      );
    }
    final previous = await _store.account();
    if (previous == null || previous.studioId != user['studioId']) {
      // A different studio: start bookkeeping from scratch.
      await _store.clear();
    }
    if (adoptServer) {
      final hashes = await _store.pushedHashes();
      hashes['studio'] = SyncService.hashOf(
        SyncService.studioPayload(_ref.read(brandingProvider)),
      );
      await _store.savePushedHashes(hashes);
    }
    final account = CloudAccount(
      serverUrl: serverUrl.trim(),
      email: email.trim(),
      studioId: '${user['studioId']}',
      studioName: '${user['studioName'] ?? ''}',
      ownerName: '${user['name'] ?? ''}',
      role: user['role'] == 'STAFF' ? 'STAFF' : 'OWNER',
      employeeId: '${user['employeeId'] ?? ''}',
    );
    await _store.saveAccount(account);
    _api = api;
    _applyRole(account);
    state = CloudState(account: account, phase: SyncPhase.idle);
    _startTimer();
    _gotStudio = false;
    await syncNow();
    // A fresh phone that just opened its studio: no setup to do.
    if (_gotStudio &&
        state.phase == SyncPhase.idle &&
        _ref.read(setupRequiredProvider)) {
      _ref.read(setupRequiredProvider.notifier).state = false;
    }
  }

  /// A team member's own phone works as them; the owner's devices work
  /// as the owner (the counter asks for the owner when needed).
  void _applyRole(CloudAccount account) {
    if (account.isStaff) {
      _ref.read(roleProvider.notifier).state = AppRole.staff;
      _ref.read(activeStaffProvider.notifier).state = ActiveUser(
        employeeId: account.employeeId,
        name: account.ownerName,
      );
      _ref.read(lockEnabledProvider.notifier).state = false;
      _ref.read(unlockedProvider.notifier).state = true;
    }
  }

  Future<void> signOut() async {
    _periodic?.cancel();
    _debounce?.cancel();
    // This phone stops getting the studio's notifications.
    final api = _api;
    if (api != null && await _store.pushEnabled()) {
      try {
        await api.delete(
          '/devices/${Uri.encodeComponent(await _store.deviceId())}',
        );
      } catch (_) {
        // Offline: the server forgets the token once FCM reports it gone.
      }
    }
    final wasStaff = state.account?.isStaff ?? false;
    await _api?.logout();
    await _store.clear();
    try {
      await _google.signOut();
    } catch (_) {
      // Nothing to forget.
    }
    _api = null;
    state = const CloudState();
    if (wasStaff) {
      // The phone goes back to being nobody's until someone signs in.
      _ref.read(activeStaffProvider.notifier).state = null;
      _ref.read(roleProvider.notifier).state = AppRole.owner;
    }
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
      owner: !(state.account?.isStaff ?? false),
    );
    try {
      final result = await service.sync(
        branding: _ref.read(brandingProvider),
        onStudio: _applyStudio,
      );
      await _reloadCaches(result);
      if (api is FirestoreApi &&
          _gotStudio &&
          _ref.read(setupRequiredProvider)) {
        _ref.read(setupRequiredProvider.notifier).state = false;
      }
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
      if (e.isStudioLocked) {
        // Locked by the platform admin: the gate takes over at once.
        onStudioLocked?.call(e);
      }
      if (!mounted) return;
      state = state.copyWith(
        phase: e.isOffline ? SyncPhase.offline : SyncPhase.error,
        message: e.isOffline
            ? 'Offline — will sync when connected.'
            : e.message,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        phase: SyncPhase.error,
        message: 'Sync failed: $e',
      );
    }
  }

  Future<void> _applyStudio(StudioBranding remote) async {
    _gotStudio = true;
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
    _ref.read(leavesRevisionProvider.notifier).state++;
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
