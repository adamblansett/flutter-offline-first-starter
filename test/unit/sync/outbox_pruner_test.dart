import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/sync/application/outbox_pruner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OutboxPruner (Housekeeping & Compaction)', () {
    late AppDatabase db;
    late TestClock clock;
    late OutboxPruner pruner;

    setUp(() {
      db = AppDatabase.inMemory();
      clock = TestClock(initialTime: DateTime.utc(2026, 1, 15, 12, 0, 0));
      pruner = OutboxPruner(db: db, clock: clock);
    });

    tearDown(() async {
      await db.close();
    });

    test('prunes completed operations and resolved conflicts older than retention period', () async {
      final oldDate = DateTime.utc(2026, 1, 1, 12, 0, 0); // 14 days ago
      final recentDate = DateTime.utc(2026, 1, 14, 12, 0, 0); // 1 day ago

      // 1. Old completed operation (should be pruned)
      await db.syncQueueDao.enqueue(
        SyncOperationsTableCompanion.insert(
          id: 'op-old-completed',
          entityType: 'task',
          entityId: 't-1',
          operationType: 'create',
          payload: '{}',
          status: const Value('completed'),
          createdAt: oldDate,
          updatedAt: oldDate,
          idempotencyKey: 'idemp-1',
        ),
      );

      // 2. Recent completed operation (should be kept)
      await db.syncQueueDao.enqueue(
        SyncOperationsTableCompanion.insert(
          id: 'op-recent-completed',
          entityType: 'task',
          entityId: 't-2',
          operationType: 'create',
          payload: '{}',
          status: const Value('completed'),
          createdAt: recentDate,
          updatedAt: recentDate,
          idempotencyKey: 'idemp-2',
        ),
      );

      // 3. Old resolved conflict (should be pruned)
      await db.conflictDao.insertConflict(
        ConflictsTableCompanion.insert(
          id: 'conf-old',
          taskId: 't-1',
          operationId: 'op-old-completed',
          localTitle: 'Local',
          localIsCompleted: false,
          localRevision: 1,
          serverTitle: 'Server',
          serverIsCompleted: true,
          serverRevision: 2,
          detectedAt: oldDate,
          isResolved: const Value(true),
        ),
      );

      final report = await pruner.prune(
        retentionPeriod: const Duration(days: 7),
        executeVacuum: true,
      );

      expect(report.prunedOperationsCount, 1);
      expect(report.prunedConflictsCount, 1);
      expect(report.vacuumExecuted, isTrue);

      // Verify the recent completed operation is preserved
      final remainingOps = await db.syncQueueDao
          .select(db.syncOperationsTable)
          .get();
      expect(remainingOps.length, 1);
      expect(remainingOps.first.id, 'op-recent-completed');
    });
  });
}
