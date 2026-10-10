import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/result/result.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/repositories/task_repository.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';

/// Available conflict resolution strategies.
enum ConflictResolutionStrategy {
  /// Remote server state is authoritative. Overwrites local uncommitted changes with server state.
  ///
  /// Trade-offs:
  /// - (+) Prevents clobbering other users' changes. Guarantees eventual consistency.
  /// - (-) Local offline edits made concurrently with server edits are superseded.
  serverWins,

  /// Local client mutation overrides remote server state. Re-enqueues client payload with newer revision.
  ///
  /// Trade-offs:
  /// - (+) Preserves local user input without interruption.
  /// - (-) May overwrite concurrent updates made on other clients or backend.
  clientWins,

  /// Allows user to inspect both local and remote values and select field-by-field or custom values.
  manual,
}

/// Resolves conflicting data between local storage and remote server representations.
class ConflictResolver {
  ConflictResolver({
    required this._repository,
    this.defaultStrategy = ConflictResolutionStrategy.serverWins,
  });

  final TaskRepository _repository;
  final ConflictResolutionStrategy defaultStrategy;

  /// Resolves the specified [conflict] using [strategy].
  ///
  /// If [strategy] is [ConflictResolutionStrategy.manual], [manualTask] must be supplied.
  Future<Result<void>> resolve({
    required ConflictRecord conflict,
    ConflictResolutionStrategy? strategy,
    Task? manualTask,
  }) async {
    final chosenStrategy = strategy ?? defaultStrategy;

    switch (chosenStrategy) {
      case ConflictResolutionStrategy.serverWins:
        // Build task representing server's authoritative version
        final resolvedTask = Task(
          id: conflict.taskId,
          title: conflict.serverTitle,
          description: conflict.serverDescription,
          isCompleted: conflict.serverIsCompleted,
          createdAt: conflict.detectedAt,
          updatedAt: conflict.detectedAt,
          isDeleted: false,
          syncStatus: SyncStatus.synced,
          localRevision: conflict.serverRevision,
          remoteRevision: conflict.serverRevision,
        );
        return _repository.resolveConflict(conflict.taskId, resolvedTask);

      case ConflictResolutionStrategy.clientWins:
        // Use client state, but set revision higher than server revision so server accepts it
        final resolvedTask = Task(
          id: conflict.taskId,
          title: conflict.localTitle,
          description: conflict.localDescription,
          isCompleted: conflict.localIsCompleted,
          createdAt: conflict.detectedAt,
          updatedAt: conflict.detectedAt,
          isDeleted: false,
          syncStatus: SyncStatus.pending,
          localRevision: conflict.serverRevision + 1,
          remoteRevision: conflict.serverRevision,
        );
        return _repository.resolveConflict(conflict.taskId, resolvedTask);

      case ConflictResolutionStrategy.manual:
        if (manualTask == null) {
          return const Result.failure(
            ValidationFailure(
              'A manualTask must be provided when strategy is manual.',
            ),
          );
        }
        return _repository.resolveConflict(conflict.taskId, manualTask);
    }
  }
}
