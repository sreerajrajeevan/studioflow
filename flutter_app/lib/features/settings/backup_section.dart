import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/error_reporting.dart';
import '../../core/format.dart';
import '../../data/backup.dart';
import '../../data/providers.dart';

/// Back up / restore controls for Settings → Data.
class BackupActions extends ConsumerStatefulWidget {
  const BackupActions({super.key});

  @override
  ConsumerState<BackupActions> createState() => _BackupActionsState();
}

class _BackupActionsState extends ConsumerState<BackupActions> {
  bool _busy = false;

  Future<void> _backup() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final file = await createBackup(ref.read(appDatabaseProvider));
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: 'StudioFlow backup',
          text: 'StudioFlow backup — keep this file somewhere safe '
              '(Google Drive, email to yourself).',
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Backup failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareDiagnostics() async {
    final messenger = ScaffoldMessenger.of(context);
    final log = await ErrorReporting.logFile();
    if (log == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('No errors have been recorded.')),
      );
      return;
    }
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(log.path)],
        subject: 'StudioFlow diagnostics',
      ),
    );
  }

  Future<void> _restore() async {
    final messenger = ScaffoldMessenger.of(context);
    final source = await _chooseSource();
    if (source == null || !mounted) return;
    final db = ref.read(appDatabaseProvider);
    BackupInfo info;
    try {
      info = await inspectBackup(source, currentSchema: db.schemaVersion);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
      return;
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: Text(
          '${info.studioName ?? 'Unnamed studio'}\n'
          '${info.services} services · ${info.employees} team members · '
          '${info.bills} bills\n\n'
          'Everything currently on this device will be REPLACED by the '
          'backup. StudioFlow will close when it finishes — open it again '
          'to continue.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm_restore'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Replace and restore'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await restoreBackup(source, db);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Restore complete'),
          content: const Text(
            'StudioFlow will now close. Open it again to use the restored '
            'data.',
          ),
          actions: [
            FilledButton(
              onPressed: () => SystemNavigator.pop(),
              child: const Text('Close app'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text('Restore failed: $e')));
    }
  }

  /// A file from the device (exported backup) or an automatic backup.
  Future<File?> _chooseSource() async {
    final autos = await listAutoBackups();
    if (!mounted) return null;
    return showModalBottomSheet<File>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Restore from', style: theme.textTheme.titleLarge),
                const SizedBox(height: 12),
                ListTile(
                  leading: const Icon(Icons.folder_open_outlined),
                  title: const Text('Choose a backup file'),
                  subtitle: Text(
                    'A .$backupFileExtension file you exported or received',
                  ),
                  onTap: () async {
                    final file = await _pickBackupFile();
                    if (!sheetContext.mounted) return;
                    Navigator.of(sheetContext).pop(file);
                  },
                ),
                if (autos.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Automatic backups on this device',
                    style: theme.textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  for (final file in autos)
                    ListTile(
                      leading: const Icon(Icons.history_rounded),
                      title: Text(_autoLabel(file)),
                      onTap: () => Navigator.of(sheetContext).pop(file),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// Picks a file. Android often hands back a content:// URI with no
  /// file path, so the bytes are copied into a temporary file first.
  Future<File?> _pickBackupFile() async {
    final picked = await FilePicker.pickFile(type: FileType.any);
    if (picked == null) return null;
    final path = picked.path;
    if (path != null) return File(path);
    final dir = await getTemporaryDirectory();
    final copy = File('${dir.path}/restore-${picked.name}');
    await copy.writeAsBytes(await picked.readAsBytes(), flush: true);
    return copy;
  }

  String _autoLabel(File file) {
    final modified = file.lastModifiedSync();
    return '${formatLongDate(modified)} · ${formatTime(modified)}';
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        FilledButton.tonalIcon(
          key: const ValueKey('backup_now'),
          onPressed: _busy ? null : _backup,
          icon: const Icon(Icons.cloud_upload_outlined),
          label: const Text('Back up now'),
        ),
        OutlinedButton.icon(
          key: const ValueKey('restore_backup'),
          onPressed: _busy ? null : _restore,
          icon: const Icon(Icons.settings_backup_restore_rounded),
          label: const Text('Restore'),
        ),
        TextButton.icon(
          onPressed: _busy ? null : _shareDiagnostics,
          icon: const Icon(Icons.bug_report_outlined),
          label: const Text('Share diagnostics'),
        ),
      ],
    );
  }
}
