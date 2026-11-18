import 'package:flutter_offline_first_starter/sync/domain/models/sync_operation.dart';
import 'package:meta/meta.dart';

/// Single item within a batch synchronization request.
@immutable
class BatchOperationItem {
  const BatchOperationItem({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.operationType,
    required this.payload,
    required this.idempotencyKey,
    this.revision,
    this.dependsOnOperationId,
  });

  factory BatchOperationItem.fromSyncOperation(
    SyncOperation op, {
    int? revision,
  }) {
    return BatchOperationItem(
      id: op.id,
      entityType: op.entityType,
      entityId: op.entityId,
      operationType: op.operationType,
      payload: op.payload,
      idempotencyKey: op.idempotencyKey,
      revision: revision,
      dependsOnOperationId: op.dependsOnOperationId,
    );
  }

  factory BatchOperationItem.fromJson(Map<String, dynamic> json) {
    return BatchOperationItem(
      id: json['id'] as String,
      entityType: json['entity_type'] as String,
      entityId: json['entity_id'] as String,
      operationType: SyncOperationType.fromString(
        json['operation_type'] as String,
      ),
      payload: json['payload'] as Map<String, dynamic>? ?? {},
      idempotencyKey: json['idempotency_key'] as String,
      revision: json['revision'] as int?,
      dependsOnOperationId: json['depends_on_operation_id'] as String?,
    );
  }

  final String id;
  final String entityType;
  final String entityId;
  final SyncOperationType operationType;
  final Map<String, dynamic> payload;
  final String idempotencyKey;
  final int? revision;
  final String? dependsOnOperationId;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'entity_type': entityType,
      'entity_id': entityId,
      'operation_type': operationType.name,
      'payload': payload,
      'idempotency_key': idempotencyKey,
      if (revision != null) 'revision': revision,
      if (dependsOnOperationId != null)
        'depends_on_operation_id': dependsOnOperationId,
    };
  }
}

/// Request payload containing multiple pending operations to be processed in a single batch.
@immutable
class BatchSyncRequest {
  const BatchSyncRequest({
    required this.batchId,
    required this.operations,
    this.clientId,
  });

  factory BatchSyncRequest.fromJson(Map<String, dynamic> json) {
    return BatchSyncRequest(
      batchId: json['batch_id'] as String,
      clientId: json['client_id'] as String?,
      operations: (json['operations'] as List<dynamic>)
          .map(
            (item) => BatchOperationItem.fromJson(item as Map<String, dynamic>),
          )
          .toList(),
    );
  }

  final String batchId;
  final String? clientId;
  final List<BatchOperationItem> operations;

  Map<String, dynamic> toJson() {
    return {
      'batch_id': batchId,
      if (clientId != null) 'client_id': clientId,
      'operations': operations.map((op) => op.toJson()).toList(),
    };
  }
}

/// Result of processing an individual operation within a batch request.
@immutable
class BatchItemResult {
  const BatchItemResult({
    required this.operationId,
    required this.entityId,
    required this.isSuccess,
    this.serverRevision,
    this.data,
    this.error,
    this.isConflict = false,
    this.conflictData,
  });

  factory BatchItemResult.fromJson(Map<String, dynamic> json) {
    return BatchItemResult(
      operationId: json['operation_id'] as String,
      entityId: json['entity_id'] as String,
      isSuccess: json['is_success'] as bool? ?? false,
      serverRevision: json['server_revision'] as int?,
      data: json['data'] as Map<String, dynamic>?,
      error: json['error'] as String?,
      isConflict: json['is_conflict'] as bool? ?? false,
      conflictData: json['conflict_data'] as Map<String, dynamic>?,
    );
  }

  final String operationId;
  final String entityId;
  final bool isSuccess;
  final int? serverRevision;
  final Map<String, dynamic>? data;
  final String? error;
  final bool isConflict;
  final Map<String, dynamic>? conflictData;

  Map<String, dynamic> toJson() {
    return {
      'operation_id': operationId,
      'entity_id': entityId,
      'is_success': isSuccess,
      if (serverRevision != null) 'server_revision': serverRevision,
      if (data != null) 'data': data,
      if (error != null) 'error': error,
      'is_conflict': isConflict,
      if (conflictData != null) 'conflict_data': conflictData,
    };
  }
}

/// Response payload containing results for all operations submitted in a batch.
@immutable
class BatchSyncResponse {
  const BatchSyncResponse({
    required this.batchId,
    required this.results,
    this.processedAt,
  });

  factory BatchSyncResponse.fromJson(Map<String, dynamic> json) {
    return BatchSyncResponse(
      batchId: json['batch_id'] as String,
      processedAt: json['processed_at'] != null
          ? DateTime.parse(json['processed_at'] as String)
          : null,
      results: (json['results'] as List<dynamic>)
          .map((r) => BatchItemResult.fromJson(r as Map<String, dynamic>))
          .toList(),
    );
  }

  final String batchId;
  final List<BatchItemResult> results;
  final DateTime? processedAt;

  int get successCount => results.where((r) => r.isSuccess).length;
  int get failureCount =>
      results.where((r) => !r.isSuccess && !r.isConflict).length;
  int get conflictCount => results.where((r) => r.isConflict).length;

  Map<String, dynamic> toJson() {
    return {
      'batch_id': batchId,
      if (processedAt != null) 'processed_at': processedAt!.toIso8601String(),
      'results': results.map((r) => r.toJson()).toList(),
    };
  }
}
