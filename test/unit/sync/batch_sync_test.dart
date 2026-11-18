import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/repositories/offline_first_task_repository.dart';
import 'package:flutter_offline_first_starter/sync/application/sync_engine.dart';
import 'package:flutter_offline_first_starter/sync/domain/backoff_strategy.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/batch_sync.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_operation.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Batch Synchronization (POST /sync/batch)', () {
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
        checkpointDao: db.syncCheckpointDao,
        backoffStrategy: const ImmediateBackoffStrategy(),
        clock: clock,
      );
    });

    tearDown(() async {
      engine.dispose();
      await db.close();
    });

    test('serializes and deserializes BatchSyncRequest and BatchSyncResponse accurately', () {
      const req = BatchSyncRequest(
        batchId: 'batch-123',
        clientId: 'client-1',
        operations: [
          BatchOperationItem(
            id: 'op-1',
            entityType: 'task',
            entityId: 'task-1',
            operationType: SyncOperationType.create,
            payload: {'title': 'Batch Task'},
            idempotencyKey: 'idemp-1',
            revision: 1,
          ),
        ],
      );

      final json = req.toJson();
      expect(json['batch_id'], 'batch-123');
      expect((json['operations'] as List).length, 1);

      final deserializedReq = BatchSyncRequest.fromJson(json);
      expect(deserializedReq.batchId, 'batch-123');
      expect(deserializedReq.operations.first.entityId, 'task-1');

      const resp = BatchSyncResponse(
        batchId: 'batch-123',
        results: [
          BatchItemResult(
            operationId: 'op-1',
            entityId: 'task-1',
            isSuccess: true,
            serverRevision: 1,
          ),
        ],
      );
      final respJson = resp.toJson();
      final deserializedResp = BatchSyncResponse.fromJson(respJson);
      expect(deserializedResp.successCount, 1);
      expect(deserializedResp.failureCount, 0);
    });

    test('syncBatch processes multiple pending operations in a single bulk request', () async {
      final r1 = await repository.createTask(title: 'Task A');
      final r2 = await repository.createTask(title: 'Task B');
      final r3 = await repository.createTask(title: 'Task C');

      expect(r1.isSuccess && r2.isSuccess && r3.isSuccess, isTrue);

      // Verify all 3 are pending locally
      final pendingBefore = await repository.getPendingOperations();
      expect(pendingBefore.length, 3);

      // Execute bulk sync
      final syncResult = await engine.syncBatch();

      expect(syncResult.isSuccess, isTrue);
      expect(syncResult.operationsProcessed, 3);
      expect(syncResult.operationsSucceeded, 3);
      expect(syncResult.operationsFailed, 0);

      // All local tasks are now marked synced with remote revision
      final tasks = await repository.getTasks();
      expect(tasks.length, 3);
      for (final t in tasks) {
        expect(t.syncStatus, SyncStatus.synced);
        expect(t.remoteRevision, 1);
      }

      // Remote server storage contains all 3 tasks
      expect((await apiClient.getTask(r1.dataOrNull!.id)).title, 'Task A');
      expect((await apiClient.getTask(r2.dataOrNull!.id)).title, 'Task B');
      expect((await apiClient.getTask(r3.dataOrNull!.id)).title, 'Task C');
    });

    test('syncBatch handles partial item failure in a batch without blocking other items', () async {
      final r1 = await repository.createTask(title: 'Failing Task');
      final r2 = await repository.createTask(title: 'Successful Task');

      // Specifically inject failure for r1
      apiClient.failingEntityIds.add(r1.dataOrNull!.id);

      final syncResult = await engine.syncBatch();

      expect(syncResult.operationsProcessed, 2);
      expect(syncResult.operationsSucceeded, 1);
      expect(syncResult.operationsFailed, 1);

      final t1 = await repository.getTaskById(r1.dataOrNull!.id);
      expect(t1?.syncStatus, SyncStatus.failed);

      final t2 = await repository.getTaskById(r2.dataOrNull!.id);
      expect(t2?.syncStatus, SyncStatus.synced);
    });
  });
}
