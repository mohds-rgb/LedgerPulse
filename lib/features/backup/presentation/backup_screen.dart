import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backup/ledger_backup.dart';
import '../../../core/localization/ledger_text.dart';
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
      appBar: AppBar(title: Text(ledgerText(context, en: 'Backup & restore', ar: 'النسخ الاحتياطي والاستعادة'))),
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
                  Icon(Icons.backup_outlined, size: 42, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(height: 12),
                  Text(
                    ledgerText(context, en: 'Protect your financial records', ar: 'احمِ سجلاتك المالية'),
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    ledgerText(
                      context,
                      en: 'Create a portable copy of your accounts, categories, transactions, transfer links, and transaction revision history. Keep a copy outside this device.',
                      ar: 'أنشئ نسخة قابلة للنقل من حساباتك وفئاتك ومعاملاتك وروابط التحويل وسجل مراجعات المعاملات. احتفظ بنسخة خارج هذا الجهاز.',
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _busy ? null : _createBackup,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(ledgerText(context, en: 'Create backup', ar: 'إنشاء نسخة احتياطية')),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _restoreBackup,
                    icon: const Icon(Icons.restore_outlined),
                    label: Text(ledgerText(context, en: 'Restore from backup', ar: 'الاستعادة من نسخة احتياطية')),
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 16),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Text(ledgerText(context, en: 'Processing backup…', ar: 'جارٍ معالجة النسخة الاحتياطية…'), textAlign: TextAlign.center),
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
                      Icon(Icons.warning_amber_rounded, color: Theme.of(context).colorScheme.onErrorContainer),
                      const SizedBox(width: 8),
                      Text(
                        ledgerText(context, en: 'Important privacy notice', ar: 'تنبيه مهم بشأن الخصوصية'),
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Theme.of(context).colorScheme.onErrorContainer),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    ledgerText(
                      context,
                      en: 'Backup files are currently unencrypted JSON and contain sensitive financial information. Store them privately and do not post or send them to untrusted people. Restoring a backup replaces all current local LedgerPulse records on this device with the records in that file.',
                      ar: 'ملفات النسخ الاحتياطي حالياً بصيغة JSON غير مشفّرة وتحتوي على معلومات مالية حساسة. احتفظ بها في مكان خاص ولا تنشرها أو ترسلها إلى جهات غير موثوقة. تؤدي استعادة النسخة إلى استبدال جميع سجلات LedgerPulse المحلية الحالية على هذا الجهاز بالسجلات الموجودة في الملف.',
                    ),
                    style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            leading: const Icon(Icons.offline_pin_outlined),
            title: Text(ledgerText(context, en: 'Works offline', ar: 'يعمل دون اتصال')),
            subtitle: Text(
              ledgerText(
                context,
                en: 'Backup and restore use local files. No account, cloud service, subscription, or billing activation is required.',
                ar: 'تستخدم عمليتا النسخ والاستعادة ملفات محلية. لا يلزم حساب أو خدمة سحابية أو اشتراك أو تفعيل للفوترة.',
              ),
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
        dialogTitle: ledgerText(context, en: 'Save LedgerPulse backup', ar: 'حفظ نسخة LedgerPulse الاحتياطية'),
        fileName: 'ledgerpulse_backup_$stamp.json',
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: bytes,
      );
      if (!mounted) return;
      if (savedPath == null) {
        _showMessage(ledgerText(context, en: 'Backup save was cancelled.', ar: 'تم إلغاء حفظ النسخة الاحتياطية.'));
      } else {
        _showMessage(ledgerText(context, en: 'Backup created. Keep the JSON file in a private, safe location.', ar: 'تم إنشاء النسخة الاحتياطية. احتفظ بملف JSON في مكان خاص وآمن.'));
      }
    } catch (_) {
      if (mounted) _showMessage(ledgerText(context, en: 'Could not create backup. Please try again.', ar: 'تعذر إنشاء النسخة الاحتياطية. حاول مجدداً.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup() async {
    setState(() => _busy = true);
    try {
      final selected = await FilePicker.platform.pickFiles(
        dialogTitle: ledgerText(context, en: 'Choose a LedgerPulse backup', ar: 'اختر نسخة LedgerPulse الاحتياطية'),
        type: FileType.custom,
        allowedExtensions: const ['json'],
        allowMultiple: false,
        withData: true,
      );
      if (!mounted) return;
      if (selected == null || selected.files.isEmpty) return;
      final bytes = selected.files.single.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw const FormatException('unreadable_backup');
      }
      if (bytes.length > 25 * 1024 * 1024) {
        throw const FormatException('backup_too_large');
      }
      final backup = LedgerBackup.fromJson(utf8.decode(bytes));
      final confirmed = await _confirmRestore(backup);
      if (!mounted || confirmed != true) return;

      await ref.read(cloudOperationQueueProvider).run(
            () => ref.read(databaseProvider).restoreBackup(backup),
          );
      if (mounted) {
        _showMessage(ledgerText(context, en: 'Backup restored successfully.', ar: 'تمت استعادة النسخة الاحتياطية بنجاح.'));
      }
    } on FormatException {
      if (mounted) _showMessage(ledgerText(context, en: 'The selected backup file is invalid or unsupported.', ar: 'ملف النسخة الاحتياطية المحدد غير صالح أو غير مدعوم.'));
    } catch (_) {
      if (mounted) _showMessage(ledgerText(context, en: 'Could not restore backup. Your current data was not confirmed as changed. Please review and try again.', ar: 'تعذرت استعادة النسخة الاحتياطية. لم يتم تأكيد تغيير بياناتك الحالية. راجع الملف وحاول مجدداً.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _confirmRestore(LedgerBackup backup) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(context, en: 'Replace local data?', ar: 'هل تريد استبدال البيانات المحلية؟')),
        content: Text(
          '${ledgerText(context, en: 'This backup contains:', ar: 'تحتوي هذه النسخة الاحتياطية على:')}\n'
          '• ${backup.accountCount} ${ledgerText(context, en: 'accounts', ar: 'حسابات')}\n'
          '• ${backup.categoryCount} ${ledgerText(context, en: 'categories', ar: 'فئات')}\n'
          '• ${backup.budgetCount} ${ledgerText(context, en: 'budgets', ar: 'ميزانيات')}\n'
          '• ${backup.budgetAllocationCount} ${ledgerText(context, en: 'category budget limits', ar: 'حدود ميزانيات الفئات')}\n'
          '• ${backup.transactionCount} ${ledgerText(context, en: 'transactions', ar: 'معاملات')}\n'
          '• ${backup.revisionCount} ${ledgerText(context, en: 'revision records', ar: 'سجلات مراجعة')}\n\n'
          '${ledgerText(context, en: 'Continuing will replace all current local LedgerPulse data. This action cannot be undone. Create a backup of the current data before continuing if you may need it later.', ar: 'سيؤدي المتابعة إلى استبدال جميع بيانات LedgerPulse المحلية الحالية. لا يمكن التراجع عن هذا الإجراء. أنشئ نسخة احتياطية من بياناتك الحالية قبل المتابعة إذا كنت قد تحتاج إليها لاحقاً.')}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(ledgerText(context, en: 'Replace local data', ar: 'استبدال البيانات المحلية'))),
        ],
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}
