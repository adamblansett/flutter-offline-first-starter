import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/result/result.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/repositories/task_repository.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_operation.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:uuid/uuid.dart';

/// Authoritative offline-first repository for tasks.
///
/// Guarantees:
/// 1. All user mutations are persisted immediately into SQLite.
/// 2. Mutations and queue operations are executed atomically in database transactions.
/// 3. Offline mutations are preserved across network interruptions and app restarts.
/// 4. Deleted records use tombstones until remote acknowledgment.
class OfflineFirstTaskRepository implements TaskRepository {
  OfflineFirstTaskRepository({
    required this._db,
    this._clock = const SystemClock(),
    this._uuid = const Uuid(),
  });

  final AppDatabase _db;
  final Clock _clock;
  final Uuid _uuid;

  @override
  Stream<List<Task>> watchTasks({bool includeDeleted = false}) {
    return _db.taskDao
        .watchAllTasks(includeDeleted: includeDeleted)
        .map((entries) => entries.map(_mapEntryToDomain).toList());
  }

  @override
  Future<List<Task>> getTasks({bool includeDeleted = false}) async {
    final entries = await _db.taskDao.getAllTasks(
      includeDeleted: includeDeleted,
    );
    return entries.map(_mapEntryToDomain).toList();
  }

  @override
  Future<Task?> getTaskById(String id) async {
    final entry = await _db.taskDao.getTaskById(id);
    return entry != null ? _mapEntryToDomain(entry) : null;
  }

  @override
  Future<Result<Task>> createTask({
    required String title,
    String? description,
  }) async {
    final now = _clock.now();
    final taskId = _uuid.v4();
    final operationId = _uuid.v4();
    final idempotencyKey = _uuid.v4();

    final task = Task(
      id: taskId,
      title: title.trim(),
      description: description?.trim().isEmpty ?? true
          ? null
          : description?.trim(),
      isCompleted: false,
      createdAt: now,
      updatedAt: now,
      isDeleted: false,
      syncStatus: SyncStatus.pending,
      localRevision: 1,
      remoteRevision: null,
    );

    final validationResult = task.validate();
    if (validationResult.isFailure) {
      return Result.failure(validationResult.failureOrNull!);
    }

    try {
      await _db.transaction(() async {
        // 1. Insert local task record
        await _db.taskDao.insertTask(
          TasksTableCompanion.insert(
            id: task.id,
            title: task.title,
            description: Value(task.description),
            isCompleted: const Value(false),
            createdAt: task.createdAt,
            updatedAt: task.updatedAt,
            isDeleted: const Value(false),
            syncStatus: const Value('pending'),
            localRevision: const Value(1),
            remoteRevision: const Value(null),
          ),
        );

        // 2. Enqueue sync operation atomically
        final dto = TaskDto.fromDomain(task);
        await _db.syncQueueDao.enqueue(
          SyncOperationsTableCompanion.insert(
            id: operationId,
            entityType: 'task',
            entityId: task.id,
            operationType: 'create',
            payload: jsonEncode(dto.toJson()),
            status: const Value('pending'),
            createdAt: now,
            updatedAt: now,
            idempotencyKey: idempotencyKey,
          ),
        );
      });

      return Result.success(task);
    } catch (e) {
      return Result.failure(
        DatabaseFailure('Failed to persist task locally: $e', cause: e),
      );
    }
  }

  @override
  Future<Result<Task>> updateTask(Task task) async {
    final validationResult = task.validate();
    if (validationResult.isFailure) {
      return Result.failure(validationResult.failureOrNull!);
    }

    final existing = await _db.taskDao.getTaskById(task.id);
    if (existing == null) {
      return const Result.failure(
        NotFoundFailure('Task not found for update.'),
      );
    }
    if (existing.isDeleted) {
      return const Result.failure(
        ValidationFailure('Cannot update a deleted task.'),
      );
    }

    final now = _clock.now();
    final newLocalRevision = task.localRevision + 1;
    final updatedTask = task.copyWith(
      updatedAt: now,
      localRevision: newLocalRevision,
      syncStatus: SyncStatus.pending,
    );

    final operationId = _uuid.v4();
    final idempotencyKey = _uuid.v4();

    try {
      await _db.transaction(() async {
        // 1. Persist local update
        await _db.taskDao.updateTaskEntry(
          TasksTableCompanion(
            id: Value(updatedTask.id),
            title: Value(updatedTask.title),
            description: Value(updatedTask.description),
            isCompleted: Value(updatedTask.isCompleted),
            updatedAt: Value(updatedTask.updatedAt),
            syncStatus: const Value('pending'),
            localRevision: Value(newLocalRevision),
          ),
        );

        // 2. Check for coalescing opportunities:
        // If there is an existing pending create/update that has not left the client yet,
        // we update that pending operation's payload with latest fields and assign a new idempotency key.
        final latestPending = await _db.syncQueueDao.getLatestPendingForEntity(
          task.id,
        );
        final dto = TaskDto.fromDomain(updatedTask);

        if (latestPending != null && latestPending.status == 'pending') {
          if (latestPending.operationType == 'create' ||
              latestPending.operationType == 'update') {
            await _db.syncQueueDao.updatePendingPayload(
              latestPending.id,
              payload: jsonEncode(dto.toJson()),
              updatedAt: now,
              idempotencyKey: idempotencyKey,
            );
            return;
          }
        }

        // Otherwise enqueue an update operation
        await _db.syncQueueDao.enqueue(
          SyncOperationsTableCompanion.insert(
            id: operationId,
            entityType: 'task',
            entityId: task.id,
            operationType: 'update',
            payload: jsonEncode(dto.toJson()),
            status: const Value('pending'),
            createdAt: now,
            updatedAt: now,
            idempotencyKey: idempotencyKey,
          ),
        );
      });

      return Result.success(updatedTask);
    } catch (e) {
      return Result.failure(
        DatabaseFailure('Failed to update task locally: $e', cause: e),
      );
    }
  }

  @override
  Future<Result<void>> deleteTask(String id) async {
    final existing = await _db.taskDao.getTaskById(id);
    if (existing == null) {
      return const Result.failure(
        NotFoundFailure('Task not found for deletion.'),
      );
    }

    if (existing.isDeleted) {
      // Idempotent: task is already tombstoned
      return const Result.success(null);
    }

    final now = _clock.now();
    final operationId = _uuid.v4();
    final idempotencyKey = _uuid.v4();

    try {
      await _db.transaction(() async {
        // If the task was never sent to the server (remoteRevision is null),
        // we can safely purge all queued operations for this task and delete it immediately locally
        // without bothering the server.
        if (existing.remoteRevision == null) {
          await _db.syncQueueDao.deleteOperationsForEntity(id);
          await _db.taskDao.purgeTask(id);
          return;
        }

        // Otherwise, remove any pending/failed operations for this entity since deletion supersedes them
        await (_db.delete(_db.syncOperationsTable)..where(
              (o) =>
                  o.entityId.equals(id) &
                  (o.status.equals('pending') | o.status.equals('failed')),
            ))
            .go();

        // Mark tombstone locally and enqueue a delete operation
        await _db.taskDao.softDeleteTask(id, now);

        final deletePayload = {
          'id': id,
          'revision': existing.remoteRevision ?? existing.localRevision,
        };

        await _db.syncQueueDao.enqueue(
          SyncOperationsTableCompanion.insert(
            id: operationId,
            entityType: 'task',
            entityId: id,
            operationType: 'delete',
            payload: jsonEncode(deletePayload),
            status: const Value('pending'),
            createdAt: now,
            updatedAt: now,
            idempotencyKey: idempotencyKey,
          ),
        );
      });

      return const Result.success(null);
    } catch (e) {
      return Result.failure(
        DatabaseFailure('Failed to delete task locally: $e', cause: e),
      );
    }
  }

  @override
  Future<Result<void>> resolveConflict(String taskId, Task resolvedTask) async {
    final now = _clock.now();
    final operationId = _uuid.v4();
    final idempotencyKey = _uuid.v4();

    try {
      await _db.transaction(() async {
        // 1. Mark conflict records resolved
        await _db.conflictDao.markResolvedForTask(taskId);

        // 2. Clear prior conflicted sync operations for this entity
        await _db.syncQueueDao.clearConflictedOperationsForEntity(taskId);

        if (resolvedTask.syncStatus == SyncStatus.synced) {
          // Server-Wins: Update local task to match server's authoritative state.
          // No outbound sync operation is needed because the server already has this state.
          await _db.taskDao.updateTaskEntry(
            TasksTableCompanion(
              id: Value(taskId),
              title: Value(resolvedTask.title),
              description: Value(resolvedTask.description),
              isCompleted: Value(resolvedTask.isCompleted),
              updatedAt: Value(now),
              syncStatus: const Value('synced'),
              localRevision: Value(
                resolvedTask.remoteRevision ?? resolvedTask.localRevision,
              ),
              remoteRevision: Value(resolvedTask.remoteRevision),
            ),
          );
        } else {
          // Client-Wins or Manual with edits: Update locally and enqueue outbound update.
          await _db.taskDao.updateTaskEntry(
            TasksTableCompanion(
              id: Value(taskId),
              title: Value(resolvedTask.title),
              description: Value(resolvedTask.description),
              isCompleted: Value(resolvedTask.isCompleted),
              updatedAt: Value(now),
              syncStatus: const Value('pending'),
              localRevision: Value(resolvedTask.localRevision + 1),
              remoteRevision: Value(resolvedTask.remoteRevision),
            ),
          );

          final dto = TaskDto.fromDomain(
            resolvedTask.copyWith(
              localRevision: resolvedTask.localRevision + 1,
            ),
          );

          await _db.syncQueueDao.enqueue(
            SyncOperationsTableCompanion.insert(
              id: operationId,
              entityType: 'task',
              entityId: taskId,
              operationType: 'update',
              payload: jsonEncode(dto.toJson()),
              status: const Value('pending'),
              createdAt: now,
              updatedAt: now,
              idempotencyKey: idempotencyKey,
            ),
          );
        }
      });

      return const Result.success(null);
    } catch (e) {
      return Result.failure(
        DatabaseFailure('Failed to resolve conflict: $e', cause: e),
      );
    }
  }

  @override
  Future<int> applyInboundRemoteChanges(List<TaskDto> remoteTasks) async {
    final now = _clock.now();
    var appliedCount = 0;

    await _db.transaction(() async {
      for (final remote in remoteTasks) {
        final existing = await _db.taskDao.getTaskById(remote.id);

        if (existing == null) {
          if (!remote.isDeleted) {
            await _db.taskDao.insertTask(
              TasksTableCompanion.insert(
                id: remote.id,
                title: remote.title,
                description: Value(remote.description),
                isCompleted: Value(remote.isCompleted),
                createdAt: remote.createdAt,
                updatedAt: remote.updatedAt,
                isDeleted: const Value(false),
                syncStatus: const Value('synced'),
                localRevision: Value(remote.revision),
                remoteRevision: Value(remote.revision),
              ),
            );
            appliedCount++;
          }
          continue;
        }

        // Check if there are active pending or in-flight local operations for this task
        final hasActiveLocalOps = await _db.syncQueueDao
            .hasRemainingPendingOrInFlight(remote.id);
        if (hasActiveLocalOps) {
          if (existing.remoteRevision != null &&
              remote.revision > existing.remoteRevision!) {
            final conflictRecord = ConflictRecord(
              id: _uuid.v4(),
              taskId: remote.id,
              operationId: _uuid.v4(),
              localTitle: existing.title,
              localDescription: existing.description,
              localIsCompleted: existing.isCompleted,
              localRevision: existing.localRevision,
              serverTitle: remote.title,
              serverDescription: remote.description,
              serverIsCompleted: remote.isCompleted,
              serverRevision: remote.revision,
              detectedAt: now,
            );
            await recordConflict(conflictRecord);
          }
          continue;
        }

        // No uncommitted local edits: apply authoritative remote change
        if (remote.isDeleted) {
          await _db.taskDao.purgeTask(remote.id);
          appliedCount++;
        } else if ((existing.remoteRevision ?? 0) < remote.revision) {
          await _db.taskDao.updateTaskEntry(
            TasksTableCompanion(
              id: Value(remote.id),
              title: Value(remote.title),
              description: Value(remote.description),
              isCompleted: Value(remote.isCompleted),
              updatedAt: Value(remote.updatedAt),
              isDeleted: const Value(false),
              syncStatus: const Value('synced'),
              localRevision: Value(remote.revision),
              remoteRevision: Value(remote.revision),
            ),
          );
          appliedCount++;
        }
      }
    });

    return appliedCount;
  }

  @override
  Future<List<SyncOperation>> getPendingOperations({int limit = 50}) async {
    final now = _clock.now();
    final entries = await _db.syncQueueDao.getPendingOperations(
      limit: limit,
      eligibleBefore: now,
    );
    return entries.map(_mapSyncOpEntryToDomain).toList();
  }

  @override
  Future<void> markOperationInFlight(String operationId) async {
    final now = _clock.now();
    await _db.transaction(() async {
      await _db.syncQueueDao.markInFlight(operationId, now);
      final op = await (_db.select(
        _db.syncOperationsTable,
      )..where((o) => o.id.equals(operationId))).getSingleOrNull();
      if (op != null) {
        await (_db.update(_db.tasksTable)
              ..where((t) => t.id.equals(op.entityId)))
            .write(const TasksTableCompanion(syncStatus: Value('syncing')));
      }
    });
  }

  @override
  Future<void> markOperationSuccess(
    String operationId, {
    int? newRemoteRevision,
  }) async {
    final now = _clock.now();
    await _db.transaction(() async {
      final op = await (_db.select(
        _db.syncOperationsTable,
      )..where((o) => o.id.equals(operationId))).getSingleOrNull();

      if (op == null) return;

      await _db.syncQueueDao.markCompleted(operationId, now);

      if (op.operationType == 'delete') {
        // Acknowledged tombstone: purge immediately from SQLite
        await _db.taskDao.purgeTask(op.entityId);
      } else {
        // Check if there are remaining pending or in-flight operations for this entity
        final hasRemaining = await _db.syncQueueDao
            .hasRemainingPendingOrInFlight(
              op.entityId,
              excludeOperationId: operationId,
            );

        await (_db.update(
          _db.tasksTable,
        )..where((t) => t.id.equals(op.entityId))).write(
          TasksTableCompanion(
            syncStatus: Value(hasRemaining ? 'pending' : 'synced'),
            remoteRevision: Value(newRemoteRevision),
          ),
        );
      }
    });
  }

  @override
  Future<void> markOperationFailed(
    String operationId, {
    required String error,
    required bool isRetryable,
    DateTime? nextRetryAt,
  }) async {
    final now = _clock.now();
    await _db.transaction(() async {
      final op = await (_db.select(
        _db.syncOperationsTable,
      )..where((o) => o.id.equals(operationId))).getSingleOrNull();

      if (op == null) return;

      await _db.syncQueueDao.markFailed(
        operationId,
        error: error,
        isRetryable: isRetryable,
        nextRetryAt: nextRetryAt,
        updatedAt: now,
      );

      await (_db.update(_db.tasksTable)..where((t) => t.id.equals(op.entityId)))
          .write(const TasksTableCompanion(syncStatus: Value('failed')));
    });
  }

  @override
  Future<void> recordConflict(ConflictRecord conflict) async {
    await _db.transaction(() async {
      await _db.conflictDao.insertConflict(
        ConflictsTableCompanion.insert(
          id: conflict.id,
          taskId: conflict.taskId,
          operationId: conflict.operationId,
          localTitle: conflict.localTitle,
          localDescription: Value(conflict.localDescription),
          localIsCompleted: conflict.localIsCompleted,
          localRevision: conflict.localRevision,
          serverTitle: conflict.serverTitle,
          serverDescription: Value(conflict.serverDescription),
          serverIsCompleted: conflict.serverIsCompleted,
          serverRevision: conflict.serverRevision,
          detectedAt: conflict.detectedAt,
          isResolved: const Value(false),
        ),
      );

      await _db.syncQueueDao.markConflict(
        conflict.operationId,
        conflict.detectedAt,
      );

      await (_db.update(_db.tasksTable)
            ..where((t) => t.id.equals(conflict.taskId)))
          .write(const TasksTableCompanion(syncStatus: Value('conflict')));
    });
  }

  @override
  Future<void> recoverOrphanedInFlightOperations() async {
    final now = _clock.now();
    await _db.transaction(() async {
      await _db.syncQueueDao.recoverOrphanedInFlightOperations(now);
      await (_db.update(_db.tasksTable)
            ..where((t) => t.syncStatus.equals('syncing')))
          .write(const TasksTableCompanion(syncStatus: Value('pending')));
    });
  }

  @override
  Future<void> purgeAcknowledgedTombstones() async {
    await _db.taskDao.purgeAcknowledgedTombstones();
  }

  @override
  Stream<List<ConflictRecord>> watchConflicts() {
    return _db.conflictDao.watchUnresolvedConflicts().map(
      (entries) => entries.map(_mapConflictEntryToDomain).toList(),
    );
  }

  @override
  Stream<int> watchPendingOperationsCount() {
    return _db.syncQueueDao.watchPendingCount();
  }

  @override
  Stream<int> watchFailedOperationsCount() {
    return _db.syncQueueDao.watchFailedCount();
  }

  // --- Entity mappers ---

  Task _mapEntryToDomain(TaskEntry entry) {
    return Task(
      id: entry.id,
      title: entry.title,
      description: entry.description,
      isCompleted: entry.isCompleted,
      createdAt: entry.createdAt,
      updatedAt: entry.updatedAt,
      isDeleted: entry.isDeleted,
      syncStatus: SyncStatus.values.firstWhere(
        (s) => s.name == entry.syncStatus,
        orElse: () => SyncStatus.pending,
      ),
      localRevision: entry.localRevision,
      remoteRevision: entry.remoteRevision,
    );
  }

  SyncOperation _mapSyncOpEntryToDomain(SyncOperationEntry entry) {
    final dynamic decoded = jsonDecode(entry.payload);
    final payload = decoded is Map<String, dynamic>
        ? decoded
        : <String, dynamic>{};

    return SyncOperation(
      id: entry.id,
      entityType: entry.entityType,
      entityId: entry.entityId,
      operationType: SyncOperationType.fromString(entry.operationType),
      payload: payload,
      status: SyncOperationStatus.fromString(entry.status),
      createdAt: entry.createdAt,
      updatedAt: entry.updatedAt,
      retryCount: entry.retryCount,
      maxRetries: entry.maxRetries,
      nextRetryAt: entry.nextRetryAt,
      lastError: entry.lastError,
      isRetryable: entry.isRetryable,
      idempotencyKey: entry.idempotencyKey,
      dependsOnOperationId: entry.dependsOnOperationId,
    );
  }

  ConflictRecord _mapConflictEntryToDomain(ConflictEntry entry) {
    return ConflictRecord(
      id: entry.id,
      taskId: entry.taskId,
      operationId: entry.operationId,
      localTitle: entry.localTitle,
      localDescription: entry.localDescription,
      localIsCompleted: entry.localIsCompleted,
      localRevision: entry.localRevision,
      serverTitle: entry.serverTitle,
      serverDescription: entry.serverDescription,
      serverIsCompleted: entry.serverIsCompleted,
      serverRevision: entry.serverRevision,
      detectedAt: entry.detectedAt,
      isResolved: entry.isResolved,
    );
  }
}
