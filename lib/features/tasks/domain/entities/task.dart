import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/result/result.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:meta/meta.dart';

/// Pure domain entity representing a Task item.
///
/// This entity does not depend on Flutter widgets, Drift, SQLite, or Riverpod.
@immutable
class Task {
  const Task({
    required this.id,
    required this.title,
    this.description,
    this.isCompleted = false,
    required this.createdAt,
    required this.updatedAt,
    this.isDeleted = false,
    this.syncStatus = SyncStatus.pending,
    this.localRevision = 1,
    this.remoteRevision,
  });

  /// Maximum allowed characters for task title to prevent resource exhaustion.
  static const int maxTitleLength = 200;

  /// Maximum allowed characters for task description.
  static const int maxDescriptionLength = 2000;

  /// Unique stable identifier (UUID).
  final String id;

  /// Human-readable title of the task.
  final String title;

  /// Optional detailed description.
  final String? description;

  /// Whether the task is marked completed.
  final bool isCompleted;

  /// Creation timestamp (UTC).
  final DateTime createdAt;

  /// Last modification timestamp (UTC).
  final DateTime updatedAt;

  /// Soft-delete tombstone flag for synchronization safety.
  final bool isDeleted;

  /// Synchronization state of the task.
  final SyncStatus syncStatus;

  /// Monotonically increasing local revision counter.
  final int localRevision;

  /// Server version/revision acknowledged by the remote API, if any.
  final int? remoteRevision;

  /// Validates task invariants. Returns a [ValidationFailure] if invalid.
  Result<void> validate() {
    final trimmedTitle = title.trim();
    if (trimmedTitle.isEmpty) {
      return const Result.failure(
        ValidationFailure('Task title cannot be empty or whitespace only.'),
      );
    }
    if (trimmedTitle.length > maxTitleLength) {
      return const Result.failure(
        ValidationFailure(
          'Task title cannot exceed $maxTitleLength characters.',
        ),
      );
    }
    if (description != null && description!.length > maxDescriptionLength) {
      return const Result.failure(
        ValidationFailure(
          'Task description cannot exceed $maxDescriptionLength characters.',
        ),
      );
    }
    if (localRevision < 1) {
      return const Result.failure(
        ValidationFailure('Local revision must be at least 1.'),
      );
    }
    return const Result.success(null);
  }

  /// Creates a copy of this task with the given fields replaced.
  Task copyWith({
    String? id,
    String? title,
    String? description,
    bool? isCompleted,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? isDeleted,
    SyncStatus? syncStatus,
    int? localRevision,
    int? remoteRevision,
    bool clearDescription = false,
  }) {
    return Task(
      id: id ?? this.id,
      title: title ?? this.title,
      description: clearDescription ? null : (description ?? this.description),
      isCompleted: isCompleted ?? this.isCompleted,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      syncStatus: syncStatus ?? this.syncStatus,
      localRevision: localRevision ?? this.localRevision,
      remoteRevision: remoteRevision ?? this.remoteRevision,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Task &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          title == other.title &&
          description == other.description &&
          isCompleted == other.isCompleted &&
          createdAt == other.createdAt &&
          updatedAt == other.updatedAt &&
          isDeleted == other.isDeleted &&
          syncStatus == other.syncStatus &&
          localRevision == other.localRevision &&
          remoteRevision == other.remoteRevision;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    description,
    isCompleted,
    createdAt,
    updatedAt,
    isDeleted,
    syncStatus,
    localRevision,
    remoteRevision,
  );

  @override
  String toString() {
    return 'Task(id: $id, title: $title, isCompleted: $isCompleted, '
        'syncStatus: $syncStatus, rev: $localRevision/$remoteRevision, isDeleted: $isDeleted)';
  }
}
