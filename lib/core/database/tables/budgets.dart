import 'package:drift/drift.dart';

@DataClassName('SpendingBudget')
class Budgets extends Table {
  TextColumn get id => text().withLength(min: 1, max: 36)();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  IntColumn get limitMinor => integer()();
  TextColumn get currencyCode => text().withLength(min: 3, max: 3)();
  TextColumn get periodType => text().withLength(min: 1, max: 16)();
  IntColumn get startAt => integer()();
  IntColumn get endAt => integer()();
  IntColumn get createdAt => integer()();
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}
