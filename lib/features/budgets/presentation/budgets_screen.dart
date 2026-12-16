import 'package:flutter/material.dart';
import '../../../core/localization/ledger_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/money/money_format.dart';
import '../../../core/money/money_parser.dart';
import '../../../core/providers/database_provider.dart';

int _budgetPercent(int value, int limit) {
  if (value <= 0 || limit <= 0) return 0;
  return (BigInt.from(value) * BigInt.from(100) ~/ BigInt.from(limit))
      .clamp(0, 100)
      .toInt();
}

class BudgetsScreen extends ConsumerWidget {
  const BudgetsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final database = ref.watch(databaseProvider);
    return Scaffold(
      appBar: AppBar(title: Text(ledgerText(context, en: 'Budgets', ar: 'الميزانيات'))),
      body: StreamBuilder<List<SpendingBudget>>(
        stream: database.watchBudgets(),
        builder: (context, budgetSnapshot) {
          if (budgetSnapshot.hasError) {
            return Center(child: Text(ledgerText(context, en: 'Could not load budgets.', ar: 'تعذر تحميل الميزانيات.')));
          }
          if (!budgetSnapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final budgets = budgetSnapshot.data!;
          if (budgets.isEmpty) return const _BudgetsEmptyState();

          // Transaction changes refresh the budget progress cards.
          return StreamBuilder<List<LedgerTransaction>>(
            stream: database.watchRecentTransactions(),
            builder: (context, _) => ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              itemCount: budgets.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) =>
                  _BudgetCard(budget: budgets[index]),
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showCreateBudgetDialog(context, ref),
        icon: const Icon(Icons.add),
        label: Text(ledgerText(context, en: 'New budget', ar: 'ميزانية جديدة')),
      ),
    );
  }
}

class _BudgetCard extends ConsumerWidget {
  const _BudgetCard({required this.budget});

  final SpendingBudget budget;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final database = ref.watch(databaseProvider);
    return FutureBuilder<BudgetProgress>(
      future: database.calculateBudgetProgress(budget.id),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Card(
            elevation: 0,
            child: ListTile(
              title: Text(budget.name),
              subtitle: Text(ledgerText(context, en: 'Could not calculate budget progress.', ar: 'تعذر حساب تقدم الميزانية.')),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Card(
            elevation: 0,
            child: Padding(
              padding: EdgeInsets.all(20),
              child: LinearProgressIndicator(),
            ),
          );
        }
        final progress = snapshot.data!;
        final ratio = (progress.spentMinor / budget.limitMinor)
            .clamp(0.0, 1.0)
            .toDouble();
        final isOver = progress.isOverLimit;
        final periodStart =
            DateTime.fromMillisecondsSinceEpoch(budget.startAt);
        final periodEnd = DateTime.fromMillisecondsSinceEpoch(budget.endAt);

        return FutureBuilder<LedgerCurrency>(
          future: database.getCurrency(budget.currencyCode),
          builder: (context, currencySnapshot) {
            final currencyScale = currencySnapshot.data?.minorUnitScale ?? 2;
            return Card(
          elevation: 0,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        budget.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: ledgerText(context, en: 'Budget actions', ar: 'إجراءات الميزانية'),
                      onSelected: (action) {
                        if (action == 'archive') _archiveBudget(context, ref);
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'archive',
                          child: ListTile(
                            dense: true,
                            leading: const Icon(Icons.archive_outlined),
                            title: Text(ledgerText(context, en: 'Archive budget', ar: 'أرشفة الميزانية')),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Text(
                  '${ledgerText(context, en: budget.periodType == 'monthly' ? 'Monthly' : 'Weekly', ar: budget.periodType == 'monthly' ? 'شهري' : 'أسبوعي')} · '
                  '${_formatDate(periodStart)} – ${_formatDate(periodEnd)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(
                        formatMinorAmount(
                          progress.spentMinor,
                          currencyCode: budget.currencyCode,
                          decimalDigits: currencyScale,
                        ),
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              color: isOver
                                  ? Theme.of(context).colorScheme.error
                                  : null,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                    Text(
                      ledgerText(context, en: 'of ', ar: 'من ') + formatMinorAmount(budget.limitMinor, currencyCode: budget.currencyCode, decimalDigits: currencyScale),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: ratio,
                  color: isOver ? Theme.of(context).colorScheme.error : null,
                  minHeight: 8,
                  semanticsLabel: ledgerText(context, en: 'Overall budget used', ar: 'نسبة الميزانية المستخدمة'),
                  semanticsValue: '${_budgetPercent(progress.spentMinor, budget.limitMinor)}%',
                ),
                const SizedBox(height: 8),
                Text(
                  isOver
                      ? ledgerText(context, en: 'Over budget by ', ar: 'تجاوزت الميزانية بمقدار ') + formatMinorAmount(-progress.remainingMinor, currencyCode: budget.currencyCode, decimalDigits: currencyScale)
                      : formatMinorAmount(progress.remainingMinor, currencyCode: budget.currencyCode, decimalDigits: currencyScale) + ledgerText(context, en: ' remaining', ar: ' متبقية'),
                  style: TextStyle(
                    color: isOver ? Theme.of(context).colorScheme.error : null,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Divider(height: 24),
                Row(
                  children: [
                    Expanded(child: Text(ledgerText(context, en: 'Category limits', ar: 'حدود الفئات'))),
                    TextButton.icon(
                      onPressed: () => _manageAllocations(context, ref),
                      icon: const Icon(Icons.tune_rounded, size: 18),
                      label: Text(ledgerText(context, en: 'Manage', ar: 'إدارة')),
                    ),
                  ],
                ),
                StreamBuilder<List<BudgetAllocation>>(
                  stream: database.watchBudgetAllocations(budget.id),
                  builder: (context, allocationSnapshot) {
                    if (!allocationSnapshot.hasData ||
                        allocationSnapshot.data!.isEmpty) {
                      return Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          ledgerText(context, en: 'No category limits yet. You can add them to split this budget.', ar: 'لا توجد حدود للفئات بعد. يمكنك إضافتها لتقسيم هذه الميزانية.'),
                          style: const TextStyle(fontSize: 12),
                        ),
                      );
                    }
                    return Column(
                      children: allocationSnapshot.data!.map((allocation) {
                        final spent = progress.spentByCategory[
                              allocation.categoryName.toLowerCase()
                            ] ??
                            0;
                        final allocationRatio =
                            (spent / allocation.limitMinor).clamp(0.0, 1.0).toDouble();
                        final exceeded = spent > allocation.limitMinor;
                        return Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(child: Text(allocation.categoryName)),
                                  Text(
                                    '${formatMinorAmount(spent, currencyCode: budget.currencyCode, decimalDigits: currencyScale)} / ${formatMinorAmount(allocation.limitMinor, currencyCode: budget.currencyCode, decimalDigits: currencyScale)}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: exceeded
                                          ? Theme.of(context).colorScheme.error
                                          : null,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 5),
                              LinearProgressIndicator(
                                value: allocationRatio,
                                minHeight: 5,
                                color: exceeded
                                    ? Theme.of(context).colorScheme.error
                                    : null,
                                semanticsLabel: ledgerText(
                                  context,
                                  en: 'Budget used for ${allocation.categoryName}',
                                  ar: 'الميزانية المستخدمة لفئة ${allocation.categoryName}',
                                ),
                                semanticsValue: '${_budgetPercent(spent, allocation.limitMinor)}%',
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    );
                  },
                ),
              ],
            ),
          ),
        );
          },
        );
      },
    );
  }

  Future<void> _archiveBudget(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(context, en: 'Archive budget?', ar: 'هل تريد أرشفة الميزانية؟')),
        content: Text(ledgerText(context, en: 'The budget will be hidden from the active list. Its record and limits remain in local storage.', ar: 'ستُخفى الميزانية من القائمة النشطة، مع الاحتفاظ بسجلها وحدودها في التخزين المحلي.')),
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
    if (confirmed != true || !context.mounted) return;
    try {
      await ref.read(databaseProvider).archiveBudget(budget.id);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذرت أرشفة الميزانية. حاول مجدداً.'))),
        );
      }
    }
  }

  Future<void> _manageAllocations(BuildContext context, WidgetRef ref) async {
    final currency = await ref.read(databaseProvider).getCurrency(budget.currencyCode);
    final currencyScale = currency.minorUnitScale;
    final categoryController = TextEditingController();
    final amountController = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(ledgerText(context, en: 'Category limits · ${budget.name}', ar: 'حدود الفئات · ${budget.name}')),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                StreamBuilder<List<BudgetAllocation>>(
                  stream: ref
                      .read(databaseProvider)
                      .watchBudgetAllocations(budget.id),
                  builder: (context, snapshot) {
                    final allocations = snapshot.data ?? [];
                    if (allocations.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(ledgerText(context, en: 'No category limits added.', ar: 'لم تتم إضافة حدود للفئات.')),
                      );
                    }
                    return ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 180),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: allocations.length,
                        itemBuilder: (context, index) {
                          final allocation = allocations[index];
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(allocation.categoryName),
                            subtitle: Text(
                              formatMinorAmount(
                                allocation.limitMinor,
                                currencyCode: budget.currencyCode,
                          decimalDigits: currencyScale,
                              ),
                            ),
                            trailing: IconButton(
                              tooltip: ledgerText(context, en: 'Remove category limit', ar: 'إزالة حد الفئة'),
                              onPressed: () async {
                                try {
                                  await ref
                                      .read(databaseProvider)
                                      .removeBudgetAllocation(allocation.id);
                                } catch (error) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذر تنفيذ العملية. تحقق من البيانات وحاول مجدداً.'))),
                                    );
                                  }
                                }
                              },
                              icon: const Icon(Icons.close_rounded),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
                const Divider(),
                TextField(
                  controller: categoryController,
                  maxLength: 80,
                  decoration: InputDecoration(
                    labelText: ledgerText(context, en: 'Expense category', ar: 'فئة المصروف'),
                    hintText: ledgerText(context, en: 'For example: Food', ar: 'مثال: الطعام'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: amountController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: ledgerText(context, en: 'Category limit (${budget.currencyCode})', ar: 'حد الفئة (${budget.currencyCode})'),
                    helperText: ledgerText(context, en: 'Up to $currencyScale decimal places.', ar: 'حتى $currencyScale منازل عشرية.'),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () async {
                    final amount = parseAmountToMinor(amountController.text, decimalDigits: currencyScale);
                    if (amount == null || amount <= 0) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(ledgerText(context, en: 'Enter a valid positive limit.', ar: 'أدخل حداً موجباً وصالحاً.'))),
                      );
                      return;
                    }
                    try {
                      await ref.read(databaseProvider).addBudgetAllocation(
                            budgetId: budget.id,
                            categoryName: categoryController.text,
                            limitMinor: amount,
                          );
                      categoryController.clear();
                      amountController.clear();
                      setDialogState(() {});
                    } catch (error) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذرت إضافة الحد. تحقق من المبلغ وحاول مجدداً.'))),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.add),
                  label: Text(ledgerText(context, en: 'Add category limit', ar: 'إضافة حد للفئة')),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(ledgerText(context, en: 'Done', ar: 'تم')),
            ),
          ],
        ),
      ),
    );
    categoryController.dispose();
    amountController.dispose();
  }
}

Future<void> _showCreateBudgetDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final database = ref.read(databaseProvider);
  final currencies = await database.listCurrencies();
  if (currencies.isEmpty || !context.mounted) return;
  final nameController = TextEditingController();
  final limitController = TextEditingController(text: '0');
  final formKey = GlobalKey<FormState>();
  var periodType = 'monthly';
  var currencyCode = currencies.any((c) => c.code == 'USD')
      ? 'USD' : currencies.first.code;
  LedgerCurrency selectedCurrency() =>
      currencies.firstWhere((c) => c.code == currencyCode);

  final created = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(ledgerText(context, en: 'Create budget', ar: 'إنشاء ميزانية')),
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
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Budget name', ar: 'اسم الميزانية')),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? ledgerText(context, en: 'Budget name is required.', ar: 'اسم الميزانية مطلوب.') : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: currencyCode,
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Budget currency', ar: 'عملة الميزانية')),
                  items: currencies.map((c) => DropdownMenuItem(
                    value: c.code, child: Text('${c.code} · ${c.localizedName}'),
                  )).toList(),
                  onChanged: (value) {
                    if (value != null) setDialogState(() {
                      currencyCode = value;
                      limitController.text = selectedCurrency().minorUnitScale == 0
                          ? '0' : '0.${'0' * selectedCurrency().minorUnitScale}';
                    });
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: limitController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: ledgerText(context, en: 'Overall limit (${selectedCurrency().code})', ar: 'الحد الإجمالي (${selectedCurrency().code})'),
                    helperText: ledgerText(context, en: 'Precision: ${selectedCurrency().minorUnitScale} decimal places.', ar: 'دقة العملة: ${selectedCurrency().minorUnitScale} منازل عشرية.'),
                  ),
                  validator: (value) {
                    final amount = parseAmountToMinor(
                      value ?? '', decimalDigits: selectedCurrency().minorUnitScale,
                    );
                    return amount == null || amount <= 0
                        ? ledgerText(context, en: 'Enter a valid positive limit.', ar: 'أدخل حداً صالحاً أكبر من صفر.') : null;
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: periodType,
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Budget period', ar: 'فترة الميزانية')),
                  items: [
                    DropdownMenuItem(value: 'monthly', child: Text(ledgerText(context, en: 'Current month', ar: 'الشهر الحالي'))),
                    DropdownMenuItem(value: 'weekly', child: Text(ledgerText(context, en: 'Current week', ar: 'الأسبوع الحالي'))),
                  ],
                  onChanged: (value) {
                    if (value != null) setDialogState(() => periodType = value);
                  },
                ),
                const SizedBox(height: 10),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.info_outline),
                  title: Text(ledgerText(context, en: 'Category limits are optional', ar: 'حدود الفئات اختيارية')),
                  subtitle: Text(ledgerText(context, en: 'You can divide the overall budget into expense categories after creating it.', ar: 'يمكنك تقسيم الميزانية الإجمالية إلى فئات مصروفات بعد إنشائها.')),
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
    final today = DateTime.now();
    late final DateTime start;
    late final DateTime end;
    if (periodType == 'monthly') {
      start = DateTime(today.year, today.month, 1);
      end = DateTime(today.year, today.month + 1, 0);
    } else {
      start = DateTime(today.year, today.month, today.day - today.weekday + 1);
      end = start.add(const Duration(days: 6));
    }
    try {
      await database.createBudget(
        name: nameController.text,
        limitMinor: parseAmountToMinor(
          limitController.text, decimalDigits: selectedCurrency().minorUnitScale,
        )!,
        currencyCode: currencyCode,
        periodType: periodType,
        startAt: start,
        endAt: end,
      );
    } catch (error) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذر إنشاء الميزانية. تحقق من البيانات وحاول مجدداً.'))),
      );
    }
  }
  nameController.dispose();
  limitController.dispose();
}

String _formatDate(DateTime value) =>
    '${value.month.toString().padLeft(2, '0')}/${value.day.toString().padLeft(2, '0')}/${value.year}';

class _BudgetsEmptyState extends StatelessWidget {
  const _BudgetsEmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.savings_outlined,
              size: 56,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              ledgerText(context, en: 'Set your first budget', ar: 'أنشئ ميزانيتك الأولى'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(ledgerText(context, en: 'Create a weekly or monthly spending limit, then add category limits to keep spending on track.', ar: 'أنشئ حداً أسبوعياً أو شهرياً للإنفاق، ثم أضف حدوداً للفئات للمساعدة في ضبط المصروفات.'), textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
