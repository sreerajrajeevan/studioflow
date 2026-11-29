import 'package:drift/drift.dart';

import '../core/pin_hash.dart';
import 'database.dart';

/// Owner and team PINs for the on-device lock, kept as PBKDF2 hashes in
/// the local key/value table (never the PINs themselves).
class SecurityStore {
  SecurityStore(this._db);

  final AppDatabase _db;

  static const ownerKey = 'pin.owner';
  static String staffKey(String employeeId) => 'pin.staff.$employeeId';

  Future<String?> _get(String key) async {
    final row = await (_db.select(_db.syncMetadata)
          ..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> _put(String key, String value) =>
      _db.into(_db.syncMetadata).insertOnConflictUpdate(
            SyncMetadataCompanion(
              key: Value(key),
              value: Value(value),
              updatedAt: Value(DateTime.now()),
            ),
          );

  Future<void> _delete(String key) =>
      (_db.delete(_db.syncMetadata)..where((t) => t.key.equals(key))).go();

  /// The lock is on whenever the owner has a PIN.
  Future<bool> isLockEnabled() async => await _get(ownerKey) != null;

  Future<void> setOwnerPin(String pin) => _put(ownerKey, PinHash.hash(pin));

  Future<bool> verifyOwnerPin(String pin) async {
    final stored = await _get(ownerKey);
    return stored != null && PinHash.verify(pin, stored);
  }

  /// Turns the lock off (and forgets every team PIN with it).
  Future<void> disableLock() async {
    await _db.transaction(() async {
      await (_db.delete(_db.syncMetadata)
            ..where((t) => t.key.like('pin.%')))
          .go();
    });
  }

  Future<void> setStaffPin(String employeeId, String pin) =>
      _put(staffKey(employeeId), PinHash.hash(pin));

  Future<void> clearStaffPin(String employeeId) =>
      _delete(staffKey(employeeId));

  Future<bool> verifyStaffPin(String employeeId, String pin) async {
    final stored = await _get(staffKey(employeeId));
    return stored != null && PinHash.verify(pin, stored);
  }

  /// Ids of team members who have a PIN.
  Future<Set<String>> staffWithPins() async {
    final rows = await (_db.select(_db.syncMetadata)
          ..where((t) => t.key.like('pin.staff.%')))
        .get();
    return {for (final r in rows) r.key.substring('pin.staff.'.length)};
  }
}
