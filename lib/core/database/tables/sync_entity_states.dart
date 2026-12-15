import 'package:drift/drift.dart';

@DataClassName('SyncEntityState')
class SyncEntityStates extends Table {
  TextColumn get entityType => text().withLength(min: 1, max: 40)();
  TextColumn get entityId => text().withLength(min: 1, max: 80)();
  TextColumn get payloadJson => text()();
  TextColumn get sourceEventId => text().withLength(min: 36, max: 36)();
  IntColumn get serverCreatedAtSeconds => integer().nullable()();
  IntColumn get serverCreatedAtNanoseconds => integer().nullable()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {entityType, entityId};
}
