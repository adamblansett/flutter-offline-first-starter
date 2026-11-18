import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';

/// Outcome of a field-level merge operation.
class FieldMergeResult {
  const FieldMergeResult({
    required this.mergedTask,
    required this.hadCollisions,
    required this.mergedFields,
    required this.collidingFields,
  });

  final Task mergedTask;
  final bool hadCollisions;
  final List<String> mergedFields;
  final List<String> collidingFields;
}

/// Evaluates property differences between local client and remote server revisions,
/// automatically combining non-overlapping edits.
class FieldLevelMerger {
  const FieldLevelMerger();

  /// Attempts a field-level merge between local and server states in a [ConflictRecord].
  FieldMergeResult merge({
    required ConflictRecord conflict,
    String? baseTitle,
    String? baseDescription,
    bool? baseIsCompleted,
  }) {
    final mergedFields = <String>[];
    final collidingFields = <String>[];

    // Evaluate Title
    final localTitleChanged =
        baseTitle == null || conflict.localTitle != baseTitle;
    final serverTitleChanged =
        baseTitle == null || conflict.serverTitle != baseTitle;

    String resolvedTitle;
    if (localTitleChanged && serverTitleChanged) {
      if (conflict.localTitle == conflict.serverTitle) {
        resolvedTitle = conflict.localTitle;
      } else {
        collidingFields.add('title');
        // Conflict collision: default to server authority or local based on policy
        resolvedTitle = conflict.serverTitle;
      }
    } else if (localTitleChanged) {
      resolvedTitle = conflict.localTitle;
      mergedFields.add('title');
    } else {
      resolvedTitle = conflict.serverTitle;
      mergedFields.add('title');
    }

    // Evaluate Description
    final localDescChanged =
        baseDescription == null || conflict.localDescription != baseDescription;
    final serverDescChanged =
        baseDescription == null ||
        conflict.serverDescription != baseDescription;

    String? resolvedDescription;
    if (localDescChanged && serverDescChanged) {
      if (conflict.localDescription == conflict.serverDescription) {
        resolvedDescription = conflict.localDescription;
      } else {
        collidingFields.add('description');
        resolvedDescription = conflict.serverDescription;
      }
    } else if (localDescChanged) {
      resolvedDescription = conflict.localDescription;
      mergedFields.add('description');
    } else {
      resolvedDescription = conflict.serverDescription;
      mergedFields.add('description');
    }

    // Evaluate Completion status
    final localCompletedChanged =
        baseIsCompleted == null || conflict.localIsCompleted != baseIsCompleted;
    final serverCompletedChanged =
        baseIsCompleted == null ||
        conflict.serverIsCompleted != baseIsCompleted;

    bool resolvedIsCompleted;
    if (localCompletedChanged && serverCompletedChanged) {
      if (conflict.localIsCompleted == conflict.serverIsCompleted) {
        resolvedIsCompleted = conflict.localIsCompleted;
      } else {
        collidingFields.add('isCompleted');
        resolvedIsCompleted = conflict.serverIsCompleted;
      }
    } else if (localCompletedChanged) {
      resolvedIsCompleted = conflict.localIsCompleted;
      mergedFields.add('isCompleted');
    } else {
      resolvedIsCompleted = conflict.serverIsCompleted;
      mergedFields.add('isCompleted');
    }

    // If local changes were merged into the resolved task, mark as pending outbound sync
    final hasOutboundChanges =
        localTitleChanged || localDescChanged || localCompletedChanged;

    final resolvedTask = Task(
      id: conflict.taskId,
      title: resolvedTitle,
      description: resolvedDescription,
      isCompleted: resolvedIsCompleted,
      createdAt: conflict.detectedAt,
      updatedAt: conflict.detectedAt,
      isDeleted: false,
      syncStatus: hasOutboundChanges ? SyncStatus.pending : SyncStatus.synced,
      localRevision: conflict.serverRevision + (hasOutboundChanges ? 1 : 0),
      remoteRevision: conflict.serverRevision,
    );

    return FieldMergeResult(
      mergedTask: resolvedTask,
      hadCollisions: collidingFields.isNotEmpty,
      mergedFields: mergedFields,
      collidingFields: collidingFields,
    );
  }
}
