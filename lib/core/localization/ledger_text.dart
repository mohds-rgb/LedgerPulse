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
    'Shared group': 'مجموعة مشتركة',
    'Group ID': 'معرّف المجموعة',
    'Invitation ID': 'معرّف الدعوة',
    'Group name': 'اسم المجموعة',
    'Currency': 'العملة',
    'Shared ledger': 'سجل مشترك',
    'Members': 'الأعضاء',
    'Member': 'عضو',
    'Manual member': 'عضو يدوي',
    'LedgerPulse account': 'حساب LedgerPulse',
    'Pending requests': 'الطلبات المعلقة',
    'Request': 'طلب',
    'Settlement': 'تسوية',
    'Expense': 'مصروف',
    'Paid by: ': 'دفع بواسطة: ',
    'Shares: ': 'الحصص: ',
    'From ': 'من ',
    'Unknown member': 'عضو غير معروف',
    'Unknown': 'غير معروف',
    'Former member': 'عضو سابق',
    'Owes the group': 'عليه مبلغ للمجموعة',
    'Is owed by the group': 'له مبلغ لدى المجموعة',
    'Settled': 'تمت التسوية',
    'Balances': 'الأرصدة',
    'Approved activity': 'النشاط المعتمد',
    'Approved settlement': 'تسوية معتمدة',
    'Approved expense': 'مصروف معتمد',
    'Submitted requests do not change balances. Only an owner or admin can approve them. Approved records are immutable; corrections must be recorded as new entries.': 'الطلبات المقدمة لا تغيّر الأرصدة. يمكن للمالك أو المسؤول فقط اعتمادها. السجلات المعتمدة غير قابلة للتعديل؛ ويجب تسجيل التصحيحات كقيود جديدة.',
    'Create invitation': 'إنشاء دعوة',
    'Invitation created': 'تم إنشاء الدعوة',
    'Close': 'إغلاق',
    'Submit expense': 'إرسال مصروف',
    'Split equally': 'تقسيم بالتساوي',
    'Enter exact shares': 'إدخال الحصص بدقة',
    'Enter each member share. The total must equal the expense exactly.': 'أدخل حصة كل عضو. يجب أن يساوي مجموع الحصص قيمة المصروف تماماً.',
    'The amount is split across all active members. Any remainder is allocated deterministically in member-ID order.': 'يُقسّم المبلغ على جميع الأعضاء النشطين. ويوزّع أي باقي وفق ترتيب ثابت لمعرّفات الأعضاء.',
    'A manager must approve the request before it affects balances.': 'يجب أن يعتمد المسؤول الطلب قبل أن يؤثر في الأرصدة.',
    'Submit': 'إرسال',
    'Submit settlement': 'إرسال تسوية',
    'Local-only mode': 'وضع محلي فقط',
    'Your financial records are stored on this device. Firebase is not ': 'تُخزّن سجلاتك المالية على هذا الجهاز. Firebase غير ',
    'To enable account and cloud upload: configure the Android app ': 'لتفعيل الحساب والرفع السحابي: هيّئ تطبيق Android ',
    'Firebase setup needs attention. The local ledger is still available.': 'إعداد Firebase يحتاج إلى مراجعة. لا يزال السجل المحلي متاحاً.',
    'Use email and password. Phone-number sign-in is not included because SMS can incur charges.': 'استخدم البريد الإلكتروني وكلمة المرور. تسجيل الدخول برقم الهاتف غير متاح لأن رسائل SMS قد تترتب عليها تكاليف.',
    'App Check could not initialize. Do not enable App Check enforcement until the app registration and provider setup are verified.': 'تعذرت تهيئة App Check. لا تفعّل فرض App Check قبل التحقق من تسجيل التطبيق وإعداد المزوّد.',
    'Account connected': 'تم ربط الحساب',
    'Check your inbox for the verification email, then return here and refresh verification.': 'تحقق من بريدك الوارد لرسالة التحقق، ثم عُد إلى هنا وحدّث حالة التحقق.',
    'Cloud archive & recovery': 'أرشيف السحابة والاستعادة',
    'Export a complete archive of immutable cloud events, or restore it to an empty cloud stream. ': 'صدّر أرشيفاً كاملاً لأحداث السحابة غير القابلة للتعديل، أو استعده إلى سجل سحابي فارغ. ',
    'The archive is plain JSON and contains sensitive financial information. Keep it in a private, protected location. ': 'الأرشيف بصيغة JSON عادية ويحتوي على معلومات مالية حساسة. احتفظ به في مكان خاص ومحمي. ',
    'Changes are applied only when the local record has not changed since its last acknowledged version.': 'تُطبّق التغييرات فقط إذا لم يتغير السجل المحلي منذ آخر نسخة تم تأكيدها.',
    'App Check initialization needs attention before enforcement.': 'تحتاج تهيئة App Check إلى مراجعة قبل تفعيل الفرض.',
    'Email': 'البريد الإلكتروني',
    'Password (8+ characters)': 'كلمة المرور (8 أحرف أو أكثر)',
    'Create account': 'إنشاء حساب',
    'Sign in': 'تسجيل الدخول',
    'Already have an account? Sign in': 'لديك حساب بالفعل؟ سجّل الدخول',
    'New here? Create an account': 'مستخدم جديد؟ أنشئ حساباً',
    'Forgot password?': 'هل نسيت كلمة المرور؟',
    'Email address verified': 'تم التحقق من عنوان البريد الإلكتروني',
    'Verify your email address before cloud upload': 'تحقق من بريدك الإلكتروني قبل الرفع إلى السحابة',
    'Create a LedgerPulse account': 'إنشاء حساب LedgerPulse',
    'Sign in to LedgerPulse': 'تسجيل الدخول إلى LedgerPulse',
    'Your Firebase session is no longer valid. Sign out and sign in again before synchronizing.': 'جلسة Firebase غير صالحة. سجّل الخروج ثم أعد تسجيل الدخول قبل المزامنة.',
    'Synchronization could not be completed. Check your connection and account status.': 'تعذرت المزامنة. تحقق من الاتصال وحالة الحساب.',
    'App Check could not initialize. Do not enable App Check enforcement until the app registration and provider setup are verified.': 'تعذرت تهيئة App Check. لا تفعّل فرض App Check قبل التحقق من تسجيل التطبيق وإعداد المزوّد.',
    'App Check initialization needs attention before enforcement.': 'تحتاج تهيئة App Check إلى مراجعة قبل تفعيل الفرض.',
    'Check your inbox for the verification email, then return here and refresh verification.': 'تحقق من بريدك الوارد لرسالة التحقق، ثم عُد إلى هنا وحدّث حالة التحقق.',
    'Cloud archive export was cancelled.': 'تم إلغاء تصدير الأرشيف السحابي.',
    'Cloud archive saved successfully. Store it securely; it is not encrypted.': 'تم حفظ الأرشيف السحابي بنجاح. احتفظ به في مكان آمن؛ فالملف غير مشفّر.',
    'Create a group, add people manually, or invite verified LedgerPulse accounts.': 'أنشئ مجموعة أو أضف أشخاصاً يدوياً أو ادعُ حسابات LedgerPulse الموثّقة.',
  };
  if (Localizations.localeOf(context).languageCode != 'ar') return english;
  return arabic[english] ?? english;
}
