import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/features/analytics/domain/financial_insights.dart';

void main() {
  const calculator = FinancialInsightsCalculator();
  final now = DateTime(2026, 12, 15);

  InsightTransaction entry({
    String id = 'entry-1',
    String type = 'expense',
    int amount = 1000,
    String currency = 'USD',
    String category = 'Food',
    String necessity = 'essential',
    DateTime? date,
    String? accountId = 'cash',
    bool deleted = false,
  }) =>
      InsightTransaction(
        id: id,
        type: type,
        amountMinor: amount,
        currencyCode: currency,
        category: category,
        necessityType: necessity,
        occurredAt: date ?? now,
        accountId: accountId,
        isDeleted: deleted,
      );

  InsightAccount account({
    String id = 'cash',
    String currency = 'USD',
    int opening = 10000,
    bool archived = false,
  }) =>
      InsightAccount(
        id: id,
        currencyCode: currency,
        openingBalanceMinor: opening,
        isArchived: archived,
      );

  test('builds monthly flows and current-month category totals', () {
    final result = calculator.calculate(
      now: now,
      accounts: [account()],
      transactions: [
        entry(id: 'income', type: 'income', amount: 5000),
        entry(id: 'food-a', amount: 1200, category: 'Food'),
        entry(id: 'transport', amount: 300, category: 'Transport'),
        entry(
          id: 'old',
          amount: 900,
          date: DateTime(2026, 11, 10),
          category: 'Food',
        ),
      ],
    ).single;

    expect(result.monthlyFlows, hasLength(6));
    expect(result.currentMonthIncomeMinor, 5000);
    expect(result.currentMonthExpenseMinor, 1500);
    expect(result.currentMonthCategories.first.category, 'Food');
    expect(result.currentMonthCategories.first.amountMinor, 1200);
    expect(result.monthlyFlows.last.netMinor, 3500);
  });

  test('calculates balances from opening balance and ledger movements', () {
    final result = calculator.calculate(
      now: now,
      accounts: [account(opening: 20000)],
      transactions: [
        entry(type: 'income', amount: 5000),
        entry(type: 'expense', amount: 3000),
        entry(type: 'transfer_in', amount: 1000),
        entry(type: 'transfer_out', amount: 500),
        entry(id: 'deleted', amount: 9000, deleted: true),
      ],
    ).single;

    expect(result.availableBalanceMinor, 22500);
  });

  test('does not combine balances across currencies', () {
    final results = calculator.calculate(
      now: now,
      accounts: [
        account(id: 'usd', currency: 'USD', opening: 10000),
        account(id: 'eur', currency: 'EUR', opening: 20000),
      ],
      transactions: [
        entry(id: 'usd-expense', currency: 'USD', amount: 1000, accountId: 'usd'),
        entry(id: 'eur-expense', currency: 'EUR', amount: 2000, accountId: 'eur'),
      ],
    );

    expect(results.map((item) => item.currencyCode), ['EUR', 'USD']);
    expect(results.first.availableBalanceMinor, 18000);
    expect(results.last.availableBalanceMinor, 9000);
  });

  test('excludes archived accounts from available balance', () {
    final result = calculator.calculate(
      now: now,
      accounts: [
        account(opening: 10000),
        account(id: 'archived', opening: 90000, archived: true),
      ],
      transactions: [
        entry(id: 'archived-expense', amount: 5000, accountId: 'archived'),
      ],
    ).single;

    expect(result.availableBalanceMinor, 10000);
  });

  test('survival runway responds only to discretionary reduction', () {
    final result = calculator.calculate(
      now: now,
      accounts: [account(opening: 135000)],
      transactions: [
        entry(id: 'essential-oct', amount: 10000, date: DateTime(2026, 10, 10)),
        entry(id: 'essential-nov', amount: 10000, date: DateTime(2026, 11, 10)),
        entry(id: 'essential-dec', amount: 10000, date: DateTime(2026, 12, 10)),
        entry(id: 'optional-oct', amount: 5000, necessity: 'discretionary', date: DateTime(2026, 10, 12)),
        entry(id: 'optional-nov', amount: 5000, necessity: 'discretionary', date: DateTime(2026, 11, 12)),
        entry(id: 'optional-dec', amount: 5000, necessity: 'discretionary', date: DateTime(2026, 12, 12)),
      ],
    ).single;

    expect(result.averageEssentialMonthlyMinor, 10000);
    expect(result.averageDiscretionaryMonthlyMinor, 5000);
    expect(result.runwayMonths(discretionaryReductionPercent: 0), 6);
    expect(result.runwayMonths(discretionaryReductionPercent: 100), 9);
    expect(result.essentialOnlyRunwayMonths, 9);
  });

  test('returns zero runway for non-positive available balance', () {
    final result = calculator.calculate(
      now: now,
      accounts: [account(opening: 0)],
      transactions: [
        entry(id: 'essential-a', amount: 5000, date: DateTime(2026, 10, 10)),
        entry(id: 'essential-b', amount: 5000, date: DateTime(2026, 11, 10)),
        entry(id: 'essential-c', amount: 5000, date: DateTime(2026, 12, 10)),
      ],
    ).single;

    expect(result.essentialOnlyRunwayMonths, 0);
    expect(result.resilienceLevel, 'critical');
  });

  test('rejects invalid lookback and reduction values', () {
    expect(
      () => calculator.calculate(now: now, accounts: [], transactions: [], lookbackMonths: 0),
      throwsArgumentError,
    );
    final result = calculator.calculate(now: now, accounts: [account()], transactions: []).single;
    expect(() => result.runwayMonths(discretionaryReductionPercent: 101), throwsArgumentError);
  });
}
