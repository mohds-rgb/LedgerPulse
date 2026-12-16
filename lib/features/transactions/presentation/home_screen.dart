import 'package:flutter/material.dart';
import '../../../core/localization/ledger_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/database/app_database.dart';
import '../../../core/money/money_format.dart';
import '../../../core/money/money_parser.dart';
import '../../../core/providers/database_provider.dart';
import '../../backup/presentation/backup_screen.dart';
import 'recovery_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final database = ref.watch(databaseProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(ledgerText(context, en: 'Overview', ar: 'نظرة عامة')),
        actions: [
          IconButton(
            tooltip: ledgerText(context, en: 'Transfer between accounts', ar: 'تحويل بين الحسابات'),
            onPressed: () => showTransferSheet(context, ref),
            icon: const Icon(Icons.swap_horiz_rounded),
          ),
          IconButton(
            tooltip: ledgerText(context, en: 'Deleted records', ar: 'السجلات المحذوفة'),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const RecoveryScreen(),
                ),
              );
            },
            icon: const Icon(Icons.restore_from_trash_outlined),
          ),
          IconButton(
            tooltip: ledgerText(context, en: 'Backup and restore', ar: 'النسخ الاحتياطي والاستعادة'),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const BackupScreen(),
                ),
              );
            },
            icon: const Icon(Icons.backup_outlined),
          ),
          IconButton(
            tooltip: ledgerText(context, en: 'Offline storage information', ar: 'معلومات التخزين دون اتصال'),
            onPressed: () => _showLocalStorageInfo(context),
            icon: const Icon(Icons.cloud_off_outlined),
          ),
        ],
      ),
      body: StreamBuilder<List<LedgerTransaction>>(
        stream: database.watchRecentTransactions(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Text(ledgerText(context, en: 'Could not load local transactions.', ar: 'تعذر تحميل السجلات المحلية.')),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final entries = snapshot.data!;
          if (entries.isEmpty) return const _EmptyState();

          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
            itemCount: entries.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final item = entries[index];
              return _TransactionCard(item: item);
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showEntrySheet(context, ref),
        icon: const Icon(Icons.add),
        label: Text(ledgerText(context, en: 'New entry', ar: 'إضافة سجل جديد')),
      ),
    );
  }

  void _showLocalStorageInfo(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(context, en: 'Offline-first storage', ar: 'التخزين المحلي أولاً')),
        content: Text(ledgerText(context, en: 'Your financial records are stored in the local database on this device. Cloud accounts and synchronization are available as an optional Firebase feature after the project is configured and cloud sync is enabled. Until then, your ledger continues to work locally without sending data to the cloud.', ar: 'تُخزّن سجلاتك المالية في قاعدة البيانات المحلية على هذا الجهاز. تتوفر الحسابات السحابية والمزامنة كميزة اختيارية عبر Firebase بعد إعداد المشروع وتفعيل المزامنة السحابية. وحتى ذلك الحين، يواصل سجلك العمل محلياً دون إرسال البيانات إلى السحابة.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(ledgerText(context, en: 'Close', ar: 'إغلاق')),
          ),
        ],
      ),
    );
  }
}

class _TransactionCard extends ConsumerWidget {
  const _TransactionCard({required this.item});

  final LedgerTransaction item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTransfer = item.transferId != null ||
        item.type == 'transfer_in' ||
        item.type == 'transfer_out';
    final isExpense = item.type == 'expense' || item.type == 'transfer_out';
    final title = item.type == 'transfer_in'
        ? ledgerText(context, en: 'Transfer received', ar: 'تحويل وارد')
        : item.type == 'transfer_out'
            ? ledgerText(context, en: 'Transfer sent', ar: 'تحويل صادر')
            : item.category;
    final date = DateTime.fromMillisecondsSinceEpoch(item.occurredAt);
    final color = item.type == 'expense'
        ? Theme.of(context).colorScheme.error
        : item.type == 'income'
            ? Colors.green.shade700
            : Theme.of(context).colorScheme.onSurface;

    return FutureBuilder<LedgerCurrency>(
      future: ref.read(databaseProvider).getCurrency(item.currencyCode),
      builder: (context, currencySnapshot) {
      final scale = currencySnapshot.data?.minorUnitScale ?? 2;
      return Card(
      elevation: 0,
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
          child: Icon(
            isTransfer
                ? Icons.swap_horiz_rounded
                : item.type == 'income'
                    ? Icons.south_west_rounded
                    : item.necessityType == 'essential'
                        ? Icons.home_outlined
                        : Icons.shopping_bag_outlined,
          ),
        ),
        title: Text(title),
        subtitle: Text(
          '${DateFormat.yMMMd().format(date)}'
          '${item.note == null || item.note!.isEmpty ? '' : ' · ${item.note}'}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${isExpense ? '−' : '+'}'
              '${formatMinorAmount(item.amountMinor, currencyCode: item.currencyCode, decimalDigits: scale)}',
              style: TextStyle(fontWeight: FontWeight.w700, color: color),
            ),
            PopupMenuButton<String>(
              tooltip: ledgerText(context, en: 'Transaction actions', ar: 'إجراءات المعاملة'),
              onSelected: (action) async {
                if (action == 'edit') {
                  await _editTransaction(context, ref);
                } else if (action == 'delete') {
                  await _deleteTransaction(context, ref);
                } else if (action == 'history') {
                  await _showRevisionHistory(context, ref);
                }
              },
              itemBuilder: (context) => [
                if (!isTransfer) ...[
                  const PopupMenuItem(
                    value: 'edit',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.edit_outlined),
                      title: Text(ledgerText(context, en: 'Edit', ar: 'تعديل')),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'history',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.history_rounded),
                      title: Text(ledgerText(context, en: 'Revision history', ar: 'سجل المراجعات')),
                    ),
                  ),
                ],
                const PopupMenuItem(
                  value: 'delete',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.delete_outline),
                    title: Text(ledgerText(context, en: 'Delete', ar: 'حذف')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
      },
    );
  }

  Future<void> _editTransaction(BuildContext context, WidgetRef ref) async {
    final currency = await ref.read(databaseProvider).getCurrency(item.currencyCode);
    final scale = currency.minorUnitScale;
    final amountController = TextEditingController(
      text: _amountText(item.amountMinor, scale),
    );
    final categoryController = TextEditingController(text: item.category);
    final noteController = TextEditingController(text: item.note ?? '');
    final formKey = GlobalKey<FormState>();

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(context, en: 'Edit transaction', ar: 'تعديل السجل')),
        content: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: amountController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: ledgerText(context, en: 'Amount (${item.currencyCode})', ar: 'المبلغ (${item.currencyCode})'),
                  ),
                  validator: (value) {
                    final amount = parseAmountToMinor(value ?? '', decimalDigits: scale);
                    return amount == null || amount <= 0
                        ? ledgerText(context, en: 'Enter a valid amount.', ar: 'أدخل مبلغاً صالحاً.')
                        : null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: categoryController,
                  maxLength: 80,
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Category', ar: 'الفئة')),
                  validator: (value) =>
                      value == null || value.trim().isEmpty
                          ? ledgerText(context, en: 'Category is required.', ar: 'الفئة مطلوبة.')
                          : null,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: noteController,
                  maxLength: 160,
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Note', ar: 'ملاحظة')),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: Text(ledgerText(context, en: 'Save', ar: 'حفظ')),
          ),
        ],
      ),
    );

    if (result == true) {
      try {
        await ref.read(databaseProvider).reviseTransaction(
              transactionId: item.id,
              newAmountMinor: parseAmountToMinor(amountController.text, decimalDigits: scale)!,
              newCategory: categoryController.text,
              newNote: noteController.text,
              reason: 'Edited from transaction history',
            );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ledgerText(context, en: 'Transaction updated.', ar: 'تم تحديث المعاملة.'))),
          );
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذر تحديث السجل. تحقق من البيانات وحاول مجدداً.'))),
          );
        }
      }
    }
    amountController.dispose();
    categoryController.dispose();
    noteController.dispose();
  }

  Future<void> _deleteTransaction(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(context, en: 'Delete transaction?', ar: 'هل تريد حذف السجل؟')),
        content: Text(
          item.transferId == null
              ? ledgerText(context, en: 'This record will be hidden from the active ledger. Its local row will remain as a soft-deleted record.', ar: 'سيُخفى هذا السجل من السجل النشط، مع الاحتفاظ به محلياً كسجل محذوف حذفاً منطقياً.')
              : ledgerText(context, en: 'This is a linked transfer. Both sides will be hidden from the active ledger together.', ar: 'هذا تحويل مترابط. سيُخفى طرفا التحويل من السجل النشط معاً.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(ledgerText(context, en: 'Delete', ar: 'حذف')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await ref.read(databaseProvider).softDeleteTransaction(item.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'Transaction deleted.', ar: 'تم حذف السجل.'))),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذر حذف السجل. حاول مجدداً.'))),
        );
      }
    }
  }

  String _amountText(int minor, int scale) {
    var factor = 1;
    for (var i = 0; i < scale; i++) { factor *= 10; }
    final whole = minor ~/ factor;
    if (scale == 0) return '$whole';
    final fraction = (minor % factor).toString().padLeft(scale, '0');
    return '$whole.$fraction';
  }

  Future<void> _showRevisionHistory(BuildContext context, WidgetRef ref) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(context, en: 'Transaction revision history', ar: 'سجل تعديلات المعاملة')),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: StreamBuilder<List<TransactionRevision>>(
            stream: ref
                .read(databaseProvider)
                .watchTransactionRevisions(item.id),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(child: Text(ledgerText(context, en: 'Could not load revision history.', ar: 'تعذر تحميل سجل التعديلات.')));
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final revisions = snapshot.data!;
              if (revisions.isEmpty) {
                return const Center(
                  child: Text(ledgerText(context, en: 'No previous revisions have been recorded.', ar: 'لا توجد تعديلات سابقة مسجلة.')),
                );
              }
              return ListView.separated(
                itemCount: revisions.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) => _RevisionTile(
                  revision: revisions[index],
                  currencyCode: item.currencyCode,
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(ledgerText(context, en: 'Close', ar: 'إغلاق')),
          ),
        ],
      ),
    );
  }
}

class _RevisionTile extends ConsumerWidget {
  const _RevisionTile({
    required this.revision,
    required this.currencyCode,
  });

  final TransactionRevision revision;
  final String currencyCode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final changedAt =
        DateTime.fromMillisecondsSinceEpoch(revision.changedAt);
    return FutureBuilder<LedgerCurrency>(
      future: ref.read(databaseProvider).getCurrency(currencyCode),
      builder: (context, currencySnapshot) {
      final scale = currencySnapshot.data?.minorUnitScale ?? 2;
      return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${formatMinorAmount(revision.previousAmountMinor, currencyCode: currencyCode, decimalDigits: scale)} · ${revision.previousCategory}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(DateFormat.yMMMd().add_jm().format(changedAt)),
          if (revision.previousNote != null && revision.previousNote!.isNotEmpty)
            Text(ledgerText(context, en: 'Note: ', ar: 'الملاحظة: ') + revision.previousNote!),
          if (revision.reason != null && revision.reason!.isNotEmpty)
            Text(ledgerText(context, en: 'Reason: ', ar: 'السبب: ') + revision.reason!),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: () => _restoreRevision(context, ref),
              icon: const Icon(Icons.history_rounded, size: 18),
              label: Text(ledgerText(context, en: 'Restore this version', ar: 'استعادة هذا الإصدار')),
            ),
          ),
        ],
      ),
    );
      },
    );
  }

  Future<void> _restoreRevision(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(context, en: 'Restore this version?', ar: 'هل تريد استعادة هذا الإصدار؟')),
        content: Text(ledgerText(context, en: 'The selected values will become the current transaction. The current values will first be saved as a new revision.', ar: 'ستصبح القيم المحددة هي بيانات المعاملة الحالية، وسيتم أولاً حفظ القيم الحالية كسجل مراجعة جديد.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(ledgerText(context, en: 'Restore version', ar: 'استعادة الإصدار')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref
          .read(databaseProvider)
          .revertTransactionToRevision(revision.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'Previous transaction version restored.', ar: 'تمت استعادة إصدار المعاملة السابق.'))),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذرت استعادة النسخة السابقة. حاول مجدداً.'))),
        );
      }
    }
  }
}

Future<void> showEntrySheet(BuildContext context, WidgetRef ref) async {
  final amountController = TextEditingController();
  final noteController = TextEditingController();
  var entryType = 'expense';
  var necessityType = 'essential';
  var selectedAccountId = '';
  var selectedCategory = '';
  var saving = false;
  var selectedRateId = '';
  final database = ref.read(databaseProvider);
  final currencyRows = await database.listCurrencies(activeOnly: false);
  final currencyScales = {for (final currency in currencyRows) currency.code: currency.minorUnitScale};
  final manualRates = await database.listManualExchangeRates();

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) {
      return StreamBuilder<List<FinancialAccount>>(
        stream: database.watchAccounts(),
        builder: (context, accountSnapshot) {
          if (accountSnapshot.hasError) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Text(ledgerText(context, en: 'Could not load accounts.', ar: 'تعذر تحميل الحسابات.')),
            );
          }
          if (!accountSnapshot.hasData) {
            return const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final accounts = accountSnapshot.data!;
          if (accounts.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.account_balance_wallet_outlined, size: 44),
                  const SizedBox(height: 12),
                  Text(ledgerText(context, en: 'Create an account first from the Accounts tab, then add a transaction.', ar: 'أنشئ حساباً أولاً من تبويب الحسابات، ثم أضف معاملة.'), textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: Text(ledgerText(context, en: 'Close', ar: 'إغلاق')),
                  ),
                ],
              ),
            );
          }
          if (!accounts.any((account) => account.id == selectedAccountId)) {
            selectedAccountId = accounts.first.id;
          }

          return StatefulBuilder(
            builder: (context, setSheetState) {
              return StreamBuilder<List<FinancialCategory>>(
                stream: database.watchCategories(kind: entryType),
                builder: (context, categorySnapshot) {
                  final builtIns = entryType == 'income'
                      ? const ['Salary', 'Business', 'Gift', 'Other']
                      : const [
                          'General',
                          'Food',
                          'Housing',
                          'Transport',
                          'Health',
                        ];
                  final selectedAccount = accounts.firstWhere(
                    (account) => account.id == selectedAccountId,
                  );
                  final customCategories = categorySnapshot.data ?? [];
                  final categoryNames = <String>{
                    ...builtIns,
                    ...customCategories.map((category) => category.name),
                  }.toList();
                  if (!categoryNames.contains(selectedCategory)) {
                    selectedCategory = categoryNames.first;
                  }

                  return Padding(
                    padding: EdgeInsets.fromLTRB(
                      20,
                      8,
                      20,
                      MediaQuery.of(context).viewInsets.bottom + 24,
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            ledgerText(context, en: entryType == 'income' ? 'New income' : 'New expense', ar: entryType == 'income' ? 'دخل جديد' : 'مصروف جديد'),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 16),
                          DropdownButtonFormField<String>(
                            value: entryType,
                            decoration: InputDecoration(labelText: ledgerText(context, en: 'Entry type', ar: 'نوع القيد')),
                            items: [
                              DropdownMenuItem(
                                value: 'expense',
                                child: Text(ledgerText(context, en: 'Expense', ar: 'مصروف')),
                              ),
                              DropdownMenuItem(
                                value: 'income',
                                child: Text(ledgerText(context, en: 'Income', ar: 'دخل')),
                              ),
                            ],
                            onChanged: saving
                                ? null
                                : (value) {
                                    if (value != null) {
                                      setSheetState(() {
                                        entryType = value;
                                        selectedCategory = '';
                                        necessityType = 'essential';
                                      });
                                    }
                                  },
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: amountController,
                            autofocus: true,
                            keyboardType:
                                const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: ledgerText(context, en: 'Amount (${selectedAccount.currencyCode})', ar: 'المبلغ (${selectedAccount.currencyCode})'),
                              helperText: ledgerText(context, en: 'Up to ${currencyScales[selectedAccount.currencyCode] ?? 2} decimal places.', ar: 'حتى ${currencyScales[selectedAccount.currencyCode] ?? 2} منازل عشرية.'),
                              prefixIcon: const Icon(Icons.payments_outlined),
                            ),
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            value: selectedAccountId,
                            isExpanded: true,
                            decoration: InputDecoration(labelText: ledgerText(context, en: 'Account', ar: 'الحساب')),
                            items: accounts
                                .map(
                                  (account) => DropdownMenuItem(
                                    value: account.id,
                                    child: Text(
                                      '${account.name} · ${account.currencyCode}',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: saving
                                ? null
                                : (value) {
                                    if (value != null) {
                                      setSheetState(
                                        () => selectedAccountId = value,
                                      );
                                    }
                                  },
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            value: selectedCategory,
                            isExpanded: true,
                            decoration: InputDecoration(labelText: ledgerText(context, en: 'Category', ar: 'الفئة')),
                            items: categoryNames
                                .map(
                                  (value) => DropdownMenuItem(
                                    value: value,
                                    child: Text(value),
                                  ),
                                )
                                .toList(),
                            onChanged: saving
                                ? null
                                : (value) {
                                    if (value != null) {
                                      setSheetState(
                                        () => selectedCategory = value,
                                      );
                                    }
                                  },
                          ),
                          if (entryType == 'expense') ...[
                            const SizedBox(height: 12),
                            DropdownButtonFormField<String>(
                              value: necessityType,
                              decoration:
                                  InputDecoration(labelText: ledgerText(context, en: 'Spending type', ar: 'نوع الإنفاق')),
                              items: [
                                DropdownMenuItem(
                                  value: 'essential',
                                  child: Text(ledgerText(context, en: 'Essential', ar: 'أساسي')),
                                ),
                                DropdownMenuItem(
                                  value: 'discretionary',
                                  child: Text(ledgerText(context, en: 'Discretionary', ar: 'غير أساسي')),
                                ),
                              ],
                              onChanged: saving
                                  ? null
                                  : (value) {
                                      if (value != null) {
                                        setSheetState(
                                          () => necessityType = value,
                                        );
                                      }
                                    },
                            ),
                          ],
                          const SizedBox(height: 12),
                          TextField(
                            controller: noteController,
                            maxLength: 160,
                            decoration: InputDecoration(
                              labelText: ledgerText(context, en: 'Note (optional)', ar: 'ملاحظة (اختيارية)'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: saving
                                ? null
                                : () async {
                                    final amountMinor =
                                        parseAmountToMinor(
                                          amountController.text,
                                          decimalDigits: currencyScales[selectedAccount.currencyCode] ?? 2,
                                        );
                                    if (amountMinor == null || amountMinor <= 0) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            ledgerText(context, en: 'Enter a valid amount greater than zero.', ar: 'أدخل مبلغاً صالحاً أكبر من صفر.'),
                                          ),
                                        ),
                                      );
                                      return;
                                    }
                                    setSheetState(() => saving = true);
                                    try {
                                      await database.addFinancialEntry(
                                        accountId: selectedAccountId,
                                        type: entryType,
                                        amountMinor: amountMinor,
                                        currencyCode: selectedAccount.currencyCode,
                                        category: selectedCategory,
                                        necessityType: entryType == 'income'
                                            ? 'not_applicable'
                                            : necessityType,
                                        note: noteController.text,
                                      );
                                      if (sheetContext.mounted) {
                                        Navigator.pop(sheetContext);
                                      }
                                    } catch (error) {
                                      if (sheetContext.mounted) {
                                        setSheetState(() => saving = false);
                                        ScaffoldMessenger.of(sheetContext)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذر حفظ السجل. تحقق من البيانات وحاول مجدداً.'),
                                            ),
                                          ),
                                        );
                                      }
                                    }
                                  },
                            child: Text(ledgerText(context, en: saving ? 'Saving…' : 'Save entry', ar: saving ? 'جارٍ الحفظ…' : 'حفظ القيد')),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      );
    },
  );

  amountController.dispose();
  noteController.dispose();
}

Future<void> showTransferSheet(BuildContext context, WidgetRef ref) async {
  final amountController = TextEditingController();
  final noteController = TextEditingController();
  var fromAccountId = '';
  var toAccountId = '';
  var saving = false;
  var selectedRateId = '';
  final database = ref.read(databaseProvider);
  final currencyRows = await database.listCurrencies(activeOnly: false);
  final currencyScales = {for (final currency in currencyRows) currency.code: currency.minorUnitScale};
  final manualRates = await database.listManualExchangeRates();

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => StreamBuilder<List<FinancialAccount>>(
      stream: database.watchAccounts(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Text(ledgerText(context, en: 'Could not load accounts.', ar: 'تعذر تحميل الحسابات.')),
          );
        }
        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final accounts = snapshot.data!;
        if (accounts.length < 2) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              ledgerText(context, en: 'Create at least two active accounts to make a transfer.', ar: 'أنشئ حسابين نشطين على الأقل لإجراء تحويل.'),
              textAlign: TextAlign.center,
            ),
          );
        }

        return StatefulBuilder(
          builder: (context, setSheetState) {
            final eligibleSources = accounts;

            if (!eligibleSources.any((account) => account.id == fromAccountId)) {
              fromAccountId = eligibleSources.first.id;
            }
            final source = eligibleSources.firstWhere(
              (account) => account.id == fromAccountId,
            );
            final destinations = accounts
                .where((account) => account.id != source.id)
                .toList(growable: false);
            if (!destinations.any((account) => account.id == toAccountId)) {
              toAccountId = destinations.first.id;
            }
            final destination = destinations.firstWhere((account) => account.id == toAccountId);
            final crossCurrency = source.currencyCode != destination.currencyCode;
            final matchingRates = manualRates.where((rate) =>
              rate.baseCurrencyCode == source.currencyCode &&
              rate.quoteCurrencyCode == destination.currencyCode).toList(growable: false);
            if (!matchingRates.any((rate) => rate.id == selectedRateId)) {
              selectedRateId = matchingRates.isEmpty ? '' : matchingRates.first.id;
            }

            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                8,
                20,
                MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      ledgerText(context, en: 'Transfer between accounts', ar: 'تحويل بين الحسابات'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      value: fromAccountId,
                      isExpanded: true,
                      decoration:
                          InputDecoration(labelText: ledgerText(context, en: 'From account', ar: 'من الحساب')),
                      items: eligibleSources
                          .map((account) => DropdownMenuItem(
                                value: account.id,
                                child: Text(
                                  '${account.name} · ${account.currencyCode}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ))
                          .toList(),
                      onChanged: saving
                          ? null
                          : (value) {
                              if (value != null) {
                                setSheetState(() {
                                  fromAccountId = value;
                                  toAccountId = '';
                                });
                              }
                            },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: toAccountId,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: ledgerText(context, en: 'To account', ar: 'إلى الحساب')),
                      items: destinations
                          .map((account) => DropdownMenuItem(
                                value: account.id,
                                child: Text(
                                  '${account.name} · ${account.currencyCode}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ))
                          .toList(),
                      onChanged: saving
                          ? null
                          : (value) {
                              if (value != null) {
                                setSheetState(() => toAccountId = value);
                              }
                            },
                    ),
                    if (crossCurrency) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        value: matchingRates.any((rate) => rate.id == selectedRateId)
                            ? selectedRateId : null,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: ledgerText(context, en: 'Manual exchange rate', ar: 'سعر الصرف اليدوي')),
                        items: matchingRates.map((rate) => DropdownMenuItem(
                          value: rate.id,
                          child: Text('${rate.numerator} / ${rate.denominator} · ${rate.source}'),
                        )).toList(),
                        onChanged: saving ? null : (value) {
                          if (value != null) setSheetState(() => selectedRateId = value);
                        },
                      ),
                      if (matchingRates.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text(ledgerText(context, en: 'No manual rate exists for this direction. Add one in Currencies & Exchange Rates first.', ar: 'لا يوجد سعر صرف يدوي لهذا الاتجاه. أضف سعراً أولاً من شاشة العملات وأسعار الصرف.')),
                        ),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      controller: amountController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: ledgerText(context, en: 'Amount (${source.currencyCode})', ar: 'المبلغ (${source.currencyCode})'),
                        helperText: ledgerText(context, en: 'Up to ${currencyScales[source.currencyCode] ?? 2} decimal places.', ar: 'حتى ${currencyScales[source.currencyCode] ?? 2} منازل عشرية.'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: noteController,
                      maxLength: 160,
                      decoration:
                          InputDecoration(labelText: ledgerText(context, en: 'Note (optional)', ar: 'ملاحظة (اختيارية)')),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: saving || (crossCurrency && matchingRates.isEmpty)
                          ? null
                          : () async {
                              final amount =
                                  parseAmountToMinor(
                                    amountController.text,
                                    decimalDigits: currencyScales[source.currencyCode] ?? 2,
                                  );
                              if (amount == null || amount <= 0) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      ledgerText(context, en: 'Enter a valid positive amount.', ar: 'أدخل مبلغاً صالحاً موجباً.'),
                                    ),
                                  ),
                                );
                                return;
                              }
                              setSheetState(() => saving = true);
                              try {
                                await database.transfer(
                                  fromAccountId: fromAccountId,
                                  toAccountId: toAccountId,
                                  amountMinor: amount,
                                  note: noteController.text,
                                  exchangeRateId: crossCurrency ? selectedRateId : null,
                                );
                                if (sheetContext.mounted) {
                                  Navigator.pop(sheetContext);
                                }
                              } catch (error) {
                                if (sheetContext.mounted) {
                                  setSheetState(() => saving = false);
                                  ScaffoldMessenger.of(sheetContext).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذر إتمام التحويل. تحقق من البيانات وحاول مجدداً.'),
                                      ),
                                    ),
                                  );
                                }
                              }
                            },
                      child: Text(ledgerText(context, en: saving ? 'Saving…' : 'Save transfer', ar: saving ? 'جارٍ الحفظ…' : 'حفظ التحويل')),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ),
  );

  amountController.dispose();
  noteController.dispose();
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.account_balance_wallet_outlined,
              size: 56,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              ledgerText(context, en: 'Your ledger starts here', ar: 'سجلك المالي يبدأ هنا'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(ledgerText(context, en: 'Create an account, then record income, expenses, and transfers. Entries are saved on this device while offline.', ar: 'أنشئ حساباً، ثم سجّل الدخل والمصروفات والتحويلات. تُحفظ القيود على هذا الجهاز عند العمل دون اتصال.'), textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
