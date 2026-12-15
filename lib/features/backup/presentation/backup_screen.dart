import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backup/ledger_backup.dart';
import '../../../core/providers/database_provider.dart';
import '../../../core/providers/cloud_operation_queue.dart';

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Backup & restore')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.backup_outlined,
                    size: 42,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Protect your financial records',
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Create a portable copy of your accounts, categories, '
                    'transactions, transfer links, and transaction revision history. '
                    'Keep a copy outside this device.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _busy ? null : _createBackup,
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Create backup'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _restoreBackup,
                    icon: const Icon(Icons.restore_outlined),
                    label: const Text('Restore from backup'),
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 16),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    const Text(
                      'Processing backup…',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            elevation: 0,
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Important privacy notice',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onErrorContainer,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Backup files are currently unencrypted JSON and contain '
                    'sensitive financial information. Store them privately and '
                    'do not post or send them to untrusted people. Restoring a '
                    'backup replaces all current local LedgerPulse records on '
                    'this device with the records in that file.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const ListTile(
            contentPadding: EdgeInsets.symmetric(horizontal: 8),
            leading: Icon(Icons.offline_pin_outlined),
            title: Text('Works offline'),
            subtitle: Text(
              'Backup and restore use local files. No account, cloud service, '
              'subscription, or billing activation is required.',
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _createBackup() async {
    setState(() => _busy = true);
    try {
      final backup = await ref.read(databaseProvider).createBackup();
      final bytes = Uint8List.fromList(utf8.encode(backup.toJson()));
      final now = DateTime.now();
      final stamp = '${now.year.toString().padLeft(4, '0')}'
          '${now.month.toString().padLeft(2, '0')}'
          '${now.day.toString().padLeft(2, '0')}_'
          '${now.hour.toString().padLeft(2, '0')}'
          '${now.minute.toString().padLeft(2, '0')}'
          '${now.second.toString().padLeft(2, '0')}';
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Save LedgerPulse backup',
        fileName: 'ledgerpulse_backup_$stamp.json',
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: bytes,
      );
      if (!mounted) return;
      if (savedPath == null) {
        _showMessage('Backup save was cancelled.');
      } else {
        _showMessage(
          'Backup created. Keep the JSON file in a private, safe location.',
        );
      }
    } catch (error) {
      if (mounted) _showMessage('Could not create backup: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup() async {
    setState(() => _busy = true);
    try {
      final selected = await FilePicker.platform.pickFiles(
        dialogTitle: 'Choose a LedgerPulse backup',
        type: FileType.custom,
        allowedExtensions: const ['json'],
        allowMultiple: false,
        withData: true,
      );
      if (!mounted) return;
      if (selected == null || selected.files.isEmpty) return;
      final bytes = selected.files.single.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw const FormatException(
          'The selected file could not be read. Choose a local JSON backup.',
        );
      }
      if (bytes.length > 25 * 1024 * 1024) {
        throw const FormatException('Backup file is larger than 25 MB.');
      }
      final backup = LedgerBackup.fromJson(utf8.decode(bytes));
      final confirmed = await _confirmRestore(backup);
      if (!mounted || confirmed != true) return;

      await ref.read(cloudOperationQueueProvider).run(
            () => ref.read(databaseProvider).restoreBackup(backup),
          );
      if (mounted) {
        _showMessage('Backup restored successfully.');
      }
    } on FormatException catch (error) {
      if (mounted) _showMessage('Backup file rejected: ${error.message}');
    } catch (error) {
      if (mounted) _showMessage('Could not restore backup: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _confirmRestore(LedgerBackup backup) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Replace local data?'),
        content: Text(
          'This backup contains:\n'
          '• ${backup.accountCount} accounts\n'
          '• ${backup.categoryCount} categories\n'
          '• ${backup.budgetCount} budgets\n'
          '• ${backup.budgetAllocationCount} category budget limits\n'
          '• ${backup.transactionCount} transactions\n'
          '• ${backup.revisionCount} revision records\n\n'
          'Continuing will replace all current local LedgerPulse data. '
          'This action cannot be undone. Create a backup of the current data '
          'before continuing if you may need it later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Replace local data'),
          ),
        ],
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }
}
