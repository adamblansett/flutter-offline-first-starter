import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/network/network_info.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/application/providers/task_providers.dart';
import 'package:flutter_offline_first_starter/shared/providers/core_providers.dart';
import 'package:flutter_offline_first_starter/sync/domain/backoff_strategy.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('End-to-End Offline-First Integration Workflow', () {
    late AppDatabase db;
    late TestClock clock;
    late FakeRemoteApiClient apiClient;
    late FakeConnectivityMonitor connectivityMonitor;
    late ProviderContainer container;

    setUp(() {
      db = AppDatabase.inMemory();
      clock = TestClock(initialTime: DateTime.utc(2026, 1, 1, 10, 0, 0));
      apiClient = FakeRemoteApiClient(latency: Duration.zero);
      connectivityMonitor = FakeConnectivityMonitor(initialConnected: false);

      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(clock),
          remoteApiClientProvider.overrideWithValue(apiClient),
          connectivityMonitorProvider.overrideWithValue(connectivityMonitor),
          backoffStrategyProvider.overrideWithValue(
            const ImmediateBackoffStrategy(),
          ),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('exercises complete offline lifecycle: offline creation -> mutation -> reconnect -> sync -> acknowledgment', () async {
      final taskService = container.read(taskServiceProvider);
      final syncEngine = container.read(syncEngineProvider);
      final repository = container.read(taskRepositoryProvider);

      // STEP 1: Application starts in offline mode
      apiClient.isOffline = true;
      connectivityMonitor.setConnected(false);

      // STEP 2: User creates Task 1 while offline
      final createResult1 = await taskService.createTask(
        title: 'Draft Task 1',
        description: 'Created with zero network connection',
        triggerSync: false,
      );
      expect(createResult1.isSuccess, isTrue);
      final task1 = createResult1.dataOrNull!;
      expect(task1.syncStatus, SyncStatus.pending);

      // STEP 3: User creates Task 2 while offline
      final createResult2 = await taskService.createTask(
        title: 'Draft Task 2',
        description: 'Another offline item',
        triggerSync: false,
      );
      expect(createResult2.isSuccess, isTrue);
      final task2 = createResult2.dataOrNull!;

      // STEP 4: Local repository immediately displays both tasks from SQLite
      var localTasks = await repository.getTasks();
      expect(localTasks.length, 2);
      expect(
        localTasks.map((t) => t.title),
        containsAll(['Draft Task 1', 'Draft Task 2']),
      );

      // Queue has 2 pending items
      var pendingOps = await repository.getPendingOperations();
      expect(pendingOps.length, 2);

      // STEP 5: Attempting sync while offline safely fails without corrupting local data
      final offlineSyncResult = await syncEngine.sync();
      expect(offlineSyncResult.isSuccess, isFalse);
      expect(offlineSyncResult.operationsFailed, 2);

      // Data is still safe locally in SQLite!
      localTasks = await repository.getTasks();
      expect(localTasks.length, 2);
      for (final t in localTasks) {
        expect(t.syncStatus, SyncStatus.failed);
      }

      // STEP 6: Network connectivity is restored!
      apiClient.isOffline = false;
      connectivityMonitor.setConnected(true);

      // STEP 7: Re-syncing succeeds across the board
      final onlineSyncResult = await syncEngine.sync();
      expect(onlineSyncResult.isSuccess, isTrue);
      expect(onlineSyncResult.operationsSucceeded, 2);
      expect(onlineSyncResult.operationsFailed, 0);

      // STEP 8: Local records transition to 'synced' with server revisions
      localTasks = await repository.getTasks();
      expect(localTasks.length, 2);
      for (final t in localTasks) {
        expect(t.syncStatus, SyncStatus.synced);
        expect(t.remoteRevision, 1);
      }

      // Zero pending queue items remain
      pendingOps = await repository.getPendingOperations();
      expect(pendingOps, isEmpty);

      // STEP 9: User edits Task 1 while online
      await taskService.updateTask(
        task1.copyWith(title: 'Draft Task 1 (Updated)', isCompleted: true),
        triggerSync: false,
      );
      await syncEngine.sync();

      // Verify remote server received the update and incremented server revision
      final remoteTask1 = await apiClient.getTask(task1.id);
      expect(remoteTask1.title, 'Draft Task 1 (Updated)');
      expect(remoteTask1.isCompleted, isTrue);
      expect(remoteTask1.revision, 2);

      // STEP 10: User deletes Task 2
      await taskService.deleteTask(task2.id, triggerSync: false);
      await syncEngine.sync();

      // Task 2 disappears from active local task list
      localTasks = await repository.getTasks();
      expect(localTasks.length, 1);
      expect(localTasks.first.id, task1.id);

      // Queue is completely empty
      pendingOps = await repository.getPendingOperations();
      expect(pendingOps, isEmpty);

      // Remote server deleted Task 2 as well
      expect(apiClient.getTask(task2.id), throwsA(isA<NotFoundFailure>()));
    });
  });
}
