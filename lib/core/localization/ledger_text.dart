import 'package:flutter/widgets.dart';

/// Returns a concise UI label in the active app language.
///
/// User-entered content, financial values, identifiers, and server responses
/// must not be passed through this helper.
String ledgerText(
  BuildContext context, {
  required String en,
  required String ar,
}) {
  return Localizations.localeOf(context).languageCode == 'ar' ? ar : en;
}

/// Translates fixed, developer-authored empty and unavailable states.
/// Do not pass user content or server-provided messages.
String ledgerKnownText(BuildContext context, String english) {
  const arabic = <String, String>{
    'Shared groups are not configured': 'المجموعات المشتركة غير مهيأة',
    'Configure Firebase before creating or joining shared groups. Personal finance data remains local.': 'هيّئ Firebase قبل إنشاء المجموعات المشتركة أو الانضمام إليها. تبقى بياناتك المالية الشخصية محلية.',
    'Verified account required': 'يلزم حساب موثّق',
    'Sign in and verify your email address to use shared groups.': 'سجّل الدخول وتحقق من بريدك الإلكتروني لاستخدام المجموعات المشتركة.',
    'Groups unavailable': 'المجموعات غير متاحة',
    'Access was denied or the connection is unavailable.': 'تم رفض الوصول أو أن الاتصال غير متاح.',
    'No shared groups yet': 'لا توجد مجموعات مشتركة بعد',
    'Create a group, add people manually, or invite verified LedgerPulse accounts.': 'أنشئ مجموعة أو أضف أشخاصاً يدوياً أو ادعُ حسابات LedgerPulse الموثّقة.',
  };
  if (Localizations.localeOf(context).languageCode != 'ar') return english;
  return arabic[english] ?? english;
}
