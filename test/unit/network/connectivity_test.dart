import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/network/network_info.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/repositories/offline_first_task_repository.dart';
import 'package:flutter_offline_first_starter/sync/application/sync_engine.dart';
import 'package:flutter_offline_first_starter/sync/domain/backoff_strategy.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Connectivity & Auto-Sync Behavior', () {
    late AppDatabase db;
    late TestClock clock;
    late OfflineFirstTaskRepository repository;
    late FakeRemoteApiClient apiClient;
    late FakeConnectivityMonitor connectivityMonitor;
    late ConflictResolver conflictResolver;
    late SyncEngine engine;

    setUp(() {
      db = AppDatabase.inMemory();
      clock = TestClock(initialTime: DateTime.utc(2026, 1, 1, 12, 0, 0));
      repository = OfflineFirstTaskRepository(db: db, clock: clock);
      apiClient = FakeRemoteApiClient(latency: Duration.zero);
      connectivityMonitor = FakeConnectivityMonitor(initialConnected: false);
      conflictResolver = ConflictResolver(repository: repository);

      engine = SyncEngine(
        repository: repository,
        apiClient: apiClient,
        conflictResolver: conflictResolver,
        connectivityMonitor: connectivityMonitor,
        backoffStrategy: const ImmediateBackoffStrategy(),
        clock: clock,
      );
    });

    tearDown(() async {
      engine.dispose();
      connectivityMonitor.dispose();
      await db.close();
    });

    test(
      'reconnection event triggers automatic background sync sweep',
      () async {
        final createResult = await repository.createTask(
          title: 'Auto-sync Task',
        );
        final task = createResult.dataOrNull!;
        expect(task.syncStatus, SyncStatus.pending);

        // Trigger connectivity restored event
        connectivityMonitor.setConnected(true);

        // Wait a microtask tick for async stream handler to trigger sync
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        final syncedTask = await repository.getTaskById(task.id);
        expect(syncedTask?.syncStatus, SyncStatus.synced);
      },
    );

    test(
      'rapid connectivity toggle does not cause overlapping sync passes',
      () async {
        await repository.createTask(title: 'Task A');

        // Rapidly toggle connection multiple times
        connectivityMonitor.setConnected(true);
        connectivityMonitor.setConnected(false);
        connectivityMonitor.setConnected(true);

        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        expect(engine.isSyncing, isFalse);
        final task = (await repository.getTasks()).first;
        expect(task.syncStatus, SyncStatus.synced);
      },
    );

    test(
      'connectivity restored with server error gracefully records failure',
      () async {
        await repository.createTask(title: 'Task with Server Outage');
        apiClient.simulateServerError = true;

        connectivityMonitor.setConnected(true);

        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        final task = (await repository.getTasks()).first;
        expect(task.syncStatus, SyncStatus.failed);
      },
    );
  });
}
