class InsightTransaction {
  const InsightTransaction({
    required this.id, required this.type, required this.amountMinor,
    required this.currencyCode, required this.category,
    required this.necessityType, required this.occurredAt,
    required this.accountId, required this.isDeleted,
  });
  final String id;
  final String type;
  final int amountMinor;
  final String currencyCode;
  final String category;
  final String necessityType;
  final DateTime occurredAt;
  final String? accountId;
  final bool isDeleted;
}

class InsightAccount {
  const InsightAccount({
    required this.id, required this.currencyCode,
    required this.openingBalanceMinor, required this.isArchived,
  });
  final String id;
  final String currencyCode;
  final int openingBalanceMinor;
  final bool isArchived;
}

class MonthlyCashFlow {
  const MonthlyCashFlow({
    required this.month, required this.incomeMinor, required this.expenseMinor,
  });
  final DateTime month;
  final int incomeMinor;
  final int expenseMinor;
  int get netMinor => incomeMinor - expenseMinor;
}

class CategorySpend {
  const CategorySpend({required this.category, required this.amountMinor});
  final String category;
  final int amountMinor;
}

class CurrencyInsights {
  const CurrencyInsights({
    required this.currencyCode, required this.availableBalanceMinor,
    required this.monthlyFlows, required this.currentMonthIncomeMinor,
    required this.currentMonthExpenseMinor,
    required this.averageEssentialMonthlyMinor,
    required this.averageDiscretionaryMonthlyMinor,
    required this.currentMonthCategories, required this.lookbackMonths,
  });
  final String currencyCode;
  final int availableBalanceMinor;
  final List<MonthlyCashFlow> monthlyFlows;
  final int currentMonthIncomeMinor;
  final int currentMonthExpenseMinor;
  final int averageEssentialMonthlyMinor;
  final int averageDiscretionaryMonthlyMinor;
  final List<CategorySpend> currentMonthCategories;
  final int lookbackMonths;

  int get averageTotalMonthlySpendMinor =>
      averageEssentialMonthlyMinor + averageDiscretionaryMonthlyMinor;

  double? get essentialOnlyRunwayMonths {
    if (averageEssentialMonthlyMinor <= 0) return null;
    if (availableBalanceMinor <= 0) return 0;
    return availableBalanceMinor / averageEssentialMonthlyMinor;
  }

  double? runwayMonths({required int discretionaryReductionPercent}) {
    if (discretionaryReductionPercent < 0 ||
        discretionaryReductionPercent > 100) {
      throw ArgumentError.value(discretionaryReductionPercent,
          'discretionaryReductionPercent');
    }
    final remainingDiscretionary =
        (BigInt.from(averageDiscretionaryMonthlyMinor) *
                BigInt.from(100 - discretionaryReductionPercent) ~/
            BigInt.from(100))
            .toInt();
    final projectedMonthlySpend =
        averageEssentialMonthlyMinor + remainingDiscretionary;
    if (projectedMonthlySpend <= 0) return null;
    if (availableBalanceMinor <= 0) return 0;
    return availableBalanceMinor / projectedMonthlySpend;
  }

  String get resilienceLevel {
    final runway = essentialOnlyRunwayMonths;
    if (runway == null) return 'insufficient_history';
    if (runway < 1) return 'critical';
    if (runway < 3) return 'caution';
    return 'stable';
  }
}

class FinancialInsightsCalculator {
  const FinancialInsightsCalculator();
  static const defaultLookbackMonths = 6;
  static const survivalLookbackMonths = 3;

  List<CurrencyInsights> calculate({
    required List<InsightTransaction> transactions,
    required List<InsightAccount> accounts,
    required DateTime now,
    int lookbackMonths = defaultLookbackMonths,
  }) {
    if (lookbackMonths < 1 || lookbackMonths > 24) {
      throw ArgumentError.value(lookbackMonths, 'lookbackMonths');
    }
    final activeAccounts = accounts.where((account) => !account.isArchived);
    final currencies = <String>{
      ...activeAccounts.map((account) => account.currencyCode),
      ...transactions.where((entry) => !entry.isDeleted)
          .map((entry) => entry.currencyCode),
    }.toList()..sort();

    final monthStart = DateTime(now.year, now.month - lookbackMonths + 1);
    final survivalStart =
        DateTime(now.year, now.month - survivalLookbackMonths + 1);
    final currentMonthStart = DateTime(now.year, now.month);
    final nextMonthStart = DateTime(now.year, now.month + 1);

    return currencies.map((currency) {
      final currencyEntries = transactions.where((entry) =>
          !entry.isDeleted && entry.currencyCode == currency).toList();
      final monthly = <String, ({int income, int expense})>{};
      for (var offset = 0; offset < lookbackMonths; offset++) {
        final month = DateTime(now.year, now.month - lookbackMonths + 1 + offset);
        monthly[_monthKey(month)] = (income: 0, expense: 0);
      }

      var currentIncome = 0;
      var currentExpense = 0;
      var essentialTotal = 0;
      var discretionaryTotal = 0;
      final categories = <String, int>{};

      for (final entry in currencyEntries) {
        final date = entry.occurredAt;
        if (date.isBefore(monthStart) || !date.isBefore(nextMonthStart)) {
          continue;
        }
        final bucket = monthly[_monthKey(DateTime(date.year, date.month))];
        if (bucket == null) continue;
        if (entry.type == 'income') {
          monthly[_monthKey(DateTime(date.year, date.month))] =
              (income: bucket.income + entry.amountMinor,
               expense: bucket.expense);
          if (!date.isBefore(currentMonthStart)) currentIncome += entry.amountMinor;
        } else if (entry.type == 'expense') {
          monthly[_monthKey(DateTime(date.year, date.month))] =
              (income: bucket.income,
               expense: bucket.expense + entry.amountMinor);
          if (!date.isBefore(currentMonthStart)) {
            currentExpense += entry.amountMinor;
            final category = entry.category.trim().isEmpty
                ? 'Uncategorized' : entry.category.trim();
            categories.update(category, (value) => value + entry.amountMinor,
                ifAbsent: () => entry.amountMinor);
          }
          if (!date.isBefore(survivalStart)) {
            if (entry.necessityType == 'essential') {
              essentialTotal += entry.amountMinor;
            } else if (entry.necessityType == 'discretionary') {
              discretionaryTotal += entry.amountMinor;
            }
          }
        }
      }

      var balance = 0;
      final accountIds = activeAccounts
          .where((account) => account.currencyCode == currency)
          .map((account) => account.id).toSet();
      for (final account in activeAccounts.where(
          (account) => account.currencyCode == currency)) {
        balance += account.openingBalanceMinor;
      }
      for (final entry in transactions) {
        if (entry.isDeleted || entry.currencyCode != currency ||
            entry.accountId == null || !accountIds.contains(entry.accountId)) {
          continue;
        }
        switch (entry.type) {
          case 'income':
          case 'transfer_in':
            balance += entry.amountMinor;
            break;
          case 'expense':
          case 'transfer_out':
            balance -= entry.amountMinor;
            break;
        }
      }

      final flows = monthly.entries.map((entry) {
        final parts = entry.key.split('-');
        return MonthlyCashFlow(
          month: DateTime(int.parse(parts[0]), int.parse(parts[1])),
          incomeMinor: entry.value.income,
          expenseMinor: entry.value.expense,
        );
      }).toList()..sort((a, b) => a.month.compareTo(b.month));
      final categoriesList = categories.entries.map((entry) =>
          CategorySpend(category: entry.key, amountMinor: entry.value)).toList()
        ..sort((a, b) => b.amountMinor.compareTo(a.amountMinor));

      return CurrencyInsights(
        currencyCode: currency,
        availableBalanceMinor: balance,
        monthlyFlows: flows,
        currentMonthIncomeMinor: currentIncome,
        currentMonthExpenseMinor: currentExpense,
        averageEssentialMonthlyMinor: essentialTotal ~/ survivalLookbackMonths,
        averageDiscretionaryMonthlyMinor:
            discretionaryTotal ~/ survivalLookbackMonths,
        currentMonthCategories: categoriesList,
        lookbackMonths: lookbackMonths,
      );
    }).toList(growable: false);
  }

  String _monthKey(DateTime month) =>
      '\${month.year.toString().padLeft(4, '0')}-\${month.month.toString().padLeft(2, '0')}';
}
