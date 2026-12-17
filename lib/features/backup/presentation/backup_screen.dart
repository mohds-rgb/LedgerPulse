import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backup/ledger_backup.dart';
import '../../../core/backup/encrypted_backup_envelope.dart';
import '../../../core/backup/backup_password_dialog.dart';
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
                      en: 'Create an encrypted portable copy of your personal ledger: accounts, categories, transactions, transfers, budgets, currencies, exchange rates, and transaction revision history. Group records and Firebase cloud sync history are not included. Keep a copy outside this device.',
                      ar: 'أنشئ نسخة مشفّرة قابلة للنقل من سجلك المالي الشخصي: الحسابات والفئات والمعاملات والتحويلات والميزانيات والعملات وأسعار الصرف وسجل مراجعات المعاملات. لا تتضمن النسخة بيانات المجموعات أو سجل مزامنة Firebase السحابي. احتفظ بنسخة خارج هذا الجهاز.',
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
                      en: 'New backup files are encrypted with a password you choose. Keep the password separately: it cannot be recovered. Older JSON backups remain importable but are not encrypted and require an explicit warning confirmation. Restoring replaces current local records. Important: the on-device SQLite database is not yet encrypted at the database layer in this build. An encrypted backup does not encrypt the live database; protect your device and do not treat local-at-rest encryption as available yet.',
                      ar: 'تُشفّر ملفات النسخ الجديدة بكلمة مرور تختارها. احتفظ بكلمة المرور بشكل منفصل؛ فلا يمكن استعادتها. تظل ملفات JSON القديمة قابلة للاستيراد لكنها غير مشفّرة وتتطلب تأكيد تحذير صريح. تؤدي الاستعادة إلى استبدال السجلات المحلية الحالية. تنبيه مهم: قاعدة SQLite الموجودة على الجهاز غير مشفّرة حالياً على مستوى قاعدة البيانات في هذا الإصدار. تشفير النسخة الاحتياطية لا يعني تشفير قاعدة البيانات الحية؛ احمِ جهازك ولا تعتبر تشفير البيانات المحلية أثناء التخزين متاحاً حالياً.',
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
    final password = await showBackupPasswordDialog(context, confirmPassword: true);
    if (!mounted || password == null) return;
    setState(() => _busy = true);
    try {
      final backup = await ref.read(databaseProvider).createBackup();
      final payload = backup.toJson();
      if (utf8.encode(payload).length > 25 * 1024 * 1024) {
        throw const FormatException('backup_too_large');
      }
      final bytes = await EncryptedBackupEnvelope.encrypt(
        payload: payload,
        payloadType: 'ledger-backup',
        password: password,
        payloadLimitBytes: 25 * 1024 * 1024,
      );
      final now = DateTime.now();
      final stamp = '${now.year.toString().padLeft(4, '0')}'
          '${now.month.toString().padLeft(2, '0')}'
          '${now.day.toString().padLeft(2, '0')}_'
          '${now.hour.toString().padLeft(2, '0')}'
          '${now.minute.toString().padLeft(2, '0')}'
          '${now.second.toString().padLeft(2, '0')}';
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: ledgerText(context, en: 'Save encrypted LedgerPulse backup', ar: 'حفظ نسخة LedgerPulse المشفّرة'),
        fileName: 'ledgerpulse_backup_$stamp.lpbackup',
        type: FileType.custom,
        allowedExtensions: const ['lpbackup'],
        bytes: Uint8List.fromList(bytes),
      );
      if (!mounted) return;
      _showMessage(savedPath == null
          ? ledgerText(context, en: 'Backup save was cancelled.', ar: 'تم إلغاء حفظ النسخة الاحتياطية.')
          : ledgerText(context, en: 'Encrypted backup created. Keep the password separately; it cannot be recovered.', ar: 'تم إنشاء نسخة احتياطية مشفّرة. احتفظ بكلمة المرور بشكل منفصل؛ فلا يمكن استعادتها.'));
    } catch (_) {
      if (mounted) _showMessage(ledgerText(context, en: 'Could not create the encrypted backup. Please try again.', ar: 'تعذر إنشاء النسخة الاحتياطية المشفّرة. حاول مجدداً.'));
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
        allowedExtensions: const ['lpbackup', 'json'],
        allowMultiple: false,
        withData: true,
      );
      if (!mounted) return;
      if (selected == null || selected.files.isEmpty) return;
      final file = selected.files.single;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty || bytes.length > EncryptedBackupEnvelope.maxEnvelopeBytes) {
        throw const FormatException('unreadable_backup');
      }

      late final String source;
      if (file.name.toLowerCase().endsWith('.lpbackup')) {
        setState(() => _busy = false);
        final password = await showBackupPasswordDialog(context, confirmPassword: false);
        if (!mounted || password == null) return;
        setState(() => _busy = true);
        source = await EncryptedBackupEnvelope.decrypt(
          encryptedBytes: bytes,
          expectedPayloadType: 'ledger-backup',
          password: password,
          payloadLimitBytes: 25 * 1024 * 1024,
        );
      } else {
        if (bytes.length > 25 * 1024 * 1024) {
          throw const FormatException('backup_too_large');
        }
        setState(() => _busy = false);
        final accepted = await confirmLegacyPlaintextBackup(context);
        if (!mounted || !accepted) return;
        setState(() => _busy = true);
        source = utf8.decode(bytes, allowMalformed: false);
      }

      final backup = LedgerBackup.fromJson(source);
      final confirmed = await _confirmRestore(backup);
      if (!mounted || confirmed != true) return;

      await ref.read(cloudOperationQueueProvider).run(
            () => ref.read(databaseProvider).restoreBackup(backup),
          );
      if (mounted) {
        _showMessage(ledgerText(context, en: 'Backup restored successfully.', ar: 'تمت استعادة النسخة الاحتياطية بنجاح.'));
      }
    } on FormatException {
      if (mounted) _showMessage(ledgerText(context, en: 'The selected backup is invalid, the password is incorrect, or the file is damaged.', ar: 'النسخة الاحتياطية غير صالحة أو كلمة المرور غير صحيحة أو الملف تالف.'));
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
          '${ledgerText(context, en: 'Continuing will replace the local personal-ledger records covered by this backup. Group records and Firebase cloud data are not included in this restore and are not replaced by it. This action cannot be undone. Create a backup of your current personal ledger before continuing if you may need it later.', ar: 'سيؤدي المتابعة إلى استبدال سجلات السجل المالي الشخصي المحلية التي تتضمنها هذه النسخة فقط. لا تتضمن هذه الاستعادة سجلات المجموعات أو بيانات Firebase السحابية ولا تستبدلها. لا يمكن التراجع عن هذا الإجراء. أنشئ نسخة احتياطية من سجلك المالي الشخصي الحالي قبل المتابعة إذا كنت قد تحتاج إليه لاحقاً.')}',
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
