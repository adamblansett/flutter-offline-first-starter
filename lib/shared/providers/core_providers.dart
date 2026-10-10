import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/logging/app_logger.dart';
import 'package:flutter_offline_first_starter/core/network/api_client.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/network/network_info.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/repositories/task_repository.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/repositories/offline_first_task_repository.dart';
import 'package:flutter_offline_first_starter/sync/application/sync_engine.dart';
import 'package:flutter_offline_first_starter/sync/domain/backoff_strategy.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Provides the authoritative local SQLite database.
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

/// Provides system or test clock abstraction.
final clockProvider = Provider<Clock>((ref) {
  return const SystemClock();
});

/// Provides privacy-safe application logger.
final loggerProvider = Provider<AppLogger>((ref) {
  return const SafeConsoleLogger();
});

/// Provides connectivity monitoring abstraction.
final connectivityMonitorProvider = Provider<ConnectivityMonitor>((ref) {
  final monitor = SystemConnectivityMonitor();
  ref.onDispose(monitor.dispose);
  return monitor;
});

/// Provides the remote API client. Defaults to the deterministic fake backend
/// so that developers and tests can run instantly out of the box.
final remoteApiClientProvider = Provider<RemoteApiClient>((ref) {
  return FakeRemoteApiClient();
});

/// Provides the backoff strategy for sync retries.
final backoffStrategyProvider = Provider<BackoffStrategy>((ref) {
  return const ExponentialBackoffStrategy();
});

/// Provides the offline-first task repository.
final taskRepositoryProvider = Provider<TaskRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final clock = ref.watch(clockProvider);
  return OfflineFirstTaskRepository(db: db, clock: clock);
});

/// Provides the conflict resolution service.
final conflictResolverProvider = Provider<ConflictResolver>((ref) {
  final repository = ref.watch(taskRepositoryProvider);
  return ConflictResolver(repository: repository);
});

/// Provides the core synchronization engine.
final syncEngineProvider = Provider<SyncEngine>((ref) {
  final repository = ref.watch(taskRepositoryProvider);
  final apiClient = ref.watch(remoteApiClientProvider);
  final conflictResolver = ref.watch(conflictResolverProvider);
  final connectivity = ref.watch(connectivityMonitorProvider);
  final backoff = ref.watch(backoffStrategyProvider);
  final clock = ref.watch(clockProvider);
  final logger = ref.watch(loggerProvider);

  final engine = SyncEngine(
    repository: repository,
    apiClient: apiClient,
    conflictResolver: conflictResolver,
    connectivityMonitor: connectivity,
    backoffStrategy: backoff,
    clock: clock,
    logger: logger,
  );

  ref.onDispose(engine.dispose);
  return engine;
});
