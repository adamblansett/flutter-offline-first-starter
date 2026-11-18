import 'dart:async';

import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/logging/app_logger.dart';
import 'package:flutter_offline_first_starter/core/network/api_client.dart';
import 'package:flutter_offline_first_starter/core/network/network_info.dart';
import 'package:flutter_offline_first_starter/core/network/network_policy.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/repositories/offline_first_task_repository.dart';
import 'package:flutter_offline_first_starter/sync/application/sync_engine.dart';
import 'package:flutter_offline_first_starter/sync/domain/backoff_strategy.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';

/// Headless background synchronization coordinator.
///
/// Designed to execute inside background isolates spawned by Android WorkManager
/// or iOS BGAppRefreshTask without instantiating Flutter UI widgets.
class BackgroundSyncDispatcher {
  const BackgroundSyncDispatcher();

  /// Headless VM entrypoint for background synchronization sweeps.
  ///
  /// Can be invoked directly from background task handlers:
  /// ```dart
  /// @pragma('vm:entry-point')
  /// void callbackDispatcher() {
  ///   Workmanager().executeTask((task, inputData) async {
  ///     return await BackgroundSyncDispatcher.executeHeadlessSync();
  ///   });
  /// }
  /// ```
  @pragma('vm:entry-point')
  static Future<bool> executeHeadlessSync({
    AppDatabase? database,
    RemoteApiClient? apiClient,
    ConnectivityMonitor? connectivityMonitor,
    SyncNetworkPolicy networkPolicy = SyncNetworkPolicy.any,
    Duration timeout = const Duration(seconds: 30),
    AppLogger? logger,
  }) async {
    final effectiveDb = database ?? AppDatabase();
    final effectiveLogger =
        logger ?? const SafeConsoleLogger(name: 'BackgroundSync');

    try {
      effectiveLogger.info(
        'BackgroundSyncDispatcher: Starting headless sync sweep',
      );

      // Check connectivity if monitor provided
      if (connectivityMonitor != null) {
        final isConnected = await connectivityMonitor.isConnected;
        if (!isConnected) {
          effectiveLogger.info(
            'BackgroundSyncDispatcher: Device offline; aborting pass',
          );
          return true; // Return true to indicate job succeeded gracefully without retry
        }
      }

      final repository = OfflineFirstTaskRepository(db: effectiveDb);
      final client = apiClient;
      if (client == null) {
        effectiveLogger.warning(
          'BackgroundSyncDispatcher: No RemoteApiClient configured for headless runner',
        );
        return false;
      }

      final conflictResolver = ConflictResolver(repository: repository);
      final engine = SyncEngine(
        repository: repository,
        apiClient: client,
        conflictResolver: conflictResolver,
        checkpointDao: effectiveDb.syncCheckpointDao,
        backoffStrategy: const ImmediateBackoffStrategy(),
        logger: effectiveLogger,
      );

      final result = await engine.sync().timeout(timeout);
      effectiveLogger.info(
        'BackgroundSyncDispatcher: Headless sweep completed: '
        '${result.operationsSucceeded} succeeded, ${result.operationsFailed} failed',
      );

      engine.dispose();
      return result.operationsFailed == 0;
    } catch (e, st) {
      effectiveLogger.error(
        'BackgroundSyncDispatcher: Headless sync error: $e',
        e,
        st,
      );
      return false;
    } finally {
      if (database == null) {
        await effectiveDb.close();
      }
    }
  }
}
