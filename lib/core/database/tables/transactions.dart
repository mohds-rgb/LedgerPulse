import 'package:drift/drift.dart';

@DataClassName('LedgerTransaction')
class Transactions extends Table {
  TextColumn get id => text().withLength(min: 36, max: 36)();
  TextColumn get type => text().withLength(min: 1, max: 20)();
  IntColumn get amountMinor => integer()();
  TextColumn get currencyCode => text().withLength(min: 3, max: 3)();
  TextColumn get category => text().withLength(min: 1, max: 80)();
  TextColumn get necessityType => text().withLength(min: 1, max: 20)();
  TextColumn get note => text().nullable()();
  IntColumn get occurredAt => integer()();
  IntColumn get createdAt => integer()();
  TextColumn get accountId => text().nullable()();
  TextColumn get transferId => text().nullable()();
  IntColumn get updatedAt => integer().nullable()();
  TextColumn get syncStatus =>
      text().withDefault(const Constant('local_only'))();
  BoolColumn get isDeleted =>
      boolean().withDefault(const Constant(false))();
  TextColumn get exchangeRateId => text().nullable()();
  IntColumn get exchangeRateNumerator => integer().nullable()();
  IntColumn get exchangeRateDenominator => integer().nullable()();
  TextColumn get exchangeRateSource => text().nullable()();
  IntColumn get exchangeRateEffectiveAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
