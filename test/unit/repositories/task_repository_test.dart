import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/repositories/offline_first_task_repository.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_operation.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OfflineFirstTaskRepository', () {
    late AppDatabase db;
    late TestClock clock;
    late OfflineFirstTaskRepository repository;

    setUp(() {
      db = AppDatabase.inMemory();
      clock = TestClock(initialTime: DateTime.utc(2026, 1, 1, 12, 0, 0));
      repository = OfflineFirstTaskRepository(db: db, clock: clock);
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'creates task locally with pending status and enqueues sync operation',
      () async {
        final result = await repository.createTask(
          title: 'Local First Task',
          description: 'Should persist immediately without network',
        );

        expect(result.isSuccess, isTrue);
        final task = result.dataOrNull!;
        expect(task.title, 'Local First Task');
        expect(task.syncStatus, SyncStatus.pending);
        expect(task.localRevision, 1);
        expect(task.remoteRevision, isNull);

        // Verify DB contains task
        final persisted = await repository.getTaskById(task.id);
        expect(persisted, isNotNull);
        expect(persisted?.title, 'Local First Task');

        // Verify sync queue contains operation
        final pendingOps = await repository.getPendingOperations();
        expect(pendingOps.length, 1);
        expect(pendingOps.first.entityId, task.id);
        expect(pendingOps.first.operationType, SyncOperationType.create);
        expect(pendingOps.first.status, SyncOperationStatus.pending);
      },
    );

    test(
      'updates task locally, increments revision, and enqueues update op',
      () async {
        final createResult = await repository.createTask(
          title: 'Initial Title',
        );
        final originalTask = createResult.dataOrNull!;

        // Simulate that the original task was synced
        await repository.markOperationSuccess(
          (await repository.getPendingOperations()).first.id,
          newRemoteRevision: 1,
        );

        clock.advance(const Duration(minutes: 5));
        final updatedTask = originalTask.copyWith(
          title: 'Updated Title',
          isCompleted: true,
        );

        final updateResult = await repository.updateTask(updatedTask);
        expect(updateResult.isSuccess, isTrue);
        final savedTask = updateResult.dataOrNull!;
        expect(savedTask.title, 'Updated Title');
        expect(savedTask.isCompleted, isTrue);
        expect(savedTask.localRevision, 2);
        expect(savedTask.syncStatus, SyncStatus.pending);

        final ops = await repository.getPendingOperations();
        expect(ops.length, 1);
        expect(ops.first.operationType, SyncOperationType.update);
      },
    );

    test('coalesces multiple edits on an un-synced task without duplicating create operations', () async {
      // 1. Create task offline
      final createResult = await repository.createTask(title: 'Draft 1');
      final task = createResult.dataOrNull!;

      // 2. Edit task before any sync run has occurred
      clock.advance(const Duration(minutes: 1));
      await repository.updateTask(task.copyWith(title: 'Draft 2'));

      // 3. Edit task again
      clock.advance(const Duration(minutes: 1));
      await repository.updateTask(task.copyWith(title: 'Draft Final'));

      // There should still only be 1 pending operation (the coalesced create op with final payload)
      final ops = await repository.getPendingOperations();
      expect(ops.length, 1);
      expect(ops.first.operationType, SyncOperationType.create);
      expect(ops.first.payload['title'], 'Draft Final');
    });

    test('deleting an un-synced task purges it immediately without sending delete to server', () async {
      final createResult = await repository.createTask(
        title: 'Never Synced Task',
      );
      final task = createResult.dataOrNull!;

      expect((await repository.getPendingOperations()).length, 1);

      final deleteResult = await repository.deleteTask(task.id);
      expect(deleteResult.isSuccess, isTrue);

      // Task is purged and pending create op is cancelled
      expect(await repository.getTaskById(task.id), isNull);
      expect(await repository.getPendingOperations(), isEmpty);
    });

    test('deleting an already synced task soft-deletes with tombstone and enqueues delete op', () async {
      final createResult = await repository.createTask(title: 'Synced Task');
      final task = createResult.dataOrNull!;

      // Simulate remote acknowledgment
      final opId = (await repository.getPendingOperations()).first.id;
      await repository.markOperationSuccess(opId, newRemoteRevision: 1);

      // Now delete
      final deleteResult = await repository.deleteTask(task.id);
      expect(deleteResult.isSuccess, isTrue);

      // Hidden from normal queries
      expect(await repository.getTaskById(task.id), isNotNull);
      final active = await repository.getTasks();
      expect(active, isEmpty);

      final all = await repository.getTasks(includeDeleted: true);
      expect(all.length, 1);
      expect(all.first.isDeleted, isTrue);

      // Queue has delete op
      final ops = await repository.getPendingOperations();
      expect(ops.length, 1);
      expect(ops.first.operationType, SyncOperationType.delete);
    });

    test('records conflict and watches conflict stream correctly', () async {
      final createResult = await repository.createTask(title: 'Conflict Task');
      final task = createResult.dataOrNull!;

      final conflict = ConflictRecord(
        id: 'conflict-1',
        taskId: task.id,
        operationId: 'op-1',
        localTitle: 'Local Title',
        localIsCompleted: false,
        localRevision: 2,
        serverTitle: 'Server Title',
        serverIsCompleted: true,
        serverRevision: 4,
        detectedAt: clock.now(),
      );

      await repository.recordConflict(conflict);

      final updatedTask = await repository.getTaskById(task.id);
      expect(updatedTask?.syncStatus, SyncStatus.conflict);

      final conflicts = await repository.watchConflicts().first;
      expect(conflicts.length, 1);
      expect(conflicts.first.taskId, task.id);
    });

    test(
      'concurrent edit while operation in flight leaves task in pending status',
      () async {
        final createResult = await repository.createTask(
          title: 'Concurrent Task',
        );
        final task = createResult.dataOrNull!;
        final ops = await repository.getPendingOperations();
        expect(ops.length, 1);
        final createOp = ops.first;

        // 1. Mark create op in flight
        await repository.markOperationInFlight(createOp.id);
        var currentTask = await repository.getTaskById(task.id);
        expect(currentTask?.syncStatus, SyncStatus.syncing);

        // 2. User edits task while create is still in flight
        final updateResult = await repository.updateTask(
          task.copyWith(title: 'Concurrent Task (User Edited)'),
        );
        expect(updateResult.isSuccess, isTrue);

        // 3. Remote create succeeds
        await repository.markOperationSuccess(
          createOp.id,
          newRemoteRevision: 1,
        );

        // 4. Task status must remain 'pending' because the user's edit is still queued!
        currentTask = await repository.getTaskById(task.id);
        expect(currentTask?.title, 'Concurrent Task (User Edited)');
        expect(currentTask?.syncStatus, SyncStatus.pending);
        expect(currentTask?.remoteRevision, 1);
      },
    );

    test(
      'updateTask fails if task does not exist or is soft-deleted',
      () async {
        final nonExistent = Task(
          id: 'non-existent',
          title: 'Ghost',
          createdAt: clock.now(),
          updatedAt: clock.now(),
        );
        final result1 = await repository.updateTask(nonExistent);
        expect(result1.isFailure, isTrue);
        expect(result1.failureOrNull, isA<NotFoundFailure>());

        final createResult = await repository.createTask(
          title: 'To Be Deleted',
        );
        final task = createResult.dataOrNull!;
        final op = (await repository.getPendingOperations()).first;
        await repository.markOperationSuccess(op.id, newRemoteRevision: 1);

        // Soft-delete the synced task (creates durable tombstone)
        await repository.deleteTask(task.id);

        final result2 = await repository.updateTask(
          task.copyWith(title: 'Resurrect?'),
        );
        expect(result2.isFailure, isTrue);
        expect(result2.failureOrNull, isA<ValidationFailure>());
      },
    );

    test('coalesces multiple consecutive updates on a synced task into one pending op', () async {
      final createResult = await repository.createTask(title: 'Task Base');
      final task = createResult.dataOrNull!;
      final op1 = (await repository.getPendingOperations()).first;
      await repository.markOperationSuccess(op1.id, newRemoteRevision: 1);

      // Task is now synced. Make 3 offline edits in a row.
      await repository.updateTask(task.copyWith(title: 'Edit 1'));
      await repository.updateTask(task.copyWith(title: 'Edit 2'));
      await repository.updateTask(task.copyWith(title: 'Edit 3'));

      final pendingOps = await repository.getPendingOperations();
      expect(pendingOps.length, 1);
      expect(pendingOps.first.operationType, SyncOperationType.update);
      expect(pendingOps.first.payload['title'], 'Edit 3');
    });

    test(
      'serverWins conflict resolution does not enqueue outbound update',
      () async {
        final createResult = await repository.createTask(
          title: 'Original Title',
        );
        final task = createResult.dataOrNull!;
        final op = (await repository.getPendingOperations()).first;
        await repository.markOperationSuccess(op.id, newRemoteRevision: 1);

        final serverTask = task.copyWith(
          title: 'Server Authority Title',
          remoteRevision: 5,
          localRevision: 5,
          syncStatus: SyncStatus.synced,
        );

        await repository.resolveConflict(task.id, serverTask);

        final localTask = await repository.getTaskById(task.id);
        expect(localTask?.title, 'Server Authority Title');
        expect(localTask?.syncStatus, SyncStatus.synced);
        expect(localTask?.remoteRevision, 5);

        final remainingOps = await repository.getPendingOperations();
        expect(remainingOps, isEmpty);
      },
    );

    test('resolveConflict clears conflicted sync queue operations from sync_operations table', () async {
      final createResult = await repository.createTask(
        title: 'Conflict Task Base',
      );
      final task = createResult.dataOrNull!;
      final op = (await repository.getPendingOperations()).first;
      await repository.markOperationSuccess(op.id, newRemoteRevision: 1);

      // Simulate that an update operation encountered a conflict
      await repository.updateTask(task.copyWith(title: 'Conflict Update'));
      final updateOp = (await repository.getPendingOperations()).first;
      final conflictRecord = ConflictRecord(
        id: 'test-conflict-id',
        taskId: task.id,
        operationId: updateOp.id,
        localTitle: 'Conflict Update',
        localIsCompleted: false,
        localRevision: 2,
        serverTitle: 'Server Title',
        serverIsCompleted: false,
        serverRevision: 3,
        detectedAt: clock.now(),
      );
      await repository.recordConflict(conflictRecord);

      // Verify the operation is in status 'conflict' in the database table
      var allOps = await db.syncQueueDao.select(db.syncOperationsTable).get();
      expect(
        allOps.any((o) => o.id == updateOp.id && o.status == 'conflict'),
        isTrue,
      );

      // Resolve conflict with server-wins
      final serverTask = task.copyWith(
        title: 'Server Authority Title',
        remoteRevision: 2,
        localRevision: 2,
        syncStatus: SyncStatus.synced,
      );
      await repository.resolveConflict(task.id, serverTask);

      // Conflicted operation must be removed from sync_operations table
      allOps = await db.syncQueueDao.select(db.syncOperationsTable).get();
      expect(
        allOps.any((o) => o.entityId == task.id && o.status == 'conflict'),
        isFalse,
      );
    });

    test('deleting an un-synced task purges all queued operations even if multiple were queued', () async {
      final createResult = await repository.createTask(
        title: 'Multi-edit Draft',
      );
      final task = createResult.dataOrNull!;

      // Directly enqueue an extra operation for this entity
      await db.syncQueueDao.enqueue(
        SyncOperationsTableCompanion.insert(
          id: 'extra-op-id',
          entityType: 'task',
          entityId: task.id,
          operationType: 'update',
          payload: '{}',
          status: const Value('failed'),
          createdAt: clock.now(),
          updatedAt: clock.now(),
          idempotencyKey: 'idemp-extra',
        ),
      );

      var ops = await db.syncQueueDao.select(db.syncOperationsTable).get();
      expect(ops.where((o) => o.entityId == task.id).length, 2);

      // Deleting the un-synced task must purge ALL operations for this entity
      final deleteResult = await repository.deleteTask(task.id);
      expect(deleteResult.isSuccess, isTrue);

      ops = await db.syncQueueDao.select(db.syncOperationsTable).get();
      expect(ops.where((o) => o.entityId == task.id), isEmpty);
      expect(await repository.getTaskById(task.id), isNull);
    });

    test('deleting a synced task removes any pending updates before enqueuing delete operation', () async {
      final createResult = await repository.createTask(title: 'Synced Entity');
      final task = createResult.dataOrNull!;
      final op = (await repository.getPendingOperations()).first;
      await repository.markOperationSuccess(op.id, newRemoteRevision: 1);

      // Update while offline (enqueues update op)
      await repository.updateTask(task.copyWith(title: 'Pending Update'));
      var ops = await repository.getPendingOperations();
      expect(ops.length, 1);
      expect(ops.first.operationType, SyncOperationType.update);

      // Now delete the task
      await repository.deleteTask(task.id);

      // Only the delete operation should remain in the queue (pending update was superseded)
      ops = await repository.getPendingOperations();
      expect(ops.length, 1);
      expect(ops.first.operationType, SyncOperationType.delete);
    });
  });
}
