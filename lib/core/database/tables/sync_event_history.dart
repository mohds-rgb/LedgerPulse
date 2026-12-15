import 'package:drift/drift.dart';

@DataClassName('SyncEventHistoryEntry')
class SyncEventHistory extends Table {
  TextColumn get id => text().withLength(min: 36, max: 36)();
  TextColumn get deviceId => text().withLength(min: 36, max: 36)();
  TextColumn get entityType => text().withLength(min: 1, max: 40)();
  TextColumn get entityId => text().withLength(min: 1, max: 80)();
  TextColumn get baseEventIdsJson => text().nullable()();
  TextColumn get operation => text().withLength(min: 1, max: 16)();
  IntColumn get clientCreatedAt => integer()();
  IntColumn get serverCreatedAtSeconds => integer()();
  IntColumn get serverCreatedAtNanoseconds => integer()();

  @override
  Set<Column> get primaryKey => {id};
}
