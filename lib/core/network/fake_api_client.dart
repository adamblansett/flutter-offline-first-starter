import 'dart:async';

import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/network/api_client.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';

/// Deterministic, in-memory fake implementation of [RemoteApiClient] for development,
/// UI demonstrations, and automated testing without real network services.
class FakeRemoteApiClient implements RemoteApiClient {
  FakeRemoteApiClient({
    this.latency = Duration.zero,
    this.isOffline = false,
    this.simulateServerError = false,
    this.simulateConflict = false,
    this.simulateTimeout = false,
  });

  Duration latency;
  bool isOffline;
  bool simulateServerError;
  bool simulateConflict;
  bool simulateTimeout;

  final Map<String, TaskDto> _remoteStorage = {};
  final List<String> requestHistory = [];
  int requestCount = 0;

  final Set<String> failingEntityIds = {};

  /// Seeds initial tasks into the fake remote database.
  void seed(List<TaskDto> tasks) {
    for (final task in tasks) {
      _remoteStorage[task.id] = task;
    }
  }

  /// Clears all fake remote storage and request counters.
  void reset() {
    _remoteStorage.clear();
    requestHistory.clear();
    requestCount = 0;
    isOffline = false;
    simulateServerError = false;
    simulateConflict = false;
    simulateTimeout = false;
    failingEntityIds.clear();
  }

  Future<void> _simulateTransport(String endpoint, [String? entityId]) async {
    requestCount++;
    requestHistory.add(endpoint);

    if (latency > Duration.zero) {
      await Future<void>.delayed(latency);
    }

    if (isOffline) {
      throw const NetworkFailure(
        'Simulated offline mode: Remote server is currently unreachable.',
        isRetryable: true,
      );
    }

    if (entityId != null && failingEntityIds.contains(entityId)) {
      throw const NetworkFailure(
        'Simulated targeted 500 server error for specific entity.',
        statusCode: 500,
        isRetryable: true,
      );
    }

    if (simulateTimeout) {
      throw const NetworkFailure(
        'Simulated request timeout: Operation timed out after threshold.',
        isRetryable: true,
      );
    }

    if (simulateServerError) {
      throw const NetworkFailure(
        'Simulated 500 Internal Server Error: Remote service encountered an unexpected error.',
        statusCode: 500,
        isRetryable: true,
      );
    }
  }

  @override
  Future<TaskDto> createTask(TaskDto dto, {String? idempotencyKey}) async {
    await _simulateTransport('POST /tasks', dto.id);

    if (simulateConflict) {
      // Simulate that the server already has a differing version
      final conflictingTask = TaskDto(
        id: dto.id,
        title: '${dto.title} (Server Conflict Version)',
        description: 'Modified on server before client sync',
        isCompleted: true,
        createdAt: dto.createdAt,
        updatedAt: DateTime.now().toUtc(),
        revision: 2,
      );
      _remoteStorage[dto.id] = conflictingTask;
      throw ConflictFailure(
        'A conflicting task already exists on server.',
        entityId: dto.id,
        serverVersion: 2,
        remoteData: conflictingTask.toJson(),
      );
    }

    // Server acknowledges with assigned revision 1
    final acknowledged = TaskDto(
      id: dto.id,
      title: dto.title,
      description: dto.description,
      isCompleted: dto.isCompleted,
      createdAt: dto.createdAt,
      updatedAt: dto.updatedAt,
      isDeleted: dto.isDeleted,
      revision: 1,
    );

    _remoteStorage[dto.id] = acknowledged;
    return acknowledged;
  }

  @override
  Future<TaskDto> updateTask(TaskDto dto, {String? idempotencyKey}) async {
    await _simulateTransport('PUT /tasks/${dto.id}', dto.id);

    final existing = _remoteStorage[dto.id];
    if (existing == null) {
      throw NotFoundFailure(
        'Task with id ${dto.id} was not found on remote server.',
      );
    }

    if (simulateConflict || (existing.revision > dto.revision)) {
      final serverVersion = existing.revision + 1;
      final conflictingTask = existing.copyWith(
        title: '${existing.title} [Server Updated]',
        revision: serverVersion,
      );
      _remoteStorage[dto.id] = conflictingTask;

      throw ConflictFailure(
        'Server version ($serverVersion) is newer than client revision (${dto.revision}).',
        entityId: dto.id,
        serverVersion: serverVersion,
        remoteData: conflictingTask.toJson(),
      );
    }

    final newRevision = existing.revision + 1;
    final updated = TaskDto(
      id: dto.id,
      title: dto.title,
      description: dto.description,
      isCompleted: dto.isCompleted,
      createdAt: dto.createdAt,
      updatedAt: DateTime.now().toUtc(),
      isDeleted: dto.isDeleted,
      revision: newRevision,
    );

    _remoteStorage[dto.id] = updated;
    return updated;
  }

  @override
  Future<void> deleteTask(
    String id, {
    int? expectedRevision,
    String? idempotencyKey,
  }) async {
    await _simulateTransport('DELETE /tasks/$id', id);

    final existing = _remoteStorage[id];
    if (existing != null) {
      if (simulateConflict) {
        throw ConflictFailure(
          'Cannot delete task due to concurrent server mutation.',
          entityId: id,
          serverVersion: existing.revision + 1,
          remoteData: existing.toJson(),
        );
      }
      _remoteStorage.remove(id);
    }
  }

  @override
  Future<List<TaskDto>> fetchTasks({DateTime? since}) async {
    await _simulateTransport('GET /tasks');

    final list = _remoteStorage.values.where((task) {
      if (since == null) return !task.isDeleted;
      return task.updatedAt.isAfter(since) && !task.isDeleted;
    }).toList();

    return list;
  }

  @override
  Future<TaskDto> getTask(String id) async {
    await _simulateTransport('GET /tasks/$id');

    final task = _remoteStorage[id];
    if (task == null || task.isDeleted) {
      throw NotFoundFailure('Task with id $id was not found on remote server.');
    }
    return task;
  }
}
