import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/network/network_info.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/repositories/offline_first_task_repository.dart';
import 'package:flutter_offline_first_starter/sync/application/background_sync_dispatcher.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BackgroundSyncDispatcher (Headless WorkManager / BGAppRefresh)', () {
    test(
      'successfully executes headless synchronization pass without UI',
      () async {
        final db = AppDatabase.inMemory();
        final apiClient = FakeRemoteApiClient(latency: Duration.zero);
        final connectivityMonitor = FakeConnectivityMonitor(
          initialConnected: true,
        );
        final repository = OfflineFirstTaskRepository(db: db);

        // Create an item offline
        final createRes = await repository.createTask(title: 'Headless Task');
        expect(createRes.isSuccess, isTrue);

        // Execute headless runner
        final success = await BackgroundSyncDispatcher.executeHeadlessSync(
          database: db,
          apiClient: apiClient,
          connectivityMonitor: connectivityMonitor,
        );

        expect(success, isTrue);

        // Verify task was synced to fake server
        final syncedTask = await repository.getTaskById(
          createRes.dataOrNull!.id,
        );
        expect(syncedTask?.syncStatus, SyncStatus.synced);

        final remoteTask = await apiClient.getTask(createRes.dataOrNull!.id);
        expect(remoteTask.title, 'Headless Task');

        await db.close();
      },
    );
  });
}
