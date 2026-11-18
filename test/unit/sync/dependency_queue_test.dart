import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Sync Queue DAG & Dependency Ordering', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.inMemory();
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'defers child operation until parent operation has completed',
      () async {
        final now = DateTime.now().toUtc();

        // Enqueue Parent Operation (e.g. create project or task)
        await db.syncQueueDao.enqueue(
          SyncOperationsTableCompanion.insert(
            id: 'parent-op-id',
            entityType: 'project',
            entityId: 'proj-1',
            operationType: 'create',
            payload: '{"name": "Parent Project"}',
            status: const Value('pending'),
            createdAt: now,
            updatedAt: now,
            idempotencyKey: 'idemp-parent',
          ),
        );

        // Enqueue Child Operation that depends on Parent Operation
        await db.syncQueueDao.enqueue(
          SyncOperationsTableCompanion.insert(
            id: 'child-op-id',
            entityType: 'task',
            entityId: 'task-1',
            operationType: 'create',
            payload: '{"title": "Child Task", "project_id": "proj-1"}',
            status: const Value('pending'),
            createdAt: now.add(const Duration(seconds: 1)),
            updatedAt: now.add(const Duration(seconds: 1)),
            idempotencyKey: 'idemp-child',
            dependsOnOperationId: const Value('parent-op-id'),
          ),
        );

        // When parent is pending, getPendingOperations should ONLY return the parent!
        var pending = await db.syncQueueDao.getPendingOperations();
        expect(pending.length, 1);
        expect(pending.first.id, 'parent-op-id');

        // Mark parent completed
        await db.syncQueueDao.markCompleted('parent-op-id', now);

        // Now child operation is unlocked and eligible for dispatch
        pending = await db.syncQueueDao.getPendingOperations();
        expect(pending.length, 1);
        expect(pending.first.id, 'child-op-id');
      },
    );
  });
}
