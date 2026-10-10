import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/repositories/offline_first_task_repository.dart';
import 'package:flutter_offline_first_starter/sync/application/sync_engine.dart';
import 'package:flutter_offline_first_starter/sync/domain/backoff_strategy.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_operation.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SyncEngine (Synchronization Engine)', () {
    late AppDatabase db;
    late TestClock clock;
    late OfflineFirstTaskRepository repository;
    late FakeRemoteApiClient apiClient;
    late ConflictResolver conflictResolver;
    late SyncEngine engine;

    setUp(() {
      db = AppDatabase.inMemory();
      clock = TestClock(initialTime: DateTime.utc(2026, 1, 1, 12, 0, 0));
      repository = OfflineFirstTaskRepository(db: db, clock: clock);
      apiClient = FakeRemoteApiClient(latency: Duration.zero);
      conflictResolver = ConflictResolver(repository: repository);
      engine = SyncEngine(
        repository: repository,
        apiClient: apiClient,
        conflictResolver: conflictResolver,
        backoffStrategy: const ImmediateBackoffStrategy(),
        clock: clock,
      );
    });

    tearDown(() async {
      engine.dispose();
      await db.close();
    });

    test(
      'successfully synchronizes locally created task to remote server',
      () async {
        final createResult = await repository.createTask(
          title: 'Sync Me',
          description: 'Should be uploaded to fake server',
        );
        final task = createResult.dataOrNull!;
        expect(task.syncStatus, SyncStatus.pending);

        final syncResult = await engine.sync();

        expect(syncResult.isSuccess, isTrue);
        expect(syncResult.operationsProcessed, 1);
        expect(syncResult.operationsSucceeded, 1);
        expect(syncResult.operationsFailed, 0);

        // Verify task locally is marked synced with remote revision 1
        final syncedTask = await repository.getTaskById(task.id);
        expect(syncedTask?.syncStatus, SyncStatus.synced);
        expect(syncedTask?.remoteRevision, 1);

        // Verify remote server actually received the task
        final remoteTask = await apiClient.getTask(task.id);
        expect(remoteTask.title, 'Sync Me');
        expect(remoteTask.revision, 1);
      },
    );

    test(
      'single-flight lock prevents duplicate concurrent sync sweeps',
      () async {
        await repository.createTask(title: 'Task 1');
        await repository.createTask(title: 'Task 2');

        // Call sync multiple times simultaneously
        final future1 = engine.sync();
        final future2 = engine.sync();
        final future3 = engine.sync();

        final results = await Future.wait([future1, future2, future3]);

        // All futures resolve to the same execution pass
        expect(results[0].operationsProcessed, 2);
        expect(results[1].operationsProcessed, 2);
        expect(results[2].operationsProcessed, 2);
      },
    );

    test('handles network failure by marking operations failed with retry scheduling', () async {
      final createResult = await repository.createTask(title: 'Offline Task');
      final task = createResult.dataOrNull!;

      // Simulate network disconnection
      apiClient.isOffline = true;

      final syncResult = await engine.sync();

      expect(syncResult.isSuccess, isFalse);
      expect(syncResult.operationsFailed, 1);
      expect(syncResult.operationsSucceeded, 0);

      // Verify task marked failed locally
      final failedTask = await repository.getTaskById(task.id);
      expect(failedTask?.syncStatus, SyncStatus.failed);

      // Verify operation has retry count incremented
      final ops = await repository.getPendingOperations();
      expect(ops.length, 1);
      expect(ops.first.retryCount, 1);
      expect(ops.first.status, SyncOperationStatus.failed);
      expect(ops.first.lastError, contains('offline'));
    });

    test(
      'exhausts retries and flags permanent failure when max retries exceeded',
      () async {
        await repository.createTask(title: 'Failing Task');
        apiClient.simulateServerError = true;

        // Fail 5 times to hit maxRetries threshold
        for (int i = 0; i < 5; i++) {
          await engine.sync();
        }

        final opEntry =
            (await db.syncQueueDao.select(db.syncOperationsTable).get()).first;
        expect(opEntry.retryCount, 5);
        expect(opEntry.status, 'failed');
        expect(opEntry.isRetryable, isFalse);

        // Subsequent sync runs ignore permanently failed operation
        final syncResult = await engine.sync();
        expect(syncResult.operationsProcessed, 0);
      },
    );

    test(
      'recovers orphaned in_flight operations left after simulated crash',
      () async {
        await repository.createTask(title: 'Interrupted Task');
        final op = (await repository.getPendingOperations()).first;

        // Simulate crash right after marking in-flight
        await repository.markOperationInFlight(op.id);

        // Verify operation was in-flight
        final inFlightOps = await db.syncQueueDao.getPendingOperations();
        // getPendingOperations excludes in_flight until recovered
        expect(inFlightOps, isEmpty);

        // Running sync executes recovery step first
        final result = await engine.sync();
        expect(result.operationsProcessed, 1);
        expect(result.operationsSucceeded, 1);
      },
    );

    test('detects 409 conflict and creates ConflictRecord', () async {
      final createResult = await repository.createTask(
        title: 'Conflicting Task',
      );
      final task = createResult.dataOrNull!;

      // First sync succeeds
      await engine.sync();

      // Now edit task locally
      await repository.updateTask(task.copyWith(title: 'Client Edit'));

      // Simulate remote server has concurrent update (triggering 409 Conflict)
      apiClient.simulateConflict = true;

      final syncResult = await engine.sync();
      expect(syncResult.conflictsDetected, 1);

      // Task status updated to conflict
      final conflictTask = await repository.getTaskById(task.id);
      expect(conflictTask?.syncStatus, SyncStatus.conflict);

      // Conflict record created
      final conflicts = await repository.watchConflicts().first;
      expect(conflicts.length, 1);
      expect(conflicts.first.taskId, task.id);
      expect(conflicts.first.serverTitle, contains('Server'));
    });

    test('partial batch failures: single operation failure does not prevent other ops from syncing', () async {
      // Create two tasks
      final r1 = await repository.createTask(title: 'Will Fail');
      final r2 = await repository.createTask(title: 'Will Succeed');

      // Specifically fail r1
      apiClient.failingEntityIds.add(r1.dataOrNull!.id);

      final result = await engine.sync();

      expect(result.operationsProcessed, 2);
      expect(result.operationsFailed, 1);
      expect(result.operationsSucceeded, 1);

      final task1 = await repository.getTaskById(r1.dataOrNull!.id);
      expect(task1?.syncStatus, SyncStatus.failed);

      final task2 = await repository.getTaskById(r2.dataOrNull!.id);
      expect(task2?.syncStatus, SyncStatus.synced);
    });

    test('tombstone deletion syncs and purges local record upon remote acknowledgment', () async {
      final createResult = await repository.createTask(title: 'Task To Delete');
      final task = createResult.dataOrNull!;
      await engine.sync();

      // Soft-delete task
      await repository.deleteTask(task.id);

      // Queue contains delete operation
      final ops = await repository.getPendingOperations();
      expect(ops.first.operationType, SyncOperationType.delete);

      // Synchronize delete to remote
      final syncResult = await engine.sync();
      expect(syncResult.operationsSucceeded, 1);

      // Tombstone is acknowledged and purged
      final localTask = await repository.getTaskById(task.id);
      expect(localTask, isNull);
    });

    test('NotFoundFailure is treated as non-retryable and marked permanently failed immediately', () async {
      final createResult = await repository.createTask(title: 'Task To Update');
      final task = createResult.dataOrNull!;
      await engine.sync();

      // Update task locally
      await repository.updateTask(task.copyWith(title: 'Updated Offline'));

      // Simulate remote server no longer has the entity (deleted remotely)
      await apiClient.deleteTask(task.id);

      // Attempt sync of the update operation
      final syncResult = await engine.sync();
      expect(syncResult.operationsFailed, 1);

      // Verify operation is marked non-retryable
      final opEntry =
          (await db.syncQueueDao.select(db.syncOperationsTable).get())
              .firstWhere(
                (o) => o.entityId == task.id && o.operationType == 'update',
              );
      expect(opEntry.isRetryable, isFalse);
      expect(opEntry.status, 'failed');
      expect(opEntry.retryCount, 1);

      // Subsequent sync runs ignore the permanently failed operation
      final nextSyncResult = await engine.sync();
      expect(nextSyncResult.operationsProcessed, 0);
    });
  });
}
