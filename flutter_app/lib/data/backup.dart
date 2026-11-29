import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'database.dart';

/// Full-device backup and restore of the studio's data.
///
/// A backup is a consistent, compacted copy of the SQLite database made
/// with `VACUUM INTO` while the app keeps running — every table (profile,
/// catalog, team, attendance, bills, payroll, drafts) in one file. Restore
/// validates a file BEFORE touching the live database, then swaps it in;
/// the app must restart afterwards so every cache reloads from the
/// restored data. Older backups are upgraded by the normal migrations on
/// the next start; backups from a NEWER app version are refused.

const backupFileExtension = 'sfbackup';

/// What a backup file contains, read without modifying it.
class BackupInfo {
  const BackupInfo({
    required this.schemaVersion,
    required this.studioName,
    required this.services,
    required this.employees,
    required this.bills,
  });

  final int schemaVersion;
  final String? studioName;
  final int services;
  final int employees;
  final int bills;
}

class BackupException implements Exception {
  BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

String _two(int v) => v.toString().padLeft(2, '0');

String backupFileName(DateTime now) =>
    'studioflow-backup-${now.year}${_two(now.month)}${_two(now.day)}-'
    '${_two(now.hour)}${_two(now.minute)}.$backupFileExtension';

/// Writes a consistent copy of [db] into [directory] (default: the app's
/// temporary directory) and returns the file.
Future<File> createBackup(AppDatabase db, {Directory? directory}) async {
  final dir = directory ?? await getTemporaryDirectory();
  final file = File('${dir.path}/${backupFileName(DateTime.now())}');
  if (await file.exists()) await file.delete();
  // VACUUM INTO takes a literal; escape quotes in the path.
  final escaped = file.path.replaceAll("'", "''");
  await db.customStatement("VACUUM INTO '$escaped'");
  if (!await file.exists() || await file.length() == 0) {
    throw BackupException('The backup could not be written.');
  }
  return file;
}

const _sqliteHeader = 'SQLite format 3';

/// Reads [file] read-only and checks it is a StudioFlow backup this app
/// version can restore.
Future<BackupInfo> inspectBackup(File file, {required int currentSchema}) async {
  if (!await file.exists()) {
    throw BackupException('The selected file does not exist.');
  }
  final raf = await file.open();
  List<int> head;
  try {
    head = await raf.read(16);
  } finally {
    await raf.close();
  }
  if (head.length < 15 ||
      String.fromCharCodes(head.take(15)) != _sqliteHeader) {
    throw BackupException('This is not a StudioFlow backup file.');
  }
  final raw = sqlite.sqlite3.open(file.path, mode: sqlite.OpenMode.readOnly);
  try {
    final tables = {
      for (final row
          in raw.select("SELECT name FROM sqlite_master WHERE type='table'"))
        row['name'] as String,
    };
    const required = {
      'studio_profiles',
      'service_categories',
      'services',
      'employees',
    };
    if (!tables.containsAll(required)) {
      throw BackupException('This file is not a StudioFlow backup.');
    }
    final version =
        raw.select('PRAGMA user_version').first.columnAt(0) as int? ?? 0;
    if (version > currentSchema) {
      throw BackupException(
        'This backup was made by a newer version of StudioFlow. '
        'Update the app, then restore it.',
      );
    }
    int count(String table) => tables.contains(table)
        ? (raw.select('SELECT COUNT(*) AS c FROM $table').first['c'] as int)
        : 0;
    final profile = raw.select(
      'SELECT business_name FROM studio_profiles WHERE id = 1',
    );
    return BackupInfo(
      schemaVersion: version,
      studioName:
          profile.isEmpty ? null : profile.first['business_name'] as String?,
      services: count('services'),
      employees: count('employees'),
      bills: count('bills'),
    );
  } on sqlite.SqliteException {
    throw BackupException('The backup file is damaged and cannot be read.');
  } finally {
    raw.close();
  }
}

/// The on-device database file (see [AppDatabase.device]).
Future<File> deviceDatabaseFile() async {
  final dir = await getApplicationDocumentsDirectory();
  return File('${dir.path}/studioflow.db');
}

/// Replaces the device database with [backup]. Validates first, keeps the
/// current database as `studioflow.db.before-restore` so a mistaken
/// restore can be undone by support, closes [db], and swaps the file.
/// The caller must restart the app afterwards — [db] is closed.
Future<BackupInfo> restoreBackup(
  File backup,
  AppDatabase db, {
  File? target,
}) async {
  final info = await inspectBackup(backup, currentSchema: db.schemaVersion);
  final dest = target ?? await deviceDatabaseFile();
  // Stage the copy next to the destination first so a failed copy can
  // never leave a half-written live database.
  final staged = File('${dest.path}.restoring');
  if (await staged.exists()) await staged.delete();
  await backup.copy(staged.path);
  await db.close();
  if (await dest.exists()) {
    final previous = File('${dest.path}.before-restore');
    if (await previous.exists()) await previous.delete();
    await dest.rename(previous.path);
  }
  for (final suffix in ['-wal', '-shm', '-journal']) {
    final side = File('${dest.path}$suffix');
    if (await side.exists()) await side.delete();
  }
  await staged.rename(dest.path);
  return info;
}

/// Folder for automatic on-device backups.
Future<Directory> autoBackupDirectory() async {
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory('${docs.path}/backups');
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

/// Automatic backups on this device, newest first.
Future<List<File>> listAutoBackups() async {
  final dir = await autoBackupDirectory();
  final files = await dir
      .list()
      .where((e) => e is File && e.path.endsWith('.$backupFileExtension'))
      .cast<File>()
      .toList();
  files.sort((a, b) => b.path.compareTo(a.path));
  return files;
}

/// Makes a daily automatic backup (at most one per [interval]) and keeps
/// the newest [keep]. Protects against a corrupted database or a
/// mistaken bulk edit; it does NOT protect against losing the device —
/// that needs an exported backup or (later) the cloud sync.
Future<File?> autoBackupIfDue(
  AppDatabase db, {
  Duration interval = const Duration(hours: 20),
  int keep = 7,
}) async {
  final existing = await listAutoBackups();
  if (existing.isNotEmpty) {
    final newest = await existing.first.lastModified();
    if (DateTime.now().difference(newest) < interval) return null;
  }
  final file = await createBackup(db, directory: await autoBackupDirectory());
  final all = await listAutoBackups();
  for (final old in all.skip(keep)) {
    await old.delete();
  }
  return file;
}
