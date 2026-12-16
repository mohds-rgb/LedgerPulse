import 'package:flutter/material.dart';

import '../localization/ledger_text.dart';

Future<String?> showBackupPasswordDialog(
  BuildContext context, {
  required bool confirmPassword,
}) {
  final passwordController = TextEditingController();
  final confirmationController = TextEditingController();
  String? validationMessage;

  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(ledgerText(
          context,
          en: confirmPassword ? 'Protect encrypted backup' : 'Unlock encrypted backup',
          ar: confirmPassword ? 'حماية النسخة الاحتياطية المشفّرة' : 'فتح النسخة الاحتياطية المشفّرة',
        )),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(ledgerText(
                context,
                en: confirmPassword
                    ? 'Choose a password with at least 12 characters. You will need this exact password to restore the file. LedgerPulse cannot recover a lost password.'
                    : 'Enter the password used when this file was created. LedgerPulse does not store or recover backup passwords.',
                ar: confirmPassword
                    ? 'اختر كلمة مرور من 12 محرفاً على الأقل. ستحتاج إلى كلمة المرور نفسها لاستعادة الملف. لا يستطيع LedgerPulse استعادة كلمة مرور مفقودة.'
                    : 'أدخل كلمة المرور المستخدمة عند إنشاء هذا الملف. لا يحفظ LedgerPulse كلمات مرور النسخ الاحتياطية ولا يستطيع استعادتها.',
              )),
              const SizedBox(height: 16),
              TextField(
                controller: passwordController,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: ledgerText(context, en: 'Backup password', ar: 'كلمة مرور النسخة الاحتياطية'),
                ),
              ),
              if (confirmPassword) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: confirmationController,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: ledgerText(context, en: 'Confirm password', ar: 'تأكيد كلمة المرور'),
                  ),
                ),
              ],
              if (validationMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  validationMessage!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
          ),
          FilledButton(
            onPressed: () {
              final password = passwordController.text;
              if (password.length < 12 || password.length > 1024) {
                setDialogState(() => validationMessage = ledgerText(
                  context,
                  en: 'Use a password between 12 and 1024 characters.',
                  ar: 'استخدم كلمة مرور بين 12 و1024 محرفاً.',
                ));
                return;
              }
              if (confirmPassword && password != confirmationController.text) {
                setDialogState(() => validationMessage = ledgerText(
                  context,
                  en: 'The passwords do not match.',
                  ar: 'كلمتا المرور غير متطابقتين.',
                ));
                return;
              }
              Navigator.of(dialogContext).pop(password);
            },
            child: Text(ledgerText(context, en: 'Continue', ar: 'متابعة')),
          ),
        ],
      ),
    ),
  ).whenComplete(() {
    passwordController.dispose();
    confirmationController.dispose();
  });
}

Future<bool> confirmLegacyPlaintextBackup(BuildContext context) async {
  final accepted = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(ledgerText(context, en: 'Unencrypted legacy file', ar: 'ملف قديم غير مشفّر')),
      content: Text(ledgerText(
        context,
        en: 'This older JSON file is not encrypted and may expose your financial information. Only continue if you trust this file and understand that it is readable without a password.',
        ar: 'ملف JSON القديم هذا غير مشفّر وقد يكشف معلوماتك المالية. تابع فقط إذا كنت تثق بالملف وتدرك أنه قابل للقراءة دون كلمة مرور.',
      )),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(ledgerText(context, en: 'Continue', ar: 'متابعة')),
        ),
      ],
    ),
  );
  return accepted == true;
}
