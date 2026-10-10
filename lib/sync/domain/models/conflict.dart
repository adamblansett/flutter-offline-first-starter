import 'package:meta/meta.dart';

/// Represents a detected conflict between a locally mutated entity and a remote server version.
@immutable
class ConflictRecord {
  const ConflictRecord({
    required this.id,
    required this.taskId,
    required this.operationId,
    required this.localTitle,
    this.localDescription,
    required this.localIsCompleted,
    required this.localRevision,
    required this.serverTitle,
    this.serverDescription,
    required this.serverIsCompleted,
    required this.serverRevision,
    required this.detectedAt,
    this.isResolved = false,
  });

  final String id;
  final String taskId;
  final String operationId;

  // Local state at conflict detection
  final String localTitle;
  final String? localDescription;
  final bool localIsCompleted;
  final int localRevision;

  // Remote server state
  final String serverTitle;
  final String? serverDescription;
  final bool serverIsCompleted;
  final int serverRevision;

  final DateTime detectedAt;
  final bool isResolved;

  ConflictRecord copyWith({
    String? id,
    String? taskId,
    String? operationId,
    String? localTitle,
    String? localDescription,
    bool? localIsCompleted,
    int? localRevision,
    String? serverTitle,
    String? serverDescription,
    bool? serverIsCompleted,
    int? serverRevision,
    DateTime? detectedAt,
    bool? isResolved,
  }) {
    return ConflictRecord(
      id: id ?? this.id,
      taskId: taskId ?? this.taskId,
      operationId: operationId ?? this.operationId,
      localTitle: localTitle ?? this.localTitle,
      localDescription: localDescription ?? this.localDescription,
      localIsCompleted: localIsCompleted ?? this.localIsCompleted,
      localRevision: localRevision ?? this.localRevision,
      serverTitle: serverTitle ?? this.serverTitle,
      serverDescription: serverDescription ?? this.serverDescription,
      serverIsCompleted: serverIsCompleted ?? this.serverIsCompleted,
      serverRevision: serverRevision ?? this.serverRevision,
      detectedAt: detectedAt ?? this.detectedAt,
      isResolved: isResolved ?? this.isResolved,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ConflictRecord &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          taskId == other.taskId &&
          operationId == other.operationId &&
          serverRevision == other.serverRevision &&
          isResolved == other.isResolved;

  @override
  int get hashCode =>
      Object.hash(id, taskId, operationId, serverRevision, isResolved);

  @override
  String toString() =>
      'ConflictRecord(id: $id, taskId: $taskId, localRev: $localRevision, serverRev: $serverRevision, resolved: $isResolved)';
}
