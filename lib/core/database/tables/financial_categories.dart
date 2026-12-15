import 'package:drift/drift.dart';

@DataClassName('FinancialCategory')
class FinancialCategories extends Table {
  TextColumn get id => text().withLength(min: 1, max: 36)();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  TextColumn get kind => text().withLength(min: 1, max: 16)(); // income / expense
  TextColumn get necessityType => text().withLength(min: 1, max: 20)();
  BoolColumn get isSystem => boolean().withDefault(const Constant(false))();
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}
