import 'package:drift/drift.dart';

@DataClassName('LedgerCurrency')
class Currencies extends Table {
  TextColumn get code => text().withLength(min: 3, max: 3)();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  TextColumn get localizedName => text().withLength(min: 1, max: 80)();
  TextColumn get symbol => text().withLength(min: 1, max: 12)();
  IntColumn get minorUnitScale => integer()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get displayOrder => integer().withDefault(const Constant(100))();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {code};
}
