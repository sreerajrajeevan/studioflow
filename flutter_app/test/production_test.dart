import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/data/backup.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/features/billing/invoice_document.dart';

/// Production release basics: backup/restore and real UPI payloads.
void main() {
  group('backup and restore', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('sf_backup_');
    });
    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('a backup restores the studio exactly as it was', () async {
      final live = File('${dir.path}/live.db');
      var db = AppDatabase.forTesting(NativeDatabase(live));
      await seedSampleDataIfEmpty(db);
      await DriftStudioConfigRepository(db).save(
        genericStudioBranding.copyWith(
          businessName: 'Backup Studio',
          businessType: BusinessType.beautySpa,
        ),
      );
      final backupDir = Directory('${dir.path}/out')..createSync();
      final backup = await createBackup(db, directory: backupDir);
      expect(backup.path, endsWith('.$backupFileExtension'));

      final info = await inspectBackup(backup, currentSchema: db.schemaVersion);
      expect(info.studioName, 'Backup Studio');
      expect(info.services, 10);
      expect(info.employees, greaterThan(0));
      expect(info.schemaVersion, db.schemaVersion);

      // Change the live data after the backup was taken…
      await DriftStudioConfigRepository(db).save(
        genericStudioBranding.copyWith(businessName: 'Changed Later'),
      );
      // …then restore: the backup wins, including the preferences.
      await restoreBackup(backup, db, target: live);
      expect(File('${live.path}.before-restore').existsSync(), isTrue);
      db = AppDatabase.forTesting(NativeDatabase(live));
      final restored = await DriftStudioConfigRepository(db).load();
      expect(restored!.businessName, 'Backup Studio');
      expect(restored.businessType, BusinessType.beautySpa);
      expect(await DriftServiceRepository(db).listActive(), hasLength(10));
      await db.close();
    });

    test('files that are not backups are refused', () async {
      final text = File('${dir.path}/notes.txt')
        ..writeAsStringSync('hello, not a database at all');
      expect(
        () => inspectBackup(text, currentSchema: 6),
        throwsA(isA<BackupException>()),
      );
    });

    test('backups from a newer app version are refused', () async {
      final live = File('${dir.path}/live.db');
      final db = AppDatabase.forTesting(NativeDatabase(live));
      await seedSampleDataIfEmpty(db);
      final backup = await createBackup(db, directory: dir);
      await db.close();
      expect(
        () => inspectBackup(backup, currentSchema: 1),
        throwsA(isA<BackupException>()),
      );
    });

    test('backup file names sort by time', () {
      final a = backupFileName(DateTime(2026, 1, 2, 9, 5));
      final b = backupFileName(DateTime(2026, 1, 10, 8, 0));
      expect(a.compareTo(b), lessThan(0));
    });
  });

  group('UPI', () {
    test('the payload pays the studio the exact amount', () {
      final payload = buildUpiPayload(
        upiId: 'glowstudio@okhdfcbank',
        payeeName: 'Glow Studio',
        amountPaise: 129950,
        note: upiNoteFor('Glow Studio'),
      )!;
      final uri = Uri.parse(payload);
      expect(uri.scheme, 'upi');
      expect(uri.queryParameters['pa'], 'glowstudio@okhdfcbank');
      expect(uri.queryParameters['pn'], 'Glow Studio');
      expect(uri.queryParameters['am'], '1299.50');
      expect(uri.queryParameters['cu'], 'INR');
      expect(uri.queryParameters['tn'], 'Bill at Glow Studio');
    });

    test('UPI IDs are validated', () {
      expect(isValidUpiId('glow.studio@okicici'), isTrue);
      expect(isValidUpiId('9876543210@ybl'), isTrue);
      expect(isValidUpiId('no-at-sign'), isFalse);
      expect(isValidUpiId('a@'), isFalse);
      expect(isValidUpiId('@bank'), isFalse);
    });

    test('notes stay short', () {
      expect(upiNoteFor('A' * 80).length, lessThanOrEqualTo(40));
    });
  });
}
