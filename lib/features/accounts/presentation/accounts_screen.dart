import 'package:flutter/material.dart';
import '../../../core/localization/ledger_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/money/money_format.dart';
import '../../../core/money/money_parser.dart';
import '../../../core/providers/database_provider.dart';
import '../../currencies/presentation/currencies_screen.dart';

class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final database = ref.watch(databaseProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(ledgerText(context, en: 'Accounts', ar: 'الحسابات')),
        actions: [
          IconButton(
            tooltip: ledgerText(context, en: 'Currencies and exchange rates', ar: 'العملات وأسعار الصرف'),
            icon: const Icon(Icons.currency_exchange),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const CurrenciesScreen(),
              ),
            ),
          ),
        ],
      ),
      body: StreamBuilder<List<FinancialAccount>>(
        stream: database.watchAccounts(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text(ledgerText(context, en: 'Could not load accounts.', ar: 'تعذر تحميل الحسابات.')));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final accounts = snapshot.data!;
          if (accounts.isEmpty) {
            return const _AccountsEmptyState();
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
            itemCount: accounts.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) =>
                _AccountCard(account: accounts[index]),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showCreateAccount(context, ref),
        icon: const Icon(Icons.add),
        label: Text(ledgerText(context, en: 'Add account', ar: 'إضافة حساب')),
      ),
    );
  }
}

class _AccountCard extends ConsumerWidget {
  const _AccountCard({required this.account});

  final FinancialAccount account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final database = ref.watch(databaseProvider);
    return Card(
      elevation: 0,
      child: StreamBuilder<List<LedgerTransaction>>(
        stream: database.watchRecentTransactions(),
        builder: (context, _) => FutureBuilder<int>(
          future: database.calculateAccountBalance(account.id),
          builder: (context, snapshot) {
            final balance = snapshot.data;
            return FutureBuilder<LedgerCurrency>(
              future: database.getCurrency(account.currencyCode),
              builder: (context, currencySnapshot) {
              final scale = currencySnapshot.data?.minorUnitScale ?? 2;
              return ListTile(
            leading: CircleAvatar(
              child: Icon(_accountIcon(account.accountType)),
            ),
            title: Text(account.name),
            subtitle: Text(
              '${_accountTypeLabel(context, account.accountType)} · ${account.currencyCode}',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (snapshot.connectionState == ConnectionState.waiting)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Text(
                    balance == null
                        ? '—'
                        : formatMinorAmount(
                            balance,
                            currencyCode: account.currencyCode,
                            decimalDigits: scale,
                          ),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                PopupMenuButton<String>(
                  tooltip: ledgerText(context, en: 'Account actions', ar: 'إجراءات الحساب'),
                  onSelected: (action) async {
                    if (action == 'rename') {
                      await _renameAccount(context, ref);
                    } else if (action == 'archive') {
                      await _archiveAccount(context, ref);
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'rename',
                      child: ListTile(
                        dense: true,
                        leading: Icon(Icons.edit_outlined),
                        title: Text(ledgerText(context, en: 'Rename', ar: 'إعادة تسمية')),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'archive',
                      child: ListTile(
                        dense: true,
                        leading: Icon(Icons.archive_outlined),
                        title: Text(ledgerText(context, en: 'Archive', ar: 'أرشفة')),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            );
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _renameAccount(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController(text: account.name);
    final formKey = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(context, en: 'Rename account', ar: 'إعادة تسمية الحساب')),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            maxLength: 80,
            autofocus: true,
            decoration: InputDecoration(labelText: ledgerText(context, en: 'Account name', ar: 'اسم الحساب')),
            validator: (value) => value == null || value.trim().isEmpty
                ? ledgerText(context, en: 'Account name is required.', ar: 'اسم الحساب مطلوب.')
                : null,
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
    if (confirmed == true) {
      try {
        await ref.read(databaseProvider).renameAccount(
              accountId: account.id,
              name: controller.text,
            );
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذرت إعادة تسمية الحساب. حاول مجدداً.'))),
          );
        }
      }
    }
    controller.dispose();
  }

  Future<void> _archiveAccount(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(context, en: 'Archive account?', ar: 'هل تريد أرشفة الحساب؟')),
        content: Text(ledgerText(context, en: 'Only accounts with a zero balance can be archived. Archived accounts will be hidden from new entries, while their history is retained.', ar: 'يمكن أرشفة الحسابات ذات الرصيد الصفري فقط. ستُخفى الحسابات المؤرشفة من الإدخالات الجديدة مع الاحتفاظ بسجلها.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(ledgerText(context, en: 'Archive', ar: 'أرشفة')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(databaseProvider).archiveAccount(account.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'Account archived.', ar: 'تمت أرشفة الحساب.'))),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذرت أرشفة الحساب. تحقق من الرصيد وحاول مجدداً.'))),
        );
      }
    }
  }
}

Future<void> _showCreateAccount(BuildContext context, WidgetRef ref) async {
  final database = ref.read(databaseProvider);
  final currencies = await database.listCurrencies();
  if (currencies.isEmpty || !context.mounted) return;
  final nameController = TextEditingController();
  final openingBalanceController = TextEditingController(text: '0');
  final formKey = GlobalKey<FormState>();
  var accountType = 'cash';
  var currencyCode = currencies.any((c) => c.code == 'USD')
      ? 'USD'
      : currencies.first.code;
  LedgerCurrency selectedCurrency() =>
      currencies.firstWhere((c) => c.code == currencyCode);

  final created = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(ledgerText(context, en: 'Create account', ar: 'إنشاء حساب')),
        content: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: nameController,
                  maxLength: 80,
                  autofocus: true,
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Account name', ar: 'اسم الحساب')),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? ledgerText(context, en: 'Account name is required.', ar: 'اسم الحساب مطلوب.') : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: accountType,
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Account type', ar: 'نوع الحساب')),
                  items: [
                    DropdownMenuItem(value: 'cash', child: Text(ledgerText(context, en: 'Cash', ar: 'نقدي'))),
                    DropdownMenuItem(value: 'bank', child: Text(ledgerText(context, en: 'Bank account', ar: 'حساب مصرفي'))),
                    DropdownMenuItem(value: 'wallet', child: Text(ledgerText(context, en: 'Digital wallet', ar: 'محفظة رقمية'))),
                    DropdownMenuItem(value: 'other', child: Text(ledgerText(context, en: 'Other', ar: 'أخرى'))),
                  ],
                  onChanged: (value) {
                    if (value != null) setDialogState(() => accountType = value);
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: currencyCode,
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Account currency', ar: 'عملة الحساب')),
                  items: currencies.map((c) => DropdownMenuItem(
                    value: c.code, child: Text('${c.code} · ${c.localizedName}'),
                  )).toList(),
                  onChanged: (value) {
                    if (value != null) setDialogState(() {
                      currencyCode = value;
                      openingBalanceController.text =
                          selectedCurrency().minorUnitScale == 0 ? '0' :
                          '0.${'0' * selectedCurrency().minorUnitScale}';
                    });
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: openingBalanceController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: ledgerText(context, en: 'Opening balance (${selectedCurrency().code})', ar: 'الرصيد الافتتاحي (${selectedCurrency().code})'),
                    helperText: ledgerText(context, en: 'Precision: ${selectedCurrency().minorUnitScale} decimal places.', ar: 'دقة العملة: ${selectedCurrency().minorUnitScale} منازل عشرية.'),
                  ),
                  validator: (value) {
                    final amount = parseAmountToMinor(
                      value ?? '', decimalDigits: selectedCurrency().minorUnitScale,
                    );
                    return amount == null ? ledgerText(context, en: 'Enter a valid non-negative amount.', ar: 'أدخل مبلغاً صالحاً غير سالب.') : null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء'))),
          FilledButton(onPressed: () {
            if (formKey.currentState!.validate()) Navigator.pop(dialogContext, true);
          }, child: Text(ledgerText(context, en: 'Create', ar: 'إنشاء'))),
        ],
      ),
    ),
  );
  if (created == true) {
    try {
      await database.createAccount(
        name: nameController.text,
        accountType: accountType,
        currencyCode: currencyCode,
        openingBalanceMinor: parseAmountToMinor(
          openingBalanceController.text,
          decimalDigits: selectedCurrency().minorUnitScale,
        )!,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'Account created.', ar: 'تم إنشاء الحساب.'))),
        );
      }
    } catch (error) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذر إنشاء الحساب. تحقق من البيانات وحاول مجدداً.'))),
      );
    }
  }
  nameController.dispose();
  openingBalanceController.dispose();
}

IconData _accountIcon(String type) {
  switch (type) {
    case 'bank':
      return Icons.account_balance_outlined;
    case 'wallet':
      return Icons.account_balance_wallet_outlined;
    case 'cash':
      return Icons.payments_outlined;
    default:
      return Icons.account_balance_wallet_outlined;
  }
}

String _accountTypeLabel(BuildContext context, String type) {
  switch (type) {
    case 'bank':
      return ledgerText(context, en: 'Bank account', ar: 'حساب مصرفي');
    case 'wallet':
      return ledgerText(context, en: 'Digital wallet', ar: 'محفظة رقمية');
    case 'cash':
      return ledgerText(context, en: 'Cash', ar: 'نقدي');
    default:
      return ledgerText(context, en: 'Other', ar: 'أخرى');
  }
}

class _AccountsEmptyState extends StatelessWidget {
  const _AccountsEmptyState();

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.account_balance_wallet_outlined, size: 52),
              const SizedBox(height: 16),
              Text(
                ledgerText(context, en: 'No accounts yet', ar: 'لا توجد حسابات بعد'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(ledgerText(context, en: 'Add a cash, bank, or wallet account to start recording your money.', ar: 'أضف حساباً نقدياً أو مصرفياً أو محفظة للبدء بتسجيل أموالك.'), textAlign: TextAlign.center),
            ],
          ),
        ),
      );
}
