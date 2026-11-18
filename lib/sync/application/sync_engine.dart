import 'dart:async';

import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/logging/app_logger.dart';
import 'package:flutter_offline_first_starter/core/network/api_client.dart';
import 'package:flutter_offline_first_starter/core/network/network_info.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/repositories/task_repository.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:flutter_offline_first_starter/sync/domain/backoff_strategy.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/batch_sync.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_operation.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_result.dart';
import 'package:flutter_offline_first_starter/sync/infrastructure/sync_checkpoint_dao.dart';
import 'package:uuid/uuid.dart';

/// Modular Synchronization Engine coordinating offline mutations with remote services.
///
/// Principles:
/// - Single-flight lock prevents concurrent synchronization sweeps.
/// - Handles partial batch failures gracefully.
/// - Retries use exponential backoff and bounded attempt counters.
/// - Detects conflicts via server revision mismatches.
/// - Reports observability diagnostics to the application.
class SyncEngine {
  SyncEngine({
    required this._repository,
    required this._apiClient,
    required this._conflictResolver,
    this._connectivityMonitor,
    this._checkpointDao,
    this._backoffStrategy = const ExponentialBackoffStrategy(),
    this._clock = const SystemClock(),
    this._logger,
    this._uuid = const Uuid(),
    this.autoResolveConflicts = false,
  }) {
    _initConnectivityListener();
  }

  final TaskRepository _repository;
  final RemoteApiClient _apiClient;
  final ConflictResolver _conflictResolver;
  final ConnectivityMonitor? _connectivityMonitor;
  final SyncCheckpointDao? _checkpointDao;
  final BackoffStrategy _backoffStrategy;
  final Clock _clock;
  final AppLogger? _logger;
  final Uuid _uuid;
  final bool autoResolveConflicts;

  bool _isSyncing = false;
  bool _isDisposed = false;
  Future<SyncResult>? _activeSyncFuture;
  StreamSubscription<bool>? _connectivitySubscription;

  SyncDiagnostics _diagnostics = const SyncDiagnostics();
  final _diagnosticsController = StreamController<SyncDiagnostics>.broadcast();

  Stream<SyncDiagnostics> get diagnosticsStream =>
      _diagnosticsController.stream;
  SyncDiagnostics get currentDiagnostics => _diagnostics;
  bool get isSyncing => _isSyncing;

  void _initConnectivityListener() {
    if (_connectivityMonitor == null) return;

    _connectivitySubscription = _connectivityMonitor.onConnectivityChanged
        .listen((isConnected) {
          if (isConnected && !_isSyncing) {
            _logger?.info(
              'Network connectivity restored. Triggering automatic sync.',
            );
            // Unawaited background sync trigger
            sync();
          }
        });
  }

  void _updateDiagnostics(
    SyncDiagnostics Function(SyncDiagnostics prev) update,
  ) {
    _diagnostics = update(_diagnostics);
    if (!_diagnosticsController.isClosed) {
      _diagnosticsController.add(_diagnostics);
    }
  }

  /// Initiates a synchronization sweep.
  ///
  /// If a synchronization pass is already running, returns the in-flight [Future]
  /// to prevent overlapping runs.
  Future<SyncResult> sync({int batchSize = 25}) {
    if (_isSyncing && _activeSyncFuture != null) {
      _logger?.debug('Sync already in flight. Joining existing execution.');
      return _activeSyncFuture!;
    }

    _isSyncing = true;
    _updateDiagnostics(
      (d) => d.copyWith(isSyncing: true, lastSyncAttempt: _clock.now()),
    );

    final future = _executeSync(batchSize).whenComplete(() {
      _isSyncing = false;
      _activeSyncFuture = null;
      _updateDiagnostics((d) => d.copyWith(isSyncing: false));
    });

    _activeSyncFuture = future;
    return future;
  }

  Future<SyncResult> _executeSync(int batchSize) async {
    final now = _clock.now();
    _logger?.info('SyncEngine: Starting synchronization cycle at $now');

    // 1. Crash recovery: reset any operations left in 'in_flight' back to 'pending'
    await _repository.recoverOrphanedInFlightOperations();

    // 2. Fetch pending batch
    final operations = await _repository.getPendingOperations(limit: batchSize);

    if (operations.isEmpty) {
      _logger?.info('SyncEngine: No pending operations to synchronize.');
      final emptyResult = SyncResult.empty(timestamp: now);
      _updateDiagnostics(
        (d) => d.copyWith(
          lastSuccessfulSync: now,
          lastErrorCategory: null,
          clearLastError: true,
        ),
      );
      return emptyResult;
    }

    _logger?.info(
      'SyncEngine: Processing ${operations.length} pending operation(s).',
    );

    int succeeded = 0;
    int failed = 0;
    int conflicts = 0;
    String? lastErrorMsg;

    for (final op in operations) {
      if (_isDisposed) break;
      await _repository.markOperationInFlight(op.id);

      try {
        await _processOperation(op);
        succeeded++;
      } on ConflictFailure catch (e) {
        conflicts++;
        lastErrorMsg = 'Conflict on ${op.entityId}: ${e.message}';
        _logger?.warning('SyncEngine: Conflict encountered: $lastErrorMsg');

        final conflictRecord = ConflictRecord(
          id: _uuid.v4(),
          taskId: op.entityId,
          operationId: op.id,
          localTitle: op.payload['title'] as String? ?? 'Untitled',
          localDescription: op.payload['description'] as String?,
          localIsCompleted: op.payload['is_completed'] as bool? ?? false,
          localRevision: op.payload['revision'] as int? ?? 1,
          serverTitle: e.remoteData?['title'] as String? ?? 'Server Version',
          serverDescription: e.remoteData?['description'] as String?,
          serverIsCompleted: e.remoteData?['is_completed'] as bool? ?? false,
          serverRevision: e.serverVersion ?? 2,
          detectedAt: _clock.now(),
          isResolved: false,
        );

        await _repository.recordConflict(conflictRecord);

        if (autoResolveConflicts) {
          _logger?.info(
            'SyncEngine: Auto-resolving conflict with default strategy.',
          );
          await _conflictResolver.resolve(conflict: conflictRecord);
        }
      } on AppFailure catch (e) {
        failed++;
        lastErrorMsg = e.message;
        final isRetryable = switch (e) {
          NetworkFailure(isRetryable: final retry) => retry,
          PermanentSyncFailure() => false,
          ValidationFailure() => false,
          NotFoundFailure() => false,
          _ => true,
        };

        final nextAttempt = op.retryCount + 1;
        final shouldRetry = isRetryable && nextAttempt < op.maxRetries;
        final delay = shouldRetry
            ? _backoffStrategy.calculateDelay(nextAttempt)
            : null;
        final nextRetryAt = delay != null ? _clock.now().add(delay) : null;

        _logger?.error(
          'SyncEngine: Operation ${op.id} failed (${shouldRetry ? "retry in $delay" : "permanent failure"}): $lastErrorMsg',
        );

        await _repository.markOperationFailed(
          op.id,
          error: lastErrorMsg,
          isRetryable: shouldRetry,
          nextRetryAt: nextRetryAt,
        );
      } catch (e, st) {
        failed++;
        lastErrorMsg = e.toString();
        _logger?.error(
          'SyncEngine: Unexpected error processing ${op.id}: $lastErrorMsg',
          e,
          st,
        );

        final nextAttempt = op.retryCount + 1;
        final shouldRetry = nextAttempt < op.maxRetries;
        final delay = shouldRetry
            ? _backoffStrategy.calculateDelay(nextAttempt)
            : null;
        final nextRetryAt = delay != null ? _clock.now().add(delay) : null;

        await _repository.markOperationFailed(
          op.id,
          error: lastErrorMsg,
          isRetryable: shouldRetry,
          nextRetryAt: nextRetryAt,
        );
      }
    }

    // Clean up acknowledged tombstones
    await _repository.purgeAcknowledgedTombstones();

    final result = SyncResult(
      operationsProcessed: operations.length,
      operationsSucceeded: succeeded,
      operationsFailed: failed,
      conflictsDetected: conflicts,
      timestamp: now,
      sanitizedError: lastErrorMsg,
    );

    _updateDiagnostics(
      (d) => d.copyWith(
        lastSuccessfulSync: succeeded > 0 ? _clock.now() : d.lastSuccessfulSync,
        totalProcessedCount: d.totalProcessedCount + operations.length,
        lastErrorCategory: lastErrorMsg,
        clearLastError: lastErrorMsg == null,
      ),
    );

    _logger?.info('SyncEngine: Cycle finished. $result');
    return result;
  }

  Future<void> _processOperation(SyncOperation op) async {
    switch (op.operationType) {
      case SyncOperationType.create:
        final dto = TaskDto.fromJson(op.payload);
        final acknowledged = await _apiClient.createTask(
          dto,
          idempotencyKey: op.idempotencyKey,
        );
        await _repository.markOperationSuccess(
          op.id,
          newRemoteRevision: acknowledged.revision,
        );

      case SyncOperationType.update:
        final dto = TaskDto.fromJson(op.payload);
        final acknowledged = await _apiClient.updateTask(
          dto,
          idempotencyKey: op.idempotencyKey,
        );
        await _repository.markOperationSuccess(
          op.id,
          newRemoteRevision: acknowledged.revision,
        );

      case SyncOperationType.delete:
        final expectedRevision = op.payload['revision'] as int?;
        await _apiClient.deleteTask(
          op.entityId,
          expectedRevision: expectedRevision,
          idempotencyKey: op.idempotencyKey,
        );
        await _repository.markOperationSuccess(op.id);
    }
  }

  /// Synchronizes pending operations in a single bulk HTTP request, reducing cellular radio wakeups.
  Future<SyncResult> syncBatch({int batchSize = 50}) async {
    if (_isSyncing) {
      return _activeSyncFuture ?? Future.value(SyncResult.empty());
    }

    _isSyncing = true;
    _updateDiagnostics((d) => d.copyWith(isSyncing: true));

    final syncFuture = _executeBatchSync(batchSize: batchSize);
    _activeSyncFuture = syncFuture;

    try {
      return await syncFuture;
    } finally {
      _isSyncing = false;
      _activeSyncFuture = null;
      _updateDiagnostics((d) => d.copyWith(isSyncing: false));
    }
  }

  Future<SyncResult> _executeBatchSync({required int batchSize}) async {
    final now = _clock.now();
    await _repository.recoverOrphanedInFlightOperations();

    final operations = await _repository.getPendingOperations(limit: batchSize);
    if (operations.isEmpty) {
      await _repository.purgeAcknowledgedTombstones();
      return SyncResult.empty(timestamp: now);
    }

    for (final op in operations) {
      await _repository.markOperationInFlight(op.id);
    }

    final batchItems = operations.map((op) {
      final revision = op.payload['revision'] as int?;
      return BatchOperationItem.fromSyncOperation(op, revision: revision);
    }).toList();

    final request = BatchSyncRequest(
      batchId: _uuid.v4(),
      operations: batchItems,
    );

    int succeeded = 0;
    int failed = 0;
    int conflicts = 0;
    String? lastErrorMsg;

    try {
      final response = await _apiClient.syncBatch(request);

      for (final result in response.results) {
        final op = operations.firstWhere(
          (o) => o.id == result.operationId,
          orElse: () => operations.first,
        );

        if (result.isSuccess) {
          succeeded++;
          await _repository.markOperationSuccess(
            result.operationId,
            newRemoteRevision: result.serverRevision,
          );
        } else if (result.isConflict) {
          conflicts++;
          final conflictRecord = ConflictRecord(
            id: _uuid.v4(),
            taskId: result.entityId,
            operationId: result.operationId,
            localTitle: op.payload['title'] as String? ?? 'Local Title',
            localDescription: op.payload['description'] as String?,
            localIsCompleted: op.payload['is_completed'] as bool? ?? false,
            localRevision: op.payload['revision'] as int? ?? 1,
            serverTitle:
                result.conflictData?['title'] as String? ?? 'Server Title',
            serverDescription: result.conflictData?['description'] as String?,
            serverIsCompleted:
                result.conflictData?['is_completed'] as bool? ?? false,
            serverRevision: result.serverRevision ?? 2,
            detectedAt: _clock.now(),
            isResolved: false,
          );
          await _repository.recordConflict(conflictRecord);
          if (autoResolveConflicts) {
            await _conflictResolver.resolve(conflict: conflictRecord);
          }
        } else {
          failed++;
          lastErrorMsg = result.error ?? 'Batch operation failed';
          await _repository.markOperationFailed(
            result.operationId,
            error: lastErrorMsg,
            isRetryable: true,
          );
        }
      }
    } catch (e) {
      failed = operations.length;
      lastErrorMsg = e.toString();
      for (final op in operations) {
        await _repository.markOperationFailed(
          op.id,
          error: lastErrorMsg,
          isRetryable: true,
        );
      }
    }

    await _repository.purgeAcknowledgedTombstones();

    final result = SyncResult(
      operationsProcessed: operations.length,
      operationsSucceeded: succeeded,
      operationsFailed: failed,
      conflictsDetected: conflicts,
      timestamp: now,
      sanitizedError: lastErrorMsg,
    );

    _updateDiagnostics(
      (d) => d.copyWith(
        lastSuccessfulSync: succeeded > 0 ? _clock.now() : d.lastSuccessfulSync,
        totalProcessedCount: d.totalProcessedCount + operations.length,
        lastErrorCategory: lastErrorMsg,
        clearLastError: lastErrorMsg == null,
      ),
    );

    return result;
  }

  /// Pulls delta updates from the server using high-water mark cursors and reconciles them locally.
  Future<int> pullDeltaChanges({
    String collection = 'task',
    int limit = 50,
  }) async {
    if (_checkpointDao == null) {
      final tasks = await _apiClient.fetchTasks();
      return _repository.applyInboundRemoteChanges(tasks);
    }

    final checkpoint = await _checkpointDao.getCheckpoint(collection);
    final page = await _apiClient.fetchDelta(
      collection: collection,
      cursor: checkpoint?.lastCursor,
      limit: limit,
    );

    final applied = await _repository.applyInboundRemoteChanges(page.items);
    await _checkpointDao.saveCheckpoint(
      collection,
      cursor: page.nextCursor,
      lastSyncAt: _clock.now(),
    );

    return applied;
  }

  /// Disposes subscriptions and controllers cleanly.
  void dispose() {
    _isDisposed = true;
    _connectivitySubscription?.cancel();
    _diagnosticsController.close();
  }
}
