import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/network/network_info.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/application/providers/task_providers.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/shared/providers/core_providers.dart';
import 'package:flutter_offline_first_starter/sync/application/providers/sync_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('Riverpod Providers Integration', () {
    late AppDatabase db;
    late TestClock clock;
    late FakeRemoteApiClient apiClient;
    late FakeConnectivityMonitor connectivityMonitor;
    late ProviderContainer container;
    late ProviderSubscription<AsyncValue<List<Task>>> tasksSub;
    late ProviderSubscription<AsyncValue<int>> pendingSub;

    setUp(() {
      db = AppDatabase.inMemory();
      clock = TestClock(initialTime: DateTime.utc(2026, 1, 1, 12, 0, 0));
      apiClient = FakeRemoteApiClient(latency: Duration.zero);
      connectivityMonitor = FakeConnectivityMonitor(initialConnected: true);

      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(clock),
          remoteApiClientProvider.overrideWithValue(apiClient),
          connectivityMonitorProvider.overrideWithValue(connectivityMonitor),
        ],
      );

      // Keep StreamProviders active in memory
      tasksSub = container.listen(tasksStreamProvider, (prev, next) {});
      pendingSub = container.listen(pendingCountProvider, (prev, next) {});
    });

    tearDown(() async {
      tasksSub.close();
      pendingSub.close();
      container.dispose();
      await db.close();
    });

    test(
      'initializes providers and watches empty tasks stream initially',
      () async {
        final tasks = await container.read(tasksStreamProvider.future);
        expect(tasks, isEmpty);

        final pendingCount = await container.read(pendingCountProvider.future);
        expect(pendingCount, 0);
      },
    );

    test('task creation reactively updates tasksStreamProvider and pendingCountProvider', () async {
      final taskService = container.read(taskServiceProvider);

      // Create task via application service
      await taskService.createTask(
        title: 'Provider Test Task',
        triggerSync: false,
      );

      // Wait a tick for Drift stream notification
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final tasks = container.read(tasksStreamProvider).value;
      expect(tasks?.length, 1);
      expect(tasks?.first.title, 'Provider Test Task');

      final pending = container.read(pendingCountProvider).value;
      expect(pending, 1);
    });

    test(
      'filteredTasksProvider reacts to TaskFilterNotifier changes',
      () async {
        final taskService = container.read(taskServiceProvider);

        await taskService.createTask(title: 'Active Task', triggerSync: false);
        final r2 = await taskService.createTask(
          title: 'Done Task',
          triggerSync: false,
        );
        await taskService.toggleTaskCompletion(r2.dataOrNull!);

        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Default filter is All
        var filtered = container.read(filteredTasksProvider).value;
        expect(filtered?.length, 2);

        // Change filter to Active
        container
            .read(taskFilterProvider.notifier)
            .setFilter(TaskFilter.active);
        filtered = container.read(filteredTasksProvider).value;
        expect(filtered?.length, 1);
        expect(filtered?.first.title, 'Active Task');

        // Change filter to Completed
        container
            .read(taskFilterProvider.notifier)
            .setFilter(TaskFilter.completed);
        filtered = container.read(filteredTasksProvider).value;
        expect(filtered?.length, 1);
        expect(filtered?.first.title, 'Done Task');
      },
    );

    test('disposes container cleanly without leaking streams', () {
      final tempContainer = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(AppDatabase.inMemory()),
          connectivityMonitorProvider.overrideWithValue(
            FakeConnectivityMonitor(),
          ),
        ],
      );

      // Read providers to initialize
      tempContainer.read(taskServiceProvider);
      tempContainer.read(syncEngineProvider);

      expect(() => tempContainer.dispose(), returnsNormally);
    });
  });
}
