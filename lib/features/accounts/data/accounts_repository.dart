import '../../../core/database/app_database.dart';

class AccountsRepository {
  const AccountsRepository(this._database);
  final AppDatabase _database;

  Stream<List<FinancialAccount>> watchAccounts() => _database.watchAccounts();

  Future<void> create({
    required String name,
    required String type,
    required String currencyCode,
    int openingBalanceMinor = 0,
  }) =>
      _database.createAccount(
        name: name,
        accountType: type,
        currencyCode: currencyCode,
        openingBalanceMinor: openingBalanceMinor,
      );

  Future<void> rename({
    required String accountId,
    required String name,
  }) =>
      _database.renameAccount(accountId: accountId, name: name);

  Future<int> balanceOf(String accountId) =>
      _database.calculateAccountBalance(accountId);

  Future<void> archive(String accountId) =>
      _database.archiveAccount(accountId);
}
