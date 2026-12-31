import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import '../database.dart';

/// The server this build talks to. Set at build time with
/// `--dart-define=STUDIOFLOW_API_URL=https://api.example.com`; the owner
/// can override it in Settings → Cloud (self-hosted servers).
const firebaseEndpoint = 'firestore://default';
const _customEndpoint = String.fromEnvironment('STUDIOFLOW_API_URL');
const defaultServerUrl = _customEndpoint != ''
    ? _customEndpoint
    : (String.fromEnvironment('FIREBASE_PROJECT_ID') != '' &&
          String.fromEnvironment('FIREBASE_API_KEY') != '' &&
          String.fromEnvironment('FIREBASE_APP_ID') != '' &&
          String.fromEnvironment('FIREBASE_SENDER_ID') != '')
    ? firebaseEndpoint
    : '';
const usingFirestore = defaultServerUrl == firebaseEndpoint;

/// The studio's cloud account on this device (no secrets — the refresh
/// token lives in the platform's secure storage, see TokenStore).
class CloudAccount {
  const CloudAccount({
    required this.serverUrl,
    required this.email,
    required this.studioId,
    required this.studioName,
    required this.ownerName,
    this.role = 'OWNER',
    this.employeeId = '',
  });

  final String serverUrl;
  final String email;
  final String studioId;
  final String studioName;

  /// The signed-in person's name (the owner, or the team member).
  final String ownerName;

  /// OWNER, or STAFF for a team member signed in on their own phone.
  final String role;

  /// For STAFF: their team record.
  final String employeeId;

  bool get isStaff => role == 'STAFF';

  Map<String, Object?> toJson() => {
    'serverUrl': serverUrl,
    'email': email,
    'studioId': studioId,
    'studioName': studioName,
    'ownerName': ownerName,
    'role': role,
    'employeeId': employeeId,
  };

  static CloudAccount? fromJson(Object? json) {
    if (json is! Map) return null;
    String s(String k) => json[k] is String ? json[k] as String : '';
    if (s('serverUrl').isEmpty || s('studioId').isEmpty) return null;
    return CloudAccount(
      serverUrl: s('serverUrl'),
      email: s('email'),
      studioId: s('studioId'),
      studioName: s('studioName'),
      ownerName: s('ownerName'),
      role: s('role') == 'STAFF' ? 'STAFF' : 'OWNER',
      employeeId: s('employeeId'),
    );
  }
}

/// Sync bookkeeping in the local key/value table: account, pull cursor,
/// hashes of what was last pushed, and bills already on the server.
class CloudStore {
  CloudStore(this._db);

  final AppDatabase _db;

  static const _accountKey = 'cloud.account';
  static const _cursorKey = 'cloud.cursor';
  static const _hashesKey = 'cloud.pushed';
  static const _lastSyncKey = 'cloud.lastSync';
  static const _billPrefix = 'cloud.bill.';

  Future<DateTime?> salaryInboxRead(String studioId) async {
    final raw = await _get('cloud.salaryInboxRead.$studioId');
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> markSalaryInboxRead(String studioId, DateTime at) =>
      _put('cloud.salaryInboxRead.$studioId', at.toUtc().toIso8601String());

  /// This installation's id (kept across sign-outs; not a secret).
  static const _deviceIdKey = 'device.id';

  /// Whether the owner turned on notifications on this phone (cleared
  /// with the account on sign-out, like the server registration).
  static const _pushKey = 'cloud.push';

  Future<String?> _get(String key) async => (await (_db.select(
    _db.syncMetadata,
  )..where((t) => t.key.equals(key))).getSingleOrNull())?.value;

  Future<void> _put(String key, String value) => _db
      .into(_db.syncMetadata)
      .insertOnConflictUpdate(
        SyncMetadataCompanion(
          key: Value(key),
          value: Value(value),
          updatedAt: Value(DateTime.now()),
        ),
      );

  Future<Map<String, dynamic>?> groomingDraft(String scope) async {
    final value = await _get('cloud.grooming.$scope');
    return value == null
        ? null
        : (jsonDecode(value) as Map).cast<String, dynamic>();
  }

  Future<void> saveGroomingDraft(
    String scope,
    Map<String, dynamic>? value,
  ) async {
    final key = 'cloud.grooming.$scope';
    if (value == null) {
      await (_db.delete(
        _db.syncMetadata,
      )..where((t) => t.key.equals(key))).go();
    } else {
      await _put(key, jsonEncode(value));
    }
  }

  /// A stable random id for this installation, created on first use.
  Future<String> deviceId() async {
    final existing = await _get(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final r = Random.secure();
    final id =
        'dev-${List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
    await _put(_deviceIdKey, id);
    return id;
  }

  /// Counter mode: this device sits at the studio counter. Anyone can
  /// bill; owner screens need the owner's Google account. Kept across
  /// sign-outs (it describes the device, not the account).
  static const _counterKey = 'device.counter';

  Future<bool> counterMode() async => await _get(_counterKey) == 'on';

  Future<void> setCounterMode(bool on) => _put(_counterKey, on ? 'on' : 'off');

  Future<bool> pushEnabled() async => await _get(_pushKey) == 'on';

  Future<void> setPushEnabled(bool on) => _put(_pushKey, on ? 'on' : 'off');

  Future<CloudAccount?> account() async {
    final raw = await _get(_accountKey);
    if (raw == null) return null;
    try {
      return CloudAccount.fromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  // This binding survives sign-out so local records never migrate into
  // a different owner's studio on a shared device.
  Future<String?> binding() => _get('device.firebaseBinding');
  Future<void> bind(String value) => _put('device.firebaseBinding', value);

  Future<void> saveAccount(CloudAccount account) =>
      _put(_accountKey, jsonEncode(account.toJson()));

  /// Forgets the account and all sync bookkeeping (local data stays).
  Future<void> clear() =>
      (_db.delete(_db.syncMetadata)..where((t) => t.key.like('cloud.%'))).go();

  Future<int> cursor() async => int.tryParse(await _get(_cursorKey) ?? '') ?? 0;

  Future<void> setCursor(int value) => _put(_cursorKey, '$value');

  Future<Map<String, String>> pushedHashes() async {
    final raw = await _get(_hashesKey);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return {
          for (final e in decoded.entries)
            if (e.value is String) '${e.key}': e.value as String,
        };
      }
    } on FormatException {
      // Fall through: re-push everything (idempotent).
    }
    return {};
  }

  Future<void> savePushedHashes(Map<String, String> hashes) =>
      _put(_hashesKey, jsonEncode(hashes));

  Future<DateTime?> lastSync() async {
    final raw = await _get(_lastSyncKey);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> setLastSync(DateTime at) =>
      _put(_lastSyncKey, at.toUtc().toIso8601String());

  /// Bill id → server state hash ("<invoice>|<status>|<payments>").
  Future<Map<String, String>> uploadedBills() async {
    final rows = await (_db.select(
      _db.syncMetadata,
    )..where((t) => t.key.like('$_billPrefix%'))).get();
    return {for (final r in rows) r.key.substring(_billPrefix.length): r.value};
  }

  Future<void> markBillUploaded(String billId, String state) =>
      _put('$_billPrefix$billId', state);
}
