import 'package:flutter_offline_first_starter/core/result/result.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_operation.dart';

/// Contract for task data access, offline persistence, and synchronization status tracking.
///
/// This domain interface does not depend on Flutter, Riverpod, Drift, or HTTP clients.
abstract class TaskRepository {
  /// Reactive stream of tasks from the authoritative local store.
  Stream<List<Task>> watchTasks({bool includeDeleted = false});

  /// Retrieves all tasks currently persisted locally.
  Future<List<Task>> getTasks({bool includeDeleted = false});

  /// Retrieves a single task by its unique identifier.
  Future<Task?> getTaskById(String id);

  /// Persists a new task locally and enqueues a sync operation transactionally.
  Future<Result<Task>> createTask({required String title, String? description});

  /// Persists task edits locally, increments local revision, and enqueues sync transactionally.
  Future<Result<Task>> updateTask(Task task);

  /// Marks a task with a deletion tombstone locally and enqueues a delete sync operation transactionally.
  Future<Result<void>> deleteTask(String id);

  /// Resolves an existing conflict by writing the chosen task state and clearing the conflict record.
  Future<Result<void>> resolveConflict(String taskId, Task resolvedTask);

  /// Applies inbound changes pulled from the server into local storage,
  /// skipping or flagging conflicts for records with uncommitted local modifications.
  Future<int> applyInboundRemoteChanges(List<TaskDto> remoteTasks);

  /// Fetches pending synchronization operations eligible for remote transmission.
  Future<List<SyncOperation>> getPendingOperations({int limit = 50});

  /// Marks an operation as currently in-flight to prevent duplicate transmissions.
  Future<void> markOperationInFlight(String operationId);

  /// Atomically marks a synchronization operation as successful and updates entity remote revision.
  Future<void> markOperationSuccess(
    String operationId, {
    int? newRemoteRevision,
  });

  /// Records a synchronization failure and schedules backoff retry if retryable.
  Future<void> markOperationFailed(
    String operationId, {
    required String error,
    required bool isRetryable,
    DateTime? nextRetryAt,
  });

  /// Records a detected conflict and updates the task and sync operation status.
  Future<void> recordConflict(ConflictRecord conflict);

  /// Recovers any operations left in `inFlight` state following an unexpected crash or restart.
  Future<void> recoverOrphanedInFlightOperations();

  /// Permanently removes tombstones that have been acknowledged by the remote server.
  Future<void> purgeAcknowledgedTombstones();

  /// Watches the list of unresolved conflict records.
  Stream<List<ConflictRecord>> watchConflicts();

  /// Watches the count of pending synchronization operations.
  Stream<int> watchPendingOperationsCount();

  /// Watches the count of failed synchronization operations.
  Stream<int> watchFailedOperationsCount();
}
