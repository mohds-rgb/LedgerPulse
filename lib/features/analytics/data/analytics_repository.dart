import '../../../core/database/app_database.dart';
import '../domain/financial_insights.dart';

class AnalyticsRepository {
  const AnalyticsRepository(this._database);

  final AppDatabase _database;

  Future<List<CurrencyInsights>> load({DateTime? now}) async {
    final transactionRows = await _database.select(_database.transactions).get();
    final accountRows = await (_database.select(_database.financialAccounts)
          ..where((row) => row.isArchived.equals(false)))
        .get();

    final transactions = transactionRows.map((row) => InsightTransaction(
          id: row.id,
          type: row.type,
          amountMinor: row.amountMinor,
          currencyCode: row.currencyCode,
          category: row.category,
          necessityType: row.necessityType,
          occurredAt: DateTime.fromMillisecondsSinceEpoch(row.occurredAt),
          accountId: row.accountId,
          isDeleted: row.isDeleted,
        )).toList(growable: false);

    final accounts = accountRows.map((row) => InsightAccount(
          id: row.id,
          currencyCode: row.currencyCode,
          openingBalanceMinor: row.openingBalanceMinor,
          isArchived: row.isArchived,
        )).toList(growable: false);

    return const FinancialInsightsCalculator().calculate(
      transactions: transactions,
      accounts: accounts,
      now: now ?? DateTime.now(),
    );
  }
}
