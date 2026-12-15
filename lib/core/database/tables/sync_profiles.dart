import 'package:drift/drift.dart';

@DataClassName('SyncProfile')
class SyncProfiles extends Table {
  TextColumn get id => text().withLength(min: 1, max: 16)();
  TextColumn get deviceId => text().withLength(min: 36, max: 36)();
  TextColumn get ownerUid => text().nullable()();
  IntColumn get linkedAt => integer().nullable()();
  IntColumn get lastSyncedAt => integer().nullable()();
  IntColumn get remoteCursorSeconds => integer().nullable()();
  IntColumn get remoteCursorNanoseconds => integer().nullable()();
  TextColumn get remoteCursorEventId => text().nullable()();
  BoolColumn get remoteBootstrapCompleted =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get initialSnapshotQueued =>
      boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}
