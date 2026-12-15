import 'package:drift/drift.dart';

@DataClassName('SyncConflict')
class SyncConflicts extends Table {
  TextColumn get id => text().withLength(min: 36, max: 36)();
  TextColumn get deviceId => text().withLength(min: 36, max: 36)();
  TextColumn get entityType => text().withLength(min: 1, max: 40)();
  TextColumn get entityId => text().withLength(min: 1, max: 80)();
  TextColumn get localPayloadJson => text().nullable()();
  TextColumn get remoteEventJson => text()();
  IntColumn get remoteCreatedAt => integer()();
  IntColumn get detectedAt => integer()();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  TextColumn get resolution => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
