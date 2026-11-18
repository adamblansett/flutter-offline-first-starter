import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/database/tables/sync_checkpoints_table.dart';

part 'sync_checkpoint_dao.g.dart';

@DriftAccessor(tables: [SyncCheckpointsTable])
class SyncCheckpointDao extends DatabaseAccessor<AppDatabase>
    with _$SyncCheckpointDaoMixin {
  SyncCheckpointDao(super.db);

  /// Retrieves the current checkpoint for a collection, if any.
  Future<SyncCheckpointEntry?> getCheckpoint(String collectionName) {
    return (select(
      syncCheckpointsTable,
    )..where((c) => c.collectionName.equals(collectionName))).getSingleOrNull();
  }

  /// Saves or updates the checkpoint cursor and timestamp for a collection.
  Future<void> saveCheckpoint(
    String collectionName, {
    String? cursor,
    required DateTime lastSyncAt,
  }) {
    return into(syncCheckpointsTable).insertOnConflictUpdate(
      SyncCheckpointsTableCompanion.insert(
        collectionName: collectionName,
        lastCursor: Value(cursor),
        lastSyncAt: lastSyncAt,
      ),
    );
  }

  /// Watches the checkpoint entry for reactive UI status widgets.
  Stream<SyncCheckpointEntry?> watchCheckpoint(String collectionName) {
    return (select(syncCheckpointsTable)
          ..where((c) => c.collectionName.equals(collectionName)))
        .watchSingleOrNull();
  }

  /// Resets a checkpoint, forcing a full sync on the next pass.
  Future<int> resetCheckpoint(String collectionName) {
    return (delete(
      syncCheckpointsTable,
    )..where((c) => c.collectionName.equals(collectionName))).go();
  }
}
