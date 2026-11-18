import 'package:drift/drift.dart';

/// Tracks delta synchronization progress and cursors per collection.
@DataClassName('SyncCheckpointEntry')
class SyncCheckpointsTable extends Table {
  @override
  String get tableName => 'sync_checkpoints';

  TextColumn get collectionName => text()();
  TextColumn get lastCursor => text().nullable()();
  DateTimeColumn get lastSyncAt => dateTime()();

  @override
  Set<Column> get primaryKey => {collectionName};
}
