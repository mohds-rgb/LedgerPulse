import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/money/money_format.dart';
import '../../../core/money/money_parser.dart';
import '../../../core/providers/database_provider.dart';

class BudgetsScreen extends ConsumerWidget {
  const BudgetsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final database = ref.watch(databaseProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Budgets')),
      body: StreamBuilder<List<SpendingBudget>>(
        stream: database.watchBudgets(),
        builder: (context, budgetSnapshot) {
          if (budgetSnapshot.hasError) {
            return const Center(child: Text('Could not load budgets.'));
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
        label: const Text('New budget'),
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
              subtitle: const Text('Could not calculate budget progress.'),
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
                      onSelected: (action) {
                        if (action == 'archive') _archiveBudget(context, ref);
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: 'archive',
                          child: ListTile(
                            dense: true,
                            leading: Icon(Icons.archive_outlined),
                            title: Text('Archive budget'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Text(
                  '${budget.periodType == 'monthly' ? 'Monthly' : 'Weekly'} · '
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
                      'of ${formatMinorAmount(budget.limitMinor, currencyCode: budget.currencyCode, decimalDigits: currencyScale)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: ratio,
                  color: isOver ? Theme.of(context).colorScheme.error : null,
                  minHeight: 8,
                ),
                const SizedBox(height: 8),
                Text(
                  isOver
                      ? 'Over budget by ${formatMinorAmount(-progress.remainingMinor, currencyCode: budget.currencyCode, decimalDigits: currencyScale)}'
                      : '${formatMinorAmount(progress.remainingMinor, currencyCode: budget.currencyCode, decimalDigits: currencyScale)} remaining',
                  style: TextStyle(
                    color: isOver ? Theme.of(context).colorScheme.error : null,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Divider(height: 24),
                Row(
                  children: [
                    const Expanded(child: Text('Category limits')),
                    TextButton.icon(
                      onPressed: () => _manageAllocations(context, ref),
                      icon: const Icon(Icons.tune_rounded, size: 18),
                      label: const Text('Manage'),
                    ),
                  ],
                ),
                StreamBuilder<List<BudgetAllocation>>(
                  stream: database.watchBudgetAllocations(budget.id),
                  builder: (context, allocationSnapshot) {
                    if (!allocationSnapshot.hasData ||
                        allocationSnapshot.data!.isEmpty) {
                      return const Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          'No category limits yet. You can add them to split this budget.',
                          style: TextStyle(fontSize: 12),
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
        title: const Text('Archive budget?'),
        content: const Text(
          'The budget will be hidden from the active list. Its record and limits remain in local storage.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Archive'),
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
          SnackBar(content: Text('Could not archive budget: $error')),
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
          title: Text('Category limits · ${budget.name}'),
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
                      return const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: Text('No category limits added.'),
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
                              tooltip: 'Remove category limit',
                              onPressed: () async {
                                try {
                                  await ref
                                      .read(databaseProvider)
                                      .removeBudgetAllocation(allocation.id);
                                } catch (error) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('$error')),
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
                  decoration: const InputDecoration(
                    labelText: 'Expense category',
                    hintText: 'For example: Food',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: amountController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Category limit (${budget.currencyCode})',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () async {
                    final amount = parseAmountToMinor(amountController.text, decimalDigits: currencyScale);
                    if (amount == null || amount <= 0) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Enter a valid positive limit.')),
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
                          SnackBar(content: Text('Could not add limit: $error')),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Add category limit'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Done'),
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
        title: const Text('Create budget'),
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
                  decoration: const InputDecoration(labelText: 'Budget name'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Budget name is required.' : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: currencyCode,
                  decoration: const InputDecoration(labelText: 'Budget currency'),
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
                    labelText: 'Overall limit (${selectedCurrency().code})',
                    helperText: 'Precision: ${selectedCurrency().minorUnitScale} decimal places.',
                  ),
                  validator: (value) {
                    final amount = parseAmountToMinor(
                      value ?? '', decimalDigits: selectedCurrency().minorUnitScale,
                    );
                    return amount == null || amount <= 0
                        ? 'Enter a valid positive limit.' : null;
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: periodType,
                  decoration: const InputDecoration(labelText: 'Budget period'),
                  items: const [
                    DropdownMenuItem(value: 'monthly', child: Text('Current month')),
                    DropdownMenuItem(value: 'weekly', child: Text('Current week')),
                  ],
                  onChanged: (value) {
                    if (value != null) setDialogState(() => periodType = value);
                  },
                ),
                const SizedBox(height: 10),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.info_outline),
                  title: Text('Category limits are optional'),
                  subtitle: Text('You can divide the overall budget into expense categories after creating it.'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel')),
          FilledButton(onPressed: () {
            if (formKey.currentState!.validate()) Navigator.pop(dialogContext, true);
          }, child: const Text('Create')),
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
        SnackBar(content: Text('Could not create budget: $error')),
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
              'Set your first budget',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Create a weekly or monthly spending limit, then add category limits to keep spending on track.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}


## Phase 3 — v38

Cross-currency transfers now use explicitly selected manual rational rates. Both linked ledger rows preserve the immutable rate snapshot and the destination amount is calculated using integer arithmetic and currency-specific precision. Currency/rate metadata synchronization remains a subsequent batch.
