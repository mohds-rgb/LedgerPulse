import 'package:drift/drift.dart';

@DataClassName('SyncOutboxEvent')
class SyncOutbox extends Table {
  TextColumn get id => text().withLength(min: 36, max: 36)();
  TextColumn get entityType => text().withLength(min: 1, max: 40)();
  TextColumn get entityId => text().withLength(min: 1, max: 80)();
  TextColumn get operation => text().withLength(min: 1, max: 16)();
  TextColumn get baseEventIdsJson => text().nullable()();
  TextColumn get payloadJson => text()();
  IntColumn get createdAt => integer()();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
