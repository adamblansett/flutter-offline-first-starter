import 'package:flutter_offline_first_starter/core/result/result.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/repositories/task_repository.dart';
import 'package:flutter_offline_first_starter/sync/application/sync_engine.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_result.dart';

/// Application service that coordinates task domain operations with persistence and synchronization.
class TaskService {
  const TaskService({
    required this._repository,
    required this._syncEngine,
    required this._conflictResolver,
  });

  final TaskRepository _repository;
  final SyncEngine _syncEngine;
  final ConflictResolver _conflictResolver;

  /// Creates a new task locally and triggers a background sync pass.
  Future<Result<Task>> createTask({
    required String title,
    String? description,
    bool triggerSync = true,
  }) async {
    final result = await _repository.createTask(
      title: title,
      description: description,
    );
    if (result.isSuccess && triggerSync) {
      // Background attempt; local write is already confirmed
      unawaited(_syncEngine.sync());
    }
    return result;
  }

  /// Updates an existing task locally and triggers a background sync pass.
  Future<Result<Task>> updateTask(Task task, {bool triggerSync = true}) async {
    final result = await _repository.updateTask(task);
    if (result.isSuccess && triggerSync) {
      unawaited(_syncEngine.sync());
    }
    return result;
  }

  /// Toggles task completion state.
  Future<Result<Task>> toggleTaskCompletion(Task task) {
    return updateTask(task.copyWith(isCompleted: !task.isCompleted));
  }

  /// Deletes a task locally (tombstone) and triggers background sync.
  Future<Result<void>> deleteTask(String id, {bool triggerSync = true}) async {
    final result = await _repository.deleteTask(id);
    if (result.isSuccess && triggerSync) {
      unawaited(_syncEngine.sync());
    }
    return result;
  }

  /// Manually triggers a synchronization pass.
  Future<SyncResult> synchronize() {
    return _syncEngine.sync();
  }

  /// Resolves an active conflict using the specified strategy.
  Future<Result<void>> resolveConflict({
    required ConflictRecord conflict,
    ConflictResolutionStrategy strategy = ConflictResolutionStrategy.serverWins,
    Task? customTask,
  }) async {
    final result = await _conflictResolver.resolve(
      conflict: conflict,
      strategy: strategy,
      manualTask: customTask,
    );
    if (result.isSuccess) {
      unawaited(_syncEngine.sync());
    }
    return result;
  }
}

void unawaited(Future<void> future) {}
