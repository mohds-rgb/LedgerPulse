import 'package:drift/drift.dart';

@DataClassName('TransactionRevision')
class TransactionRevisions extends Table {
  TextColumn get id => text().withLength(min: 1, max: 36)();
  TextColumn get transactionId => text().withLength(min: 1, max: 36)();
  IntColumn get changedAt => integer()();
  IntColumn get previousAmountMinor => integer()();
  TextColumn get previousCategory => text().withLength(min: 1, max: 80)();
  TextColumn get previousNote => text().nullable()();
  TextColumn get reason => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
