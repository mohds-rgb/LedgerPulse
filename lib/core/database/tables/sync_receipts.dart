import 'package:drift/drift.dart';

@DataClassName('SyncReceipt')
class SyncReceipts extends Table {
  TextColumn get id => text().withLength(min: 36, max: 36)();
  IntColumn get acknowledgedAt => integer()();
  TextColumn get deviceId => text().withLength(min: 36, max: 36)();

  @override
  Set<Column> get primaryKey => {id};
}
