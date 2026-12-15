import '../../../core/database/app_database.dart';

class TransactionsRepository {
  const TransactionsRepository(this._database);
  final AppDatabase _database;

  Stream<List<LedgerTransaction>> watchRecent() =>
      _database.watchRecentTransactions();

  Future<void> addEntry({
    required String accountId,
    required String type,
    required int amountMinor,
    required String currencyCode,
    required String category,
    required String necessityType,
    String? note,
    DateTime? occurredAt,
  }) =>
      _database.addFinancialEntry(
        accountId: accountId,
        type: type,
        amountMinor: amountMinor,
        currencyCode: currencyCode,
        category: category,
        necessityType: necessityType,
        note: note,
        occurredAt: occurredAt,
      );

  Future<void> revise({
    required String transactionId,
    required int amountMinor,
    required String category,
    String? note,
    String? reason,
  }) =>
      _database.reviseTransaction(
        transactionId: transactionId,
        newAmountMinor: amountMinor,
        newCategory: category,
        newNote: note,
        reason: reason,
      );

  Future<void> delete(String transactionId) =>
      _database.softDeleteTransaction(transactionId);

  Future<void> transfer({
    required String fromAccountId,
    required String toAccountId,
    required int amountMinor,
    required String note,
    String? exchangeRateId,
  }) =>
      _database.transfer(
        fromAccountId: fromAccountId,
        toAccountId: toAccountId,
        amountMinor: amountMinor,
        note: note,
        exchangeRateId: exchangeRateId,
      );
}
