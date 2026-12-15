import 'package:drift/drift.dart';

@DataClassName('BudgetAllocation')
class BudgetAllocations extends Table {
  TextColumn get id => text().withLength(min: 1, max: 36)();
  TextColumn get budgetId => text().withLength(min: 1, max: 36)();
  TextColumn get categoryName => text().withLength(min: 1, max: 80)();
  IntColumn get limitMinor => integer()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}
