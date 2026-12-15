import 'package:drift/drift.dart';

@DataClassName('ManualExchangeRate')
class ExchangeRates extends Table {
  TextColumn get id => text().withLength(min: 36, max: 36)();
  TextColumn get baseCurrencyCode => text().withLength(min: 3, max: 3)();
  TextColumn get quoteCurrencyCode => text().withLength(min: 3, max: 3)();
  IntColumn get numerator => integer()();
  IntColumn get denominator => integer()();
  TextColumn get source => text().withLength(min: 1, max: 120)();
  IntColumn get effectiveAt => integer()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}
