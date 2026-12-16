import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../../core/localization/ledger_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/backup/encrypted_backup_envelope.dart';
import '../../../core/backup/backup_password_dialog.dart';
import '../../../core/providers/database_provider.dart';
import '../../../firebase/firebase_runtime.dart';
import '../data/cloud_event_archive.dart';
import '../data/sync_providers.dart';
import '../data/sync_retry_policy.dart';

class SyncScreen extends ConsumerStatefulWidget {
  const SyncScreen({super.key});

  @override
  ConsumerState<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends ConsumerState<SyncScreen> with WidgetsBindingObserver {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _registerMode = false;
  bool _working = false;
  String? _message;
  String? _error;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  StreamSubscription<User?>? _authSubscription;
  String? _observedUid;
  Timer? _retryTimer;
  Duration _retryDelay = const Duration(seconds: 30);
  bool _authBlocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Firebase is deliberately opt-in and disabled in an unconfigured checkout.
    // Never touch FirebaseAuth.instance until Firebase.initializeApp succeeded.
    if (FirebaseRuntime.enabled && FirebaseRuntime.initialized) {
      _observedUid = FirebaseAuth.instance.currentUser?.uid;
      // ID-token changes also report token refreshes and user revocation-related
      // session changes; authStateChanges alone does not observe every refresh.
      _authSubscription = FirebaseAuth.instance.idTokenChanges().listen((user) {
        final nextUid = user?.uid;
        if (nextUid == _observedUid) {
          // A refreshed token may make a previously blocked session usable again.
          if (_authBlocked && user != null) {
            _authBlocked = false;
            _retryDelay = const Duration(seconds: 30);
            _attemptAutomaticSync();
          }
          return;
        }
        _observedUid = nextUid;
        // A credential must not remain in the form when the Firebase identity
        // changes or the user signs out.
        _passwordController.clear();
        _authBlocked = false;
        // A retry scheduled for one account must never survive an account change.
        _retryTimer?.cancel();
        _retryTimer = null;
        _retryDelay = const Duration(seconds: 30);
        if (mounted) {
          setState(() {
            _error = null;
            _message = null;
          });
        }
        if (user != null && user.emailVerified) _attemptAutomaticSync();
      });
    }
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((results) {
      if (_hasNetworkInterface(results)) _attemptAutomaticSync();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _attemptAutomaticSync());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _attemptAutomaticSync();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _connectivitySubscription?.cancel();
    _authSubscription?.cancel();
    _retryTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!FirebaseRuntime.enabled || !FirebaseRuntime.initialized) {
      return _buildLocalOnly(context);
    }
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.userChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final user = snapshot.data;
        if (user == null) return _buildAuthForm(context);
        return _buildSignedIn(context, user);
      },
    );
  }

  Widget _buildLocalOnly(BuildContext context) {
    final database = ref.watch(databaseProvider);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(Icons.cloud_off_outlined, size: 52),
        const SizedBox(height: 16),
        Text(ledgerKnownText(context, 'Local-only mode'), style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(ledgerText(
          context,
          en: 'Your financial records are stored on this device. Firebase is not initialized, so no data is sent to the cloud.',
          ar: 'تُخزّن سجلاتك المالية على هذا الجهاز. لم تتم تهيئة Firebase، لذلك لا تُرسل أي بيانات إلى السحابة.',
        )),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(ledgerText(
              context,
              en: 'To enable account and cloud upload: configure the Android app in your Firebase project, enable Email/Password sign-in, create a Firestore database, run flutterfire configure, then rebuild with LEDGERPULSE_FIREBASE_ENABLED=true.',
              ar: 'لتفعيل الحساب والرفع السحابي: هيّئ تطبيق Android في مشروع Firebase، وفعّل تسجيل الدخول بالبريد وكلمة المرور، وأنشئ قاعدة Firestore، ثم شغّل flutterfire configure وأعد البناء مع LEDGERPULSE_FIREBASE_ENABLED=true.',
            )),
          ),
        ),
        if (FirebaseRuntime.initializationError != null) ...[
          const SizedBox(height: 8),
          Text(ledgerKnownText(context, 'Firebase setup needs attention. The local ledger is still available.'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 20),
        StreamBuilder<int>(
          stream: database.watchPendingSyncCount(),
          builder: (context, pending) => ListTile(
            leading: const Icon(Icons.pending_actions),
            title: Text(ledgerText(context, en: 'Queued local changes', ar: 'التغييرات المحلية في قائمة الانتظار')),
            trailing: Text(ledgerKnownText(context, '${pending.data ?? 0}')),
          ),
        ),
      ],
    );
  }

  Widget _buildAuthForm(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(Icons.lock_outline, size: 48),
        const SizedBox(height: 12),
        Text(
          _registerMode
              ? ledgerText(context, en: 'Create a LedgerPulse account', ar: 'إنشاء حساب LedgerPulse')
              : ledgerText(context, en: 'Sign in to LedgerPulse', ar: 'تسجيل الدخول إلى LedgerPulse'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(ledgerKnownText(context, 'Use email and password. Phone-number sign-in is not included because SMS can incur charges.'),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          decoration: InputDecoration(labelText: ledgerText(context, en: 'Email', ar: 'البريد الإلكتروني')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _passwordController,
          obscureText: true,
          autofillHints: _registerMode
              ? const [AutofillHints.newPassword]
              : const [AutofillHints.password],
          decoration: InputDecoration(labelText: ledgerText(context, en: 'Password (8+ characters)', ar: 'كلمة المرور (8 أحرف أو أكثر)')),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _working ? null : _submitAuth,
          child: _working
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(_registerMode ? ledgerText(context, en: 'Create account', ar: 'إنشاء حساب') : ledgerText(context, en: 'Sign in', ar: 'تسجيل الدخول')),
        ),
        TextButton(
          onPressed: _working
              ? null
              : () => setState(() {
                    _registerMode = !_registerMode;
                    _error = null;
                    _message = null;
                  }),
          child: Text(
            _registerMode
                ? ledgerText(context, en: 'Already have an account? Sign in', ar: 'لديك حساب بالفعل؟ سجّل الدخول')
                : ledgerText(context, en: 'New here? Create an account', ar: 'مستخدم جديد؟ أنشئ حساباً'),
          ),
        ),
        if (!_registerMode)
          TextButton(
            onPressed: _working ? null : _sendPasswordReset,
            child: Text(ledgerText(context, en: 'Forgot password?', ar: 'هل نسيت كلمة المرور؟')),
          ),
        if (_error != null) _StatusText(_error!, isError: true),
        if (_message != null) _StatusText(_message!),
        if (FirebaseRuntime.appCheckError != null) ...[
          const SizedBox(height: 16),
          _StatusText(ledgerText(context, en: 'App Check could not initialize. Do not enable App Check enforcement until the app registration and provider setup are verified.', ar: 'تعذرت تهيئة App Check. لا تفعّل فرض App Check قبل التحقق من تسجيل التطبيق وإعداد المزوّد.'),
            isError: true,
          ),
        ],
      ],
    );
  }

  Widget _buildSignedIn(BuildContext context, User user) {
    final database = ref.watch(databaseProvider);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(Icons.cloud_done_outlined, size: 48),
        const SizedBox(height: 12),
        Text(ledgerKnownText(context, 'Account connected'), style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            user.emailVerified ? Icons.verified_user : Icons.mark_email_unread_outlined,
          ),
          title: Text(user.email ?? ledgerText(context, en: 'Firebase user', ar: 'مستخدم Firebase')),
          subtitle: Text(
            user.emailVerified
                ? ledgerText(context, en: 'Email address verified', ar: 'تم التحقق من عنوان البريد الإلكتروني')
                : ledgerText(context, en: 'Verify your email address before cloud upload', ar: 'تحقق من بريدك الإلكتروني قبل الرفع إلى السحابة'),
          ),
        ),
        if (!user.emailVerified) ...[
          _StatusText(ledgerText(context, en: 'Check your inbox for the verification email, then return here and refresh verification.', ar: 'تحقق من بريدك الوارد لرسالة التحقق، ثم عُد إلى هنا وحدّث حالة التحقق.'),
            isError: true,
          ),
          OutlinedButton(
            onPressed: _working ? null : _sendVerificationEmail,
            child: Text(ledgerText(context, en: 'Resend verification email', ar: 'إعادة إرسال رسالة التحقق')),
          ),
          TextButton(
            onPressed: _working ? null : _refreshEmailVerification,
            child: Text(ledgerText(context, en: 'I verified my email', ar: 'لقد تحققت من بريدي الإلكتروني')),
          ),
        ],
        const SizedBox(height: 12),
        StreamBuilder<int>(
          stream: database.watchPendingSyncCount(),
          builder: (context, snapshot) => Card(
            child: ListTile(
              leading: const Icon(Icons.cloud_upload_outlined),
              title: Text(ledgerText(context, en: 'Pending cloud events', ar: 'أحداث سحابية معلقة')),
              subtitle: Text(ledgerKnownText(context, '${snapshot.data ?? 0} waiting to upload')),
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _working || !user.emailVerified ? null : _syncNow,
          icon: const Icon(Icons.sync),
          label: Text(_working ? ledgerText(context, en: 'Synchronizing…', ar: 'جارٍ التزامن…') : ledgerText(context, en: 'Synchronize now', ar: 'زامن الآن')),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(ledgerKnownText(context, 'Cloud archive & recovery'), style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(ledgerText(
                  context,
                  en: 'Export a complete archive of immutable cloud events, or restore it to an empty cloud stream. Restore never deletes or overwrites existing events. It can resume when existing events exactly match archive records and their causal parents are also present.',
                  ar: 'صدّر أرشيفاً كاملاً لأحداث السحابة غير القابلة للتعديل، أو استعده إلى سجل سحابي فارغ. لا تحذف الاستعادة الأحداث الموجودة أو تستبدلها. ويمكن استكمالها عندما تطابق الأحداث الموجودة سجلات الأرشيف تماماً وتكون جميع الأحداث الأصلية السببية موجودة.',
                )),
                const SizedBox(height: 8),
                Text(
                  ledgerText(
                    context,
                    en: 'New cloud archive files are password-encrypted. Keep the password separately; it cannot be recovered. Older JSON archives remain importable only after an explicit plaintext warning. Export and restore use your free Firestore quota.',
                    ar: 'تُشفّر ملفات الأرشيف السحابي الجديدة بكلمة مرور. احتفظ بكلمة المرور بشكل منفصل؛ فلا يمكن استعادتها. تظل ملفات JSON القديمة قابلة للاستيراد بعد تأكيد تحذير صريح بشأن عدم التشفير. تستخدم عمليتا التصدير والاستعادة حصتك المجانية من Firestore.',
                  ),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _working || !user.emailVerified ? null : _exportCloudArchive,
                  icon: const Icon(Icons.download_outlined),
                  label: Text(ledgerText(context, en: 'Export cloud archive', ar: 'تصدير نسخة سحابية')),
                ),
                OutlinedButton.icon(
                  onPressed: _working || !user.emailVerified ? null : _restoreCloudArchive,
                  icon: const Icon(Icons.restore_outlined),
                  label: Text(ledgerText(context, en: 'Restore cloud archive', ar: 'استعادة نسخة سحابية')),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        StreamBuilder<List<SyncConflict>>(
          stream: database.watchPendingSyncConflicts(),
          builder: (context, snapshot) {
            final conflicts = snapshot.data ?? const <SyncConflict>[];
            if (snapshot.connectionState == ConnectionState.waiting && conflicts.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }
            if (conflicts.isEmpty) {
              return Card(
                child: ListTile(
                  leading: Icon(Icons.verified_outlined),
                  title: Text(ledgerText(context, en: 'No unresolved sync conflicts', ar: 'لا توجد تعارضات مزامنة غير محسومة')),
                  subtitle: Text(ledgerKnownText(context, 'Changes are applied only when the local record has not changed since its last acknowledged version.')),
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(ledgerKnownText(context, 'Needs your review (${conflicts.length})'), style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                for (final conflict in conflicts) _buildConflictCard(context, conflict),
              ],
            );
          },
        ),
        OutlinedButton.icon(
          onPressed: _working ? null : _signOut,
          icon: const Icon(Icons.logout),
          label: Text(ledgerText(context, en: 'Sign out', ar: 'تسجيل الخروج')),
        ),
        const SizedBox(height: 12),
        Text(ledgerText(
          context,
          en: 'LedgerPulse uploads and downloads immutable event records. Incoming changes are applied only when the local record is unchanged since its last acknowledged baseline. Concurrent edits are held for your review; the app never silently overwrites one financial version with another. SQLite remains the active local ledger.',
          ar: 'يرفع LedgerPulse سجلات الأحداث غير القابلة للتعديل وينزّلها. لا تُطبّق التغييرات الواردة إلا إذا لم يتغير السجل المحلي منذ آخر نسخة مؤكدة. تُحال التعديلات المتزامنة إلى مراجعتك؛ ولا يستبدل التطبيق نسخة مالية بأخرى بصمت. وتبقى SQLite السجل المحلي النشط.',
        )),
        if (FirebaseRuntime.appCheckInitialized)
          _StatusText(ledgerText(context, en: 'App Check initialized.', ar: 'تم تهيئة App Check.'))
        else if (FirebaseRuntime.appCheckError != null)
          _StatusText(ledgerText(context, en: 'App Check initialization needs attention before enforcement.', ar: 'تحتاج تهيئة App Check إلى مراجعة قبل تفعيل الفرض.'),
            isError: true,
          ),
        if (_error != null) _StatusText(_error!, isError: true),
        if (_message != null) _StatusText(_message!),
      ],
    );
  }

  Widget _buildConflictCard(BuildContext context, SyncConflict conflict) {
    Map<String, dynamic> envelope = const {};
    try {
      final decoded = jsonDecode(conflict.remoteEventJson);
      if (decoded is Map<String, dynamic>) envelope = decoded;
    } catch (_) {
      // The conflict remains visible even if an older record cannot be parsed.
    }
    final remotePayload = envelope['payload'];
    final remoteSummary = _conflictSummary(
      context,
      conflict.entityType,
      remotePayload,
    );
    final localSummary = conflict.localPayloadJson == null
        ? ledgerText(context, en: 'No local snapshot', ar: 'لا توجد لقطة محلية')
        : _conflictSummary(
            context,
            conflict.entityType,
            _decodeJson(conflict.localPayloadJson!),
          );

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(ledgerText(context, en: '${_entityLabel(context, conflict.entityType)} changed on another device', ar: 'تم تغيير ${_entityLabel(context, conflict.entityType)} على جهاز آخر'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(ledgerText(context, en: 'Remote device: ${conflict.deviceId}', ar: 'الجهاز الآخر: ${conflict.deviceId}')),
            const SizedBox(height: 10),
            Text(ledgerText(context, en: 'This device: $localSummary', ar: 'هذا الجهاز: $localSummary')),
            const SizedBox(height: 4),
            Text(ledgerText(context, en: 'Cloud version: $remoteSummary', ar: 'النسخة السحابية: $remoteSummary')),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _working ? null : () => _resolveConflict(conflict, false),
                  child: Text(ledgerText(context, en: 'Keep this device', ar: 'الاحتفاظ بهذا الجهاز')),
                ),
                FilledButton.tonal(
                  onPressed: _working ? null : () => _confirmCloudResolution(conflict),
                  child: Text(ledgerText(context, en: 'Use cloud version', ar: 'استخدام النسخة السحابية')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmCloudResolution(SyncConflict conflict) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(context, en: 'Replace the local version?', ar: 'هل تريد استبدال النسخة المحلية؟')),
        content: Text(ledgerText(context, en: 'The cloud version will replace this device’s current record. Pending local changes for this record will be superseded. A backup is recommended before continuing.', ar: 'ستستبدل النسخة السحابية السجل الحالي على هذا الجهاز، وستحل محل التغييرات المحلية المعلقة لهذا السجل. نوصي بإنشاء نسخة احتياطية قبل المتابعة.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(ledgerText(context, en: 'Use cloud version', ar: 'استخدام النسخة السحابية')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _resolveConflict(conflict, true);
  }

  Future<void> _resolveConflict(SyncConflict conflict, bool useCloud) async {
    setState(() {
      _working = true;
      _error = null;
      _message = null;
    });
    try {
      await ref.read(databaseProvider).resolveSyncConflict(
            conflictId: conflict.id,
            useCloudVersion: useCloud,
          );
      if (mounted) {
        setState(() => _message = useCloud
            ? ledgerText(context, en: 'Cloud version applied to this device.', ar: 'تم تطبيق النسخة السحابية على هذا الجهاز.')
            : ledgerText(context, en: 'Local version kept and queued as a new cloud event.', ar: 'تم الاحتفاظ بالنسخة المحلية وإضافتها إلى قائمة الانتظار كحدث سحابي جديد.'));
      }
    } catch (error) {
      if (mounted) setState(() => _error = ledgerText(context, en: 'The operation could not be completed. Check your connection and try again.', ar: 'تعذر إكمال العملية. تحقق من الاتصال وحاول مجدداً.'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (mounted) _attemptAutomaticSync();
  }

  String _entityLabel(BuildContext context, String type) {
    switch (type) {
      case 'account': return ledgerText(context, en: 'Account', ar: 'حساب');
      case 'category': return ledgerText(context, en: 'Category', ar: 'فئة');
      case 'budget': return ledgerText(context, en: 'Budget', ar: 'ميزانية');
      case 'budget_allocation': return ledgerText(context, en: 'Budget allocation', ar: 'تخصيص ميزانية');
      case 'transaction': return ledgerText(context, en: 'Transaction', ar: 'معاملة');
      case 'transfer': return ledgerText(context, en: 'Transfer', ar: 'تحويل');
      case 'transaction_revision': return ledgerText(context, en: 'Transaction revision', ar: 'تعديل معاملة');
      default: return ledgerText(context, en: 'Financial record', ar: 'سجل مالي');
    }
  }

  String _recordKindLabel(BuildContext context, Object? value) {
    switch (value) {
      case 'income':
        return ledgerText(context, en: 'Income', ar: 'دخل');
      case 'expense':
        return ledgerText(context, en: 'Expense', ar: 'مصروف');
      case 'transfer':
        return ledgerText(context, en: 'Transfer', ar: 'تحويل');
      default:
        return value?.toString() ?? '';
    }
  }

  dynamic _decodeJson(String value) {
    try { return jsonDecode(value); } catch (_) { return null; }
  }

  String _conflictSummary(BuildContext context, String type, dynamic value) {
    if (value is! Map) return ledgerText(context, en: 'Details unavailable', ar: 'التفاصيل غير متاحة');
    final map = Map<String, dynamic>.from(value);
    switch (type) {
      case 'account':
        return '${map['name'] ?? ledgerText(context, en: 'Account', ar: 'حساب')} · ${map['currencyCode'] ?? ''}';
      case 'category':
        return '${map['name'] ?? ledgerText(context, en: 'Category', ar: 'فئة')} · ${_recordKindLabel(context, map['kind'])}';
      case 'budget':
        return ledgerText(context, en: 'Budget', ar: 'ميزانية') + ' · ${map['name'] ?? ''} · ${map['currencyCode'] ?? ''} · ${map['limitMinor'] ?? ''} ' + ledgerText(context, en: 'minor units', ar: 'وحدة صغرى');
      case 'budget_allocation':
        return '${map['categoryName'] ?? ledgerText(context, en: 'Category', ar: 'فئة')} · ${map['limitMinor'] ?? ''} ' + ledgerText(context, en: 'minor units', ar: 'وحدة صغرى');
      case 'transaction':
        final transaction = map['transaction'];
        if (transaction is Map) {
          return '${_recordKindLabel(context, transaction['type'])} · ${transaction['amountMinor'] ?? ''} ${transaction['currencyCode'] ?? ''} · ${transaction['category'] ?? ''}';
        }
        return ledgerText(context, en: 'Transaction details unavailable', ar: 'تفاصيل المعاملة غير متاحة');
      case 'transfer':
        final rows = map['transactions'];
        if (rows is List && rows.isNotEmpty && rows.first is Map) {
          final row = rows.first as Map;
          return ledgerText(context, en: '${rows.length} linked rows', ar: '${rows.length} سجلات مرتبطة') + ' · ${row['amountMinor'] ?? ''} ${row['currencyCode'] ?? ''}';
        }
        return ledgerText(context, en: 'Transfer details unavailable', ar: 'تفاصيل التحويل غير متاحة');
      case 'transaction_revision':
        return ledgerText(context, en: 'Previous amount:', ar: 'المبلغ السابق:') + ' ${map['previousAmountMinor'] ?? ''} · ${map['previousCategory'] ?? ''}';
      default:
        return ledgerText(context, en: 'Financial record details unavailable', ar: 'تفاصيل السجل المالي غير متاحة');
    }
  }

  String _authErrorMessage(BuildContext context, Object error) {
    final code = error is FirebaseAuthException ? error.code : '';
    switch (code) {
      case 'invalid-email':
        return ledgerText(context, en: 'Enter a valid email address.', ar: 'أدخل عنوان بريد إلكتروني صالحاً.');
      case 'user-disabled':
        return ledgerText(context, en: 'This account has been disabled.', ar: 'تم تعطيل هذا الحساب.');
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return ledgerText(context, en: 'The email or password is incorrect.', ar: 'البريد الإلكتروني أو كلمة المرور غير صحيحة.');
      case 'email-already-in-use':
        return ledgerText(context, en: 'An account already exists for this email.', ar: 'يوجد حساب مسجل بهذا البريد الإلكتروني بالفعل.');
      case 'weak-password':
        return ledgerText(context, en: 'Choose a stronger password with at least 8 characters.', ar: 'اختر كلمة مرور أقوى تتكون من 8 أحرف على الأقل.');
      case 'too-many-requests':
        return ledgerText(context, en: 'Too many attempts. Try again later.', ar: 'محاولات كثيرة جداً. حاول مرة أخرى لاحقاً.');
      case 'network-request-failed':
        return ledgerText(context, en: 'A network connection is required for account access.', ar: 'يلزم اتصال بالشبكة للوصول إلى الحساب.');
      default:
        return ledgerText(context, en: 'The account request could not be completed. Check your connection and Firebase setup.', ar: 'تعذر إكمال طلب الحساب. تحقق من الاتصال وإعداد Firebase.');
    }
  }

  Future<void> _submitAuth() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (!email.contains('@')) {
      setState(() => _error = ledgerText(context, en: 'Enter a valid email address.', ar: 'أدخل عنوان بريد إلكتروني صالحاً.'));
      return;
    }
    if (password.length < 8) {
      setState(() => _error = ledgerText(context, en: 'Password must contain at least 8 characters.', ar: 'يجب ألا تقل كلمة المرور عن 8 أحرف.'));
      return;
    }
    setState(() {
      _working = true;
      _error = null;
      _message = null;
    });
    var syncAfterAuthentication = false;
    try {
      if (_registerMode) {
        final credential = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );
        await credential.user?.sendEmailVerification();
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
        syncAfterAuthentication =
            FirebaseAuth.instance.currentUser?.emailVerified == true;
      }
    } catch (error) {
      if (mounted) setState(() => _error = _authErrorMessage(context, error));
    } finally {
      // Do not retain the entered password in the form controller after an
      // authentication attempt, whether it succeeds or fails.
      _passwordController.clear();
      if (mounted) setState(() => _working = false);
    }
    if (mounted && syncAfterAuthentication) _attemptAutomaticSync();
  }

  Future<void> _sendPasswordReset() async {
    final email = _emailController.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = ledgerText(context, en: 'Enter your email address first.', ar: 'أدخل عنوان بريدك الإلكتروني أولاً.'));
      return;
    }
    setState(() {
      _working = true;
      _error = null;
      _message = null;
    });
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (mounted) setState(() => _message = ledgerText(context, en: 'Password reset email requested.', ar: 'تم طلب إرسال رسالة إعادة تعيين كلمة المرور.'));
    } catch (error) {
      if (mounted) setState(() => _error = _authErrorMessage(context, error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _sendVerificationEmail() async {
    setState(() {
      _working = true;
      _error = null;
      _message = null;
    });
    try {
      await FirebaseAuth.instance.currentUser?.sendEmailVerification();
      if (mounted) setState(() => _message = ledgerText(context, en: 'Verification email requested.', ar: 'تم طلب إرسال رسالة التحقق.'));
    } catch (error) {
      if (mounted) setState(() => _error = _authErrorMessage(context, error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _refreshEmailVerification() async {
    setState(() {
      _working = true;
      _error = null;
      _message = null;
    });
    var syncAfterVerification = false;
    try {
      final currentUser = FirebaseAuth.instance.currentUser;
      await currentUser?.reload();
      await FirebaseAuth.instance.currentUser?.getIdToken(true);
      final verified = FirebaseAuth.instance.currentUser?.emailVerified ?? false;
      syncAfterVerification = verified;
      if (mounted) {
        setState(() => _message = verified
            ? ledgerText(context, en: 'Email verified. Cloud synchronization is now available.', ar: 'تم التحقق من البريد الإلكتروني. أصبحت المزامنة السحابية متاحة الآن.')
            : ledgerText(context, en: 'The email is not verified yet. Open the link in your inbox first.', ar: 'لم يتم التحقق من البريد الإلكتروني بعد. افتح الرابط في بريدك الوارد أولاً.'));
      }
    } catch (error) {
      if (mounted) setState(() => _error = _authErrorMessage(context, error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (mounted && syncAfterVerification) _attemptAutomaticSync();
  }

  bool _hasNetworkInterface(List<ConnectivityResult> results) =>
      results.any((result) => result != ConnectivityResult.none);

  Future<void> _attemptAutomaticSync() async {
    if (!mounted || _working || _authBlocked || !FirebaseRuntime.enabled || !FirebaseRuntime.initialized) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || !user.emailVerified) return;
    final expectedUid = user.uid;
    // Do not repeatedly retry with a different account against a ledger that
    // is permanently bound to its original Firebase UID.
    try {
      final profile = await ref.read(databaseProvider).getSyncProfile();
      if (profile?.ownerUid != null && profile!.ownerUid != expectedUid) return;
    } catch (_) {
      // Do not start an automatic cloud operation if local identity cannot be read.
      return;
    }
    try {
      final results = await Connectivity().checkConnectivity();
      if (!_hasNetworkInterface(results)) return;
    } catch (_) {
      // Connectivity is only a hint; Firestore errors are handled by syncNow.
    }
    // Re-check after every await: the account may have changed while checking
    // the local profile or network state.
    if (FirebaseAuth.instance.currentUser?.uid != expectedUid) return;
    await _syncNow(automatic: true);
  }

  void _scheduleRetry({bool continuePaging = false}) {
    _retryTimer?.cancel();
    final delay = continuePaging ? const Duration(seconds: 2) : _retryDelay;
    if (!continuePaging) {
      _retryDelay = Duration(
        seconds: (_retryDelay.inSeconds * 2).clamp(30, 1800).toInt(),
      );
    }
    _retryTimer = Timer(delay, () { _attemptAutomaticSync(); });
  }

  Future<void> _syncNow({bool automatic = false}) async {
    if (_working || !mounted) return;
    final attemptUid = FirebaseAuth.instance.currentUser?.uid;
    if (attemptUid == null) return;
    setState(() {
      _working = true;
      if (!automatic) {
        _error = null;
        _message = null;
      }
    });
    try {
      final report = await ref.read(cloudSyncServiceProvider).syncNow();
      if (report.authRequired && FirebaseAuth.instance.currentUser?.uid == attemptUid) {
        _authBlocked = true;
        _retryTimer?.cancel();
        _retryTimer = null;
      }
      if (mounted && FirebaseAuth.instance.currentUser?.uid == attemptUid) {
        setState(() {
          _message = ledgerText(context, en: '${report.uploaded} uploaded · ${report.downloaded} applied from cloud · ${report.conflicts} need review · ${report.remaining} waiting to upload.', ar: 'تم رفع ${report.uploaded} · طُبّق ${report.downloaded} من السحابة · ${report.conflicts} بحاجة إلى مراجعة · ${report.remaining} بانتظار الرفع.');
          _error = report.authRequired
              ? ledgerText(context, en: 'Your Firebase session is no longer valid. Sign out and sign in again before synchronizing.', ar: 'جلسة Firebase غير صالحة. سجّل الخروج ثم أعد تسجيل الدخول قبل المزامنة.')
              : report.error == null
                  ? null
                  : ledgerText(context, en: 'Synchronization could not be completed. Check your connection and account status.', ar: 'تعذرت المزامنة. تحقق من الاتصال وحالة الحساب.');
        });
      }
      if (report.authRequired) {
        // A revoked/expired session is not a transient network failure.
        _retryTimer?.cancel();
        _retryTimer = null;
      } else if (FirebaseAuth.instance.currentUser?.uid == attemptUid && report.hasMoreRemote) {
        _scheduleRetry(continuePaging: true);
      } else if (report.retryable &&
          FirebaseAuth.instance.currentUser?.uid == attemptUid &&
          (report.error != null || report.remaining > 0)) {
        _scheduleRetry();
      } else {
        _retryTimer?.cancel();
        _retryDelay = const Duration(seconds: 30);
      }
    } catch (error) {
      final sameAccount = FirebaseAuth.instance.currentUser?.uid == attemptUid;
      final terminalAuthFailure = _isTerminalSessionFailure(error);
      if (sameAccount && terminalAuthFailure) {
        _authBlocked = true;
        _retryTimer?.cancel();
        _retryTimer = null;
      }
      if (mounted && sameAccount) {
        setState(() => _error = terminalAuthFailure
            ? ledgerText(context, en: 'Your Firebase session is no longer valid. Sign out and sign in again before synchronizing.', ar: 'جلسة Firebase غير صالحة. سجّل الخروج ثم أعد تسجيل الدخول قبل المزامنة.')
            : ledgerText(context, en: 'Synchronization could not be completed. Check your connection and account status.', ar: 'تعذرت المزامنة. تحقق من الاتصال وحالة الحساب.'));
      }
      final retryable = SyncRetryPolicy.isRetryable(error);
      if (sameAccount && !terminalAuthFailure && retryable) {
        _scheduleRetry();
      } else if (!retryable || terminalAuthFailure) {
        _retryTimer?.cancel();
        _retryTimer = null;
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _exportCloudArchive() async {
    final password = await showBackupPasswordDialog(context, confirmPassword: true);
    if (!mounted || password == null) return;
    setState(() {
      _working = true;
      _error = null;
      _message = null;
    });
    try {
      final json = await ref.read(cloudSyncServiceProvider).exportCloudArchiveJson();
      if (utf8.encode(json).length > CloudEventArchive.maxArchiveBytes) {
        throw StateError('The archive exceeds the safe 50 MiB file size. No file was saved.');
      }
      final bytes = await EncryptedBackupEnvelope.encrypt(
        payload: json,
        payloadType: 'cloud-event-archive',
        password: password,
        payloadLimitBytes: CloudEventArchive.maxArchiveBytes,
      );
      final now = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
      final path = await FilePicker.platform.saveFile(
        dialogTitle: ledgerText(context, en: 'Save encrypted LedgerPulse cloud archive', ar: 'حفظ أرشيف LedgerPulse السحابي المشفّر'),
        fileName: 'ledgerpulse-cloud-archive-$now.lparchive',
        type: FileType.custom,
        allowedExtensions: const ['lparchive'],
        bytes: Uint8List.fromList(bytes),
      );
      if (mounted) {
        setState(() => _message = path == null
            ? ledgerText(context, en: 'Cloud archive export was cancelled.', ar: 'تم إلغاء تصدير الأرشيف السحابي.')
            : ledgerText(context, en: 'Encrypted cloud archive saved. Keep its password separately; it cannot be recovered.', ar: 'تم حفظ الأرشيف السحابي المشفّر. احتفظ بكلمة المرور بشكل منفصل؛ فلا يمكن استعادتها.'));
      }
    } catch (_) {
      if (mounted) setState(() => _error = ledgerText(context, en: 'The operation could not be completed. Check your connection and try again.', ar: 'تعذر إكمال العملية. تحقق من الاتصال وحاول مجدداً.'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restoreCloudArchive() async {
    setState(() {
      _working = true;
      _error = null;
      _message = null;
    });
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['lparchive', 'json'],
        withData: true,
        allowMultiple: false,
      );
      if (picked == null || picked.files.isEmpty) return;
      final file = picked.files.single;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty || bytes.length > EncryptedBackupEnvelope.maxEnvelopeBytes) {
        throw const FormatException('The selected archive is empty or exceeds the safe file size.');
      }

      late final String source;
      if (file.name.toLowerCase().endsWith('.lparchive')) {
        if (mounted) setState(() => _working = false);
        final password = await showBackupPasswordDialog(context, confirmPassword: false);
        if (!mounted || password == null) return;
        setState(() => _working = true);
        source = await EncryptedBackupEnvelope.decrypt(
          encryptedBytes: bytes,
          expectedPayloadType: 'cloud-event-archive',
          password: password,
          payloadLimitBytes: CloudEventArchive.maxArchiveBytes,
        );
      } else {
        if (bytes.length > CloudEventArchive.maxArchiveBytes) {
          throw const FormatException('The selected archive exceeds the safe 50 MiB size.');
        }
        if (mounted) setState(() => _working = false);
        final accepted = await confirmLegacyPlaintextBackup(context);
        if (!mounted || !accepted) return;
        setState(() => _working = true);
        source = utf8.decode(bytes, allowMalformed: false);
      }

      final archive = CloudEventArchive.fromJson(source);
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || archive.uid != user.uid) {
        throw StateError('Select an archive created by this same Firebase account.');
      }
      if (!mounted) return;
      setState(() => _working = false);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(ledgerText(context, en: 'Restore cloud event archive?', ar: 'هل تريد استعادة أرشيف الأحداث السحابي؟')),
          content: Text(ledgerText(
            context,
            en: 'The archive contains ${archive.eventCount} events. It can be restored to an empty cloud stream or resumed when existing cloud events exactly match archive records and form a causally complete subset of this archive. Existing records will never be deleted or overwritten. Pause synchronization on other devices until this restore finishes; a concurrent new event can prevent safe recovery. Budget estimate (nominal, before transaction retries): up to ${archive.estimatedRestoreReads} Firestore document reads and ${archive.estimatedRestoreWrites} document creates. The reads include the existing-stream preflight, create-only transaction checks for missing events, and final verification. Actual reads can be higher if Firestore retries transactions or other devices are active. The remaining daily Spark quota is not available to the app, so this estimate cannot guarantee that the restore will fit. Do not enable billing to complete it.',
            ar: 'يحتوي الأرشيف على ${archive.eventCount} حدثاً. يمكن استعادته إلى سجل سحابي فارغ، أو استكماله إذا كانت الأحداث الموجودة مطابقة تماماً لسجلات الأرشيف وتشكل جزءاً سببياً مكتملاً منه. لن تُحذف السجلات الموجودة أو تُستبدل. أوقف المزامنة على الأجهزة الأخرى حتى تنتهي الاستعادة؛ فقد يمنع حدث جديد متزامن الاستعادة الآمنة. تقدير الاستخدام الاسمي قبل إعادة محاولة المعاملات: حتى ${archive.estimatedRestoreReads} قراءة لمستندات Firestore وإنشاء ${archive.estimatedRestoreWrites} مستنداً. تشمل القراءات فحص السجل الحالي والتحقق داخل المعاملة من المستندات الناقصة والتحقق النهائي. قد يزيد العدد الفعلي إذا أعاد Firestore تنفيذ المعاملات أو كانت أجهزة أخرى نشطة. لا يستطيع التطبيق معرفة الحصة اليومية المتبقية في خطة Spark، لذلك لا يضمن هذا التقدير أن الاستعادة ستقع ضمن الحصة. لا تفعّل الفوترة لإكمال العملية.',
          )),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ledgerText(context, en: 'Continue restore', ar: 'متابعة الاستعادة')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _working = true);
      final report = await ref.read(cloudSyncServiceProvider)
          .restoreCloudArchiveJson(source);
      if (mounted) {
        setState(() => _message = ledgerText(
          context,
          en: 'Cloud archive restore completed: ${report.restored} events restored, ${report.alreadyPresent} already present. Synchronize this device to replay the ledger. The cloud archive does not replace a local database backup.',
          ar: 'اكتملت استعادة الأرشيف السحابي: تمت استعادة ${report.restored} حدثاً، وكان ${report.alreadyPresent} موجوداً مسبقاً. زامن هذا الجهاز لإعادة بناء السجل. الأرشيف السحابي لا يحل محل النسخة الاحتياطية لقاعدة البيانات المحلية.',
        ));
      }
    } catch (_) {
      if (mounted) setState(() => _error = ledgerText(context, en: 'The operation could not be completed. Check your connection and try again.', ar: 'تعذر إكمال العملية. تحقق من الاتصال وحاول مجدداً.'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  bool _isTerminalSessionFailure(Object error) {
    if (error is! FirebaseAuthException) return false;
    // These failures cannot be repaired by repeating the same background
    // request. Require an explicit account action instead of retrying forever.
    return const {
      'user-disabled',
      'user-not-found',
      'user-token-expired',
      'invalid-user-token',
      'invalid-credential',
      'requires-recent-login',
      'too-many-requests',
    }.contains(error.code);
  }

  Future<void> _signOut() async {
    final shouldSignOut = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(
          context,
          en: 'Sign out of cloud sync?',
          ar: 'تسجيل الخروج من المزامنة السحابية؟',
        )),
        content: Text(ledgerText(
          context,
          en: 'Signing out disconnects this Firebase account but does not delete, encrypt, or lock the financial records stored on this device. Anyone with access to this device may still be able to open the local ledger. Create and keep a password-encrypted backup before changing devices.',
          ar: 'يؤدي تسجيل الخروج إلى فصل حساب Firebase، لكنه لا يحذف السجلات المالية المخزنة على هذا الجهاز ولا يشفّرها أو يقفلها. قد يتمكن أي شخص يصل إلى هذا الجهاز من فتح السجل المحلي. أنشئ نسخة احتياطية مشفّرة بكلمة مرور واحتفظ بها قبل تغيير الجهاز.',
        )),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(ledgerText(context, en: 'Sign out', ar: 'تسجيل الخروج')),
          ),
        ],
      ),
    );
    if (!mounted || shouldSignOut != true) return;

    _retryTimer?.cancel();
    _retryTimer = null;
    _passwordController.clear();
    setState(() {
      _working = true;
      _error = null;
      _message = null;
    });
    try {
      await FirebaseAuth.instance.signOut();
      _passwordController.clear();
    } catch (error) {
      if (mounted) setState(() => _error = _authErrorMessage(context, error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }
}

class _StatusText extends StatelessWidget {
  const _StatusText(this.value, {this.isError = false});
  final String value;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Text(
        ledgerKnownText(context, value),
        style: TextStyle(
          color: isError ? Theme.of(context).colorScheme.error : null,
        ),
      ),
    );
  }
}
