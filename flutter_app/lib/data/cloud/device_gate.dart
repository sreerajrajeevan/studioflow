import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../app/state.dart';
import '../../branding/studio_branding.dart';
import '../database.dart';
import '../providers.dart';
import 'cloud_api.dart';
import 'cloud_store.dart';
import 'sync_controller.dart';

/// What the device lets you do right now.
enum GateState {
  /// Working normally.
  open,

  /// The studio isn't online yet: sign in with Google once to continue.
  goOnline,

  /// No answer from the server for too long (or the clock was changed):
  /// connect to continue.
  needsInternet,

  /// The platform admin locked this studio.
  locked,

  /// The owner removed this team member; their phone was wiped.
  removed,
}

/// The last answer from the server's check-in, kept in secure storage.
@immutable
class DeviceLease {
  const DeviceLease({
    this.lastCheckIn,
    this.lastSeen,
    this.locked = false,
    this.message = '',
    this.contact = '',
    this.maxOfflineHours = 24,
  });

  /// This device's clock when the server last ANSWERED a check-in. Only a
  /// real answer moves it: signal alone, or a request cut off before the
  /// reply, never does.
  final DateTime? lastCheckIn;

  /// The latest this device's clock has ever read (catches the clock being
  /// set back to stretch the offline time).
  final DateTime? lastSeen;
  final bool locked;
  final String message;
  final String contact;
  final int maxOfflineHours;

  DeviceLease copyWith({
    DateTime? lastCheckIn,
    DateTime? lastSeen,
    bool? locked,
    String? message,
    String? contact,
    int? maxOfflineHours,
  }) =>
      DeviceLease(
        lastCheckIn: lastCheckIn ?? this.lastCheckIn,
        lastSeen: lastSeen ?? this.lastSeen,
        locked: locked ?? this.locked,
        message: message ?? this.message,
        contact: contact ?? this.contact,
        maxOfflineHours: maxOfflineHours ?? this.maxOfflineHours,
      );

  Map<String, Object?> toJson() => {
        'lastCheckIn': lastCheckIn?.toUtc().toIso8601String(),
        'lastSeen': lastSeen?.toUtc().toIso8601String(),
        'locked': locked,
        'message': message,
        'contact': contact,
        'maxOfflineHours': maxOfflineHours,
      };

  static DeviceLease fromJson(Object? json) {
    if (json is! Map) return const DeviceLease();
    DateTime? at(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
    final hours = json['maxOfflineHours'];
    return DeviceLease(
      lastCheckIn: at(json['lastCheckIn']),
      lastSeen: at(json['lastSeen']),
      locked: json['locked'] == true,
      message: json['message'] is String ? json['message'] as String : '',
      contact: json['contact'] is String ? json['contact'] as String : '',
      maxOfflineHours: hours is int && hours > 0 ? hours : 24,
    );
  }
}

/// Where the lease lives. Secure storage on phones, memory in tests.
abstract class LeaseStore {
  Future<DeviceLease> read();
  Future<void> write(DeviceLease lease);
}

class SecureLeaseStore implements LeaseStore {
  SecureLeaseStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _key = 'device.lease';

  @override
  Future<DeviceLease> read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return const DeviceLease();
    try {
      return DeviceLease.fromJson(jsonDecode(raw));
    } on FormatException {
      return const DeviceLease();
    }
  }

  @override
  Future<void> write(DeviceLease lease) =>
      _storage.write(key: _key, value: jsonEncode(lease.toJson()));
}

class MemoryLeaseStore implements LeaseStore {
  DeviceLease lease = const DeviceLease();

  @override
  Future<DeviceLease> read() async => lease;

  @override
  Future<void> write(DeviceLease value) async => lease = value;
}

final leaseStoreProvider = Provider<LeaseStore>((ref) => SecureLeaseStore());

/// The server this build talks to (empty = none). Overridden in tests.
final serverAddressProvider = Provider<String>((ref) => defaultServerUrl);

/// The device's clock. Overridden in tests.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// How long a clock change may differ before it counts as tampering
/// (time zone hops, network time corrections).
const clockSlack = Duration(minutes: 10);

/// Decides whether the app may be used: studio online, not locked, and
/// heard from the server within the offline limit.
class DeviceGateController extends StateNotifier<GateState>
    with WidgetsBindingObserver {
  DeviceGateController(this._ref) : super(GateState.open);

  final Ref _ref;
  DeviceLease _lease = const DeviceLease();
  Timer? _timer;
  bool _checking = false;
  DateTime? _lastAttempt;
  DateTime? _lastPersist;

  /// The gate does nothing until [start] (the app's main does it; widget
  /// tests that don't care about it never start it).
  bool _started = false;
  bool _observing = false;

  /// Real time since the last answer while the app stays open, which the
  /// phone's clock setting can't change.
  Stopwatch? _sinceCheckIn;
  Duration _stopwatchBase = Duration.zero;

  DeviceLease get lease => _lease;
  bool get checking => _checking;

  DateTime _now() => _ref.read(clockProvider)();
  CloudAccount? get _account => _ref.read(cloudProvider).account;

  /// The gate applies once the build has a server or the studio is online.
  bool get _enforced =>
      _ref.read(serverAddressProvider).isNotEmpty || _account != null;

  /// Loads the lease, then checks every 30 seconds (and on resume).
  Future<void> start({bool timers = true}) async {
    _started = true;
    _lease = await _ref.read(leaseStoreProvider).read();
    evaluate();
    if (!timers) return;
    WidgetsBinding.instance.addObserver(this);
    _observing = true;
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => tick());
    unawaited(tick(force: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(tick(force: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Notes the clock, re-decides, and checks in when due: every 5 minutes
  /// normally, every 30 seconds while blocked.
  Future<void> tick({bool force = false}) async {
    final now = _now();
    final seen = _lease.lastSeen;
    if (seen == null || now.isAfter(seen)) {
      _lease = _lease.copyWith(lastSeen: now);
      if (_lastPersist == null ||
          now.difference(_lastPersist!) > const Duration(minutes: 2)) {
        _lastPersist = now;
        await _persist();
      }
    }
    evaluate();
    final blocked = state != GateState.open;
    final due = _lastAttempt == null ||
        now.difference(_lastAttempt!).abs() >=
            (blocked ? const Duration(seconds: 30) : const Duration(minutes: 5));
    if (force || due) await checkIn();
  }

  /// Asks the server. Only a real answer extends the offline allowance,
  /// and that answer carries any lock.
  Future<void> checkIn() async {
    final cloud = _ref.read(cloudProvider.notifier);
    final api = cloud.api;
    final account = _account;
    if (!_started || api == null || account == null || _checking) {
      evaluate();
      return;
    }
    _checking = true;
    _lastAttempt = _now();
    try {
      final body = await api.get('/device/status') as Map<String, dynamic>;
      if (body['access'] == 'REMOVED' && account.isStaff) {
        await _removeThisPhone();
        return;
      }
      final now = _now();
      final hours = body['maxOfflineHours'];
      _lease = _lease.copyWith(
        lastCheckIn: now,
        lastSeen: (_lease.lastSeen == null || now.isAfter(_lease.lastSeen!))
            ? now
            : _lease.lastSeen,
        locked: body['locked'] == true,
        message: '${body['message'] ?? ''}',
        contact: '${body['contact'] ?? ''}',
        maxOfflineHours: hours is int && hours > 0 ? hours : 24,
      );
      _sinceCheckIn = Stopwatch()..start();
      _stopwatchBase = Duration.zero;
      await _persist();
    } on CloudApiException catch (e) {
      if (e.isStudioLocked) {
        await lockFrom(e);
      } else if (e.isAuth && account.isStaff) {
        // The owner removed them (or made them inactive).
        await _removeThisPhone();
        return;
      } else if (e.isAuth) {
        await cloud.signOut();
      }
      // Offline or a server hiccup: nothing changes — the clock keeps
      // running toward the offline limit.
    } finally {
      _checking = false;
      evaluate();
    }
  }

  /// A 423 from any request (sync, billing): lock straight away.
  Future<void> lockFrom(CloudApiException e) async {
    _lease = _lease.copyWith(
      locked: true,
      message: e.message,
      contact: e.contact ?? _lease.contact,
    );
    await _persist();
    evaluate();
  }

  /// Works out the state from the lease and the clock. No network.
  void evaluate() {
    if (!mounted) return;
    if (state == GateState.removed) return;
    if (!_started || !_enforced || _ref.read(setupRequiredProvider)) {
      state = GateState.open;
      return;
    }
    // Not online yet, or signed out on this device: sign in to continue.
    if (_account == null || _ref.read(cloudProvider.notifier).api == null) {
      state = GateState.goOnline;
      return;
    }
    if (_lease.locked) {
      state = GateState.locked;
      return;
    }
    state = _withinOfflineLimit() ? GateState.open : GateState.needsInternet;
  }

  bool _withinOfflineLimit() {
    final last = _lease.lastCheckIn;
    if (last == null) return false;
    final now = _now();
    // The clock went backwards past anything it has shown before.
    final seen = _lease.lastSeen;
    if (seen != null && now.isBefore(seen.subtract(clockSlack))) return false;
    if (now.isBefore(last.subtract(clockSlack))) return false;
    var offline = now.difference(last);
    // While the app stays open, real elapsed time wins over the clock.
    final watch = _sinceCheckIn;
    if (watch != null) {
      final real = _stopwatchBase + watch.elapsed;
      if (real > offline + clockSlack) return false;
      if (real > offline) offline = real;
    }
    return offline < Duration(hours: _lease.maxOfflineHours);
  }

  /// Closes the "removed" notice; the phone is back at the welcome screen.
  void acknowledgeRemoval() {
    state = GateState.open;
    evaluate();
  }

  /// A team member's access was removed: sign out and erase the studio's
  /// data from this phone.
  Future<void> _removeThisPhone() async {
    await _ref.read(cloudProvider.notifier).signOut();
    await eraseStudioData(_ref.read(appDatabaseProvider));
    _lease = const DeviceLease();
    await _persist();
    _ref.read(brandingProvider.notifier).state = genericStudioBranding;
    _ref.read(setupRequiredProvider.notifier).state = true;
    _ref.read(activeStaffProvider.notifier).state = null;
    _ref.read(roleProvider.notifier).state = AppRole.owner;
    await _ref.read(catalogProvider.notifier).refreshFromRepository();
    await _ref.read(catalogAdminProvider.notifier).load();
    await _ref.read(employeesAdminProvider.notifier).refresh();
    _ref.invalidate(staffListProvider);
    await _ref.read(attendanceProvider.notifier).load();
    if (mounted) state = GateState.removed;
  }

  /// Forgets everything (after signing in to a different studio).
  Future<void> reset() async {
    _lease = const DeviceLease();
    _sinceCheckIn = null;
    await _persist();
    evaluate();
  }

  Future<void> _persist() => _ref.read(leaseStoreProvider).write(_lease);

  /// Tests: pretend [elapsed] of real time passed since the last answer.
  @visibleForTesting
  void debugElapse(Duration elapsed) {
    _sinceCheckIn ??= Stopwatch();
    _stopwatchBase += elapsed;
  }
}

/// Deletes every row of every table (studio settings, menu, team, bills…).
Future<void> eraseStudioData(AppDatabase db) async {
  // Rows reference each other (lines → bills → …); switch the checks off
  // for the wipe. The pragma can't change inside a transaction.
  await db.customStatement('PRAGMA foreign_keys = OFF');
  try {
    await db.transaction(() async {
      for (final table in db.allTables.toList().reversed) {
        await db.delete(table).go();
      }
    });
  } finally {
    await db.customStatement('PRAGMA foreign_keys = ON');
  }
}

final deviceGateProvider =
    StateNotifierProvider<DeviceGateController, GateState>(
  (ref) {
    final controller = DeviceGateController(ref);
    ref.read(cloudProvider.notifier).onStudioLocked =
        (e) => unawaited(controller.lockFrom(e));
    // Re-decide when the account or setup state changes.
    ref.listen(cloudProvider.select((c) => c.account), (_, __) {
      controller.evaluate();
      if (ref.read(cloudProvider).account != null) {
        unawaited(controller.checkIn());
      }
    });
    ref.listen(setupRequiredProvider, (_, __) => controller.evaluate());
    return controller;
  },
);
