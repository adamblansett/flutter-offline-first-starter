import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Database Schema Evolution & Migrations', () {
    test('AppDatabase initializes schemaVersion 2 with checkpoints and dependency support', () async {
      final db = AppDatabase.inMemory();

      expect(db.schemaVersion, 2);

      // Verify sync_checkpoints table is functional
      final now = DateTime.now().toUtc();
      await db.syncCheckpointDao.saveCheckpoint(
        'test_collection',
        cursor: 'cursor_123',
        lastSyncAt: now,
      );

      final cp = await db.syncCheckpointDao.getCheckpoint('test_collection');
      expect(cp?.collectionName, 'test_collection');
      expect(cp?.lastCursor, 'cursor_123');

      // Verify dependsOnOperationId column is functional on sync_operations table
      await db.syncQueueDao.enqueue(
        SyncOperationsTableCompanion.insert(
          id: 'test-dep-op',
          entityType: 'task',
          entityId: 't-1',
          operationType: 'create',
          payload: '{}',
          createdAt: now,
          updatedAt: now,
          idempotencyKey: 'idemp-test',
          dependsOnOperationId: const Value('parent-id-xyz'),
        ),
      );

      final op =
          (await db.syncQueueDao.select(db.syncOperationsTable).get()).first;
      expect(op.dependsOnOperationId, 'parent-id-xyz');

      await db.close();
    });
  });
}
