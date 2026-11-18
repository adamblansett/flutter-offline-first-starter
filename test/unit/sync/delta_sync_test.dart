import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/repositories/offline_first_task_repository.dart';
import 'package:flutter_offline_first_starter/sync/application/sync_engine.dart';
import 'package:flutter_offline_first_starter/sync/domain/backoff_strategy.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Cursor-Based Delta Synchronization (Server-to-Client Pull)', () {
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

    test(
      'SyncCheckpointDao saves and retrieves high-water mark cursor accurately',
      () async {
        final initial = await db.syncCheckpointDao.getCheckpoint('task');
        expect(initial, isNull);

        final now = clock.now();
        await db.syncCheckpointDao.saveCheckpoint(
          'task',
          cursor: 'cur_abc123',
          lastSyncAt: now,
        );

        final saved = await db.syncCheckpointDao.getCheckpoint('task');
        expect(saved, isNotNull);
        expect(saved?.collectionName, 'task');
        expect(saved?.lastCursor, 'cur_abc123');
        expect(saved?.lastSyncAt.toUtc(), now);

        await db.syncCheckpointDao.resetCheckpoint('task');
        expect(await db.syncCheckpointDao.getCheckpoint('task'), isNull);
      },
    );

    test('pullDeltaChanges fetches remote changes and persists them locally', () async {
      // Simulate that remote server has 2 tasks created by another user/device
      final remoteTask1 = TaskDto(
        id: 'remote-1',
        title: 'Remote Task 1',
        description: 'Created on server',
        isCompleted: false,
        createdAt: clock.now(),
        updatedAt: clock.now(),
        revision: 2,
      );
      final remoteTask2 = TaskDto(
        id: 'remote-2',
        title: 'Remote Task 2',
        description: 'Created on server',
        isCompleted: true,
        createdAt: clock.now(),
        updatedAt: clock.now(),
        revision: 3,
      );
      await apiClient.createTask(remoteTask1);
      await apiClient.createTask(remoteTask2);

      // Initially local DB has 0 tasks
      expect(await repository.getTasks(), isEmpty);

      // Pull delta changes
      final applied = await engine.pullDeltaChanges();
      expect(applied, 2);

      // Both tasks are now present locally with synced status
      final localTasks = await repository.getTasks();
      expect(localTasks.length, 2);
      expect(
        localTasks.map((t) => t.title),
        containsAll(['Remote Task 1', 'Remote Task 2']),
      );

      // Checkpoint cursor was updated
      final checkpoint = await db.syncCheckpointDao.getCheckpoint('task');
      expect(checkpoint, isNotNull);
      expect(checkpoint?.lastCursor, isNotNull);
    });

    test('pullDeltaChanges does not overwrite local tasks with pending edits, triggers conflict', () async {
      // 1. Create task locally and sync to server
      final createResult = await repository.createTask(title: 'Shared Task');
      final task = createResult.dataOrNull!;
      await engine.sync();

      // 2. Edit task locally offline (status: pending)
      await repository.updateTask(
        task.copyWith(title: 'Local Uncommitted Edit'),
      );

      // 3. Concurrent edit on server advances server revision
      final serverVersion = TaskDto(
        id: task.id,
        title: 'Server Concurrent Edit',
        isCompleted: true,
        createdAt: clock.now(),
        updatedAt: clock.now(),
        revision: 5,
      );
      await apiClient.updateTask(serverVersion);

      // 4. Pull delta changes
      await engine.pullDeltaChanges();

      // Local edit must NOT be silently overwritten!
      final localTask = await repository.getTaskById(task.id);
      expect(localTask?.title, 'Local Uncommitted Edit');

      // A conflict must be recorded for user awareness
      final conflicts = await repository.watchConflicts().first;
      expect(conflicts.any((c) => c.taskId == task.id), isTrue);
    });
  });
}
