import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/batch_sync.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/delta_sync.dart';

/// Contract for communicating with the remote task synchronization API.
///
/// Keeps presentation and domain layers independent of the transport mechanism.
abstract class RemoteApiClient {
  /// Sends a newly created task to the server.
  ///
  /// Returns the server-acknowledged [TaskDto] with updated server revision.
  Future<TaskDto> createTask(TaskDto dto, {String? idempotencyKey});

  /// Sends an updated task to the server.
  ///
  /// Throws [ConflictFailure] if the server version differs from expected revision.
  Future<TaskDto> updateTask(TaskDto dto, {String? idempotencyKey});

  /// Sends a task deletion request to the server.
  Future<void> deleteTask(
    String id, {
    int? expectedRevision,
    String? idempotencyKey,
  });

  /// Fetches tasks modified on the server since [since], if supported.
  Future<List<TaskDto>> fetchTasks({DateTime? since});

  /// Fetches a single task by ID from the server.
  Future<TaskDto> getTask(String id);

  /// Synchronizes multiple pending operations in a single bulk HTTP request.
  Future<BatchSyncResponse> syncBatch(BatchSyncRequest request);

  /// Fetches paginated delta changes for a collection using an opaque high-water mark cursor.
  Future<DeltaSyncPage> fetchDelta({
    required String collection,
    String? cursor,
    int limit = 50,
  });
}
