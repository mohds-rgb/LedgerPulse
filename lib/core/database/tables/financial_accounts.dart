import 'package:drift/drift.dart';

@DataClassName('FinancialAccount')
class FinancialAccounts extends Table {
  TextColumn get id => text().withLength(min: 1, max: 36)();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  TextColumn get accountType => text().withLength(min: 1, max: 24)();
  TextColumn get currencyCode => text().withLength(min: 3, max: 3)();
  IntColumn get openingBalanceMinor => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}
