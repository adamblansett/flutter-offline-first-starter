import 'package:meta/meta.dart';

/// Type of synchronization operation to perform on the remote server.
enum SyncOperationType {
  create,
  update,
  delete;

  static SyncOperationType fromString(String value) {
    return switch (value.toLowerCase()) {
      'create' => SyncOperationType.create,
      'update' => SyncOperationType.update,
      'delete' => SyncOperationType.delete,
      _ => throw ArgumentError('Unknown SyncOperationType: $value'),
    };
  }
}

/// Lifecycle status of a synchronization queue operation.
enum SyncOperationStatus {
  pending,
  inFlight,
  failed,
  conflict,
  completed;

  static SyncOperationStatus fromString(String value) {
    return switch (value.toLowerCase()) {
      'pending' => SyncOperationStatus.pending,
      'inflight' || 'in_flight' => SyncOperationStatus.inFlight,
      'failed' => SyncOperationStatus.failed,
      'conflict' => SyncOperationStatus.conflict,
      'completed' => SyncOperationStatus.completed,
      _ => throw ArgumentError('Unknown SyncOperationStatus: $value'),
    };
  }
}

/// Durable synchronization queue record representing a mutation awaiting remote replication.
@immutable
class SyncOperation {
  const SyncOperation({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.operationType,
    required this.payload,
    this.status = SyncOperationStatus.pending,
    required this.createdAt,
    required this.updatedAt,
    this.retryCount = 0,
    this.maxRetries = 5,
    this.nextRetryAt,
    this.lastError,
    this.isRetryable = true,
    required this.idempotencyKey,
    this.dependsOnOperationId,
  });

  /// Stable unique operation identifier (UUID).
  final String id;

  /// Domain model type (e.g. 'task').
  final String entityType;

  /// Unique ID of the target entity.
  final String entityId;

  /// The mutation action (create, update, delete).
  final SyncOperationType operationType;

  /// Serialized payload snapshot at mutation time.
  final Map<String, dynamic> payload;

  /// Current queue state.
  final SyncOperationStatus status;

  /// Enqueue timestamp.
  final DateTime createdAt;

  /// Last status change timestamp.
  final DateTime updatedAt;

  /// Number of unsuccessful attempts made.
  final int retryCount;

  /// Maximum retry threshold before moving to permanently failed.
  final int maxRetries;

  /// Earliest timestamp at which this operation is eligible to retry.
  final DateTime? nextRetryAt;

  /// Sanitized message of the last failure.
  final String? lastError;

  /// Whether the failure category allows automatic retry.
  final bool isRetryable;

  /// Unique client idempotency key to prevent duplicate server executions.
  final String idempotencyKey;

  /// Optional parent operation ID that must succeed before this operation can dispatch.
  final String? dependsOnOperationId;

  bool get isEligibleForRetry =>
      status == SyncOperationStatus.pending ||
      (status == SyncOperationStatus.failed &&
          isRetryable &&
          retryCount < maxRetries);

  SyncOperation copyWith({
    String? id,
    String? entityType,
    String? entityId,
    SyncOperationType? operationType,
    Map<String, dynamic>? payload,
    SyncOperationStatus? status,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? retryCount,
    int? maxRetries,
    DateTime? nextRetryAt,
    String? lastError,
    bool? isRetryable,
    String? idempotencyKey,
    String? dependsOnOperationId,
    bool clearNextRetryAt = false,
  }) {
    return SyncOperation(
      id: id ?? this.id,
      entityType: entityType ?? this.entityType,
      entityId: entityId ?? this.entityId,
      operationType: operationType ?? this.operationType,
      payload: payload ?? this.payload,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      retryCount: retryCount ?? this.retryCount,
      maxRetries: maxRetries ?? this.maxRetries,
      nextRetryAt: clearNextRetryAt ? null : (nextRetryAt ?? this.nextRetryAt),
      lastError: lastError ?? this.lastError,
      isRetryable: isRetryable ?? this.isRetryable,
      idempotencyKey: idempotencyKey ?? this.idempotencyKey,
      dependsOnOperationId: dependsOnOperationId ?? this.dependsOnOperationId,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncOperation &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          entityType == other.entityType &&
          entityId == other.entityId &&
          operationType == other.operationType &&
          status == other.status &&
          retryCount == other.retryCount &&
          idempotencyKey == other.idempotencyKey &&
          dependsOnOperationId == other.dependsOnOperationId;

  @override
  int get hashCode => Object.hash(
    id,
    entityType,
    entityId,
    operationType,
    status,
    retryCount,
    idempotencyKey,
    dependsOnOperationId,
  );

  @override
  String toString() {
    return 'SyncOperation(id: $id, type: $operationType, entity: $entityType/$entityId, '
        'status: $status, retries: $retryCount/$maxRetries)';
  }
}
