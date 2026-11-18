import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/result/result.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/repositories/task_repository.dart';
import 'package:flutter_offline_first_starter/sync/domain/field_merger.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';

/// Available conflict resolution strategies.
enum ConflictResolutionStrategy {
  /// Remote server state is authoritative. Overwrites local uncommitted changes with server state.
  serverWins,

  /// Local client mutation overrides remote server state. Re-enqueues client payload with newer revision.
  clientWins,

  /// Allows user to inspect both local and remote values and select field-by-field or custom values.
  manual,

  /// Performs field-level merging of non-overlapping changes across local and remote revisions.
  fieldLevelMerge,
}

/// Resolves conflicting data between local storage and remote server representations.
class ConflictResolver {
  ConflictResolver({
    required this._repository,
    this.defaultStrategy = ConflictResolutionStrategy.serverWins,
    this.fieldLevelMerger = const FieldLevelMerger(),
  });

  final TaskRepository _repository;
  final ConflictResolutionStrategy defaultStrategy;
  final FieldLevelMerger fieldLevelMerger;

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

      case ConflictResolutionStrategy.fieldLevelMerge:
        final baseTask = await _repository.getTaskById(conflict.taskId);
        final mergeResult = fieldLevelMerger.merge(
          conflict: conflict,
          baseTitle: baseTask?.title,
          baseDescription: baseTask?.description,
          baseIsCompleted: baseTask?.isCompleted,
        );
        return _repository.resolveConflict(
          conflict.taskId,
          mergeResult.mergedTask,
        );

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
