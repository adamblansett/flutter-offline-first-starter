import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';

/// Data Transfer Object (DTO) for Tasks over the network and serialization.
///
/// Kept separate from domain entities to isolate external API contract changes.
class TaskDto {
  const TaskDto({
    required this.id,
    required this.title,
    this.description,
    this.isCompleted = false,
    required this.createdAt,
    required this.updatedAt,
    this.isDeleted = false,
    this.revision = 1,
  });

  /// Safely parses a JSON map into a [TaskDto].
  ///
  /// Throws [FormatException] if mandatory fields are missing or malformed.
  factory TaskDto.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! String || id.trim().isEmpty) {
      throw const FormatException('Missing or invalid "id" in TaskDto JSON');
    }

    final title = json['title'];
    if (title is! String) {
      throw const FormatException('Missing or invalid "title" in TaskDto JSON');
    }

    final description = json['description'] as String?;
    final isCompleted =
        json['is_completed'] as bool? ?? json['isCompleted'] as bool? ?? false;

    DateTime parseDateTime(dynamic raw, String fieldName) {
      if (raw is String) {
        final parsed = DateTime.tryParse(raw)?.toUtc();
        if (parsed != null) return parsed;
        throw FormatException('Invalid datetime format for $fieldName: $raw');
      }
      if (raw is int) {
        return DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true);
      }
      throw FormatException('Missing or invalid "$fieldName" in TaskDto JSON');
    }

    final createdAt = parseDateTime(
      json['created_at'] ?? json['createdAt'],
      'created_at',
    );
    final updatedAt = parseDateTime(
      json['updated_at'] ?? json['updatedAt'],
      'updated_at',
    );

    final isDeleted =
        json['is_deleted'] as bool? ?? json['isDeleted'] as bool? ?? false;
    final revision = json['revision'] as int? ?? json['version'] as int? ?? 1;

    return TaskDto(
      id: id,
      title: title,
      description: description,
      isCompleted: isCompleted,
      createdAt: createdAt,
      updatedAt: updatedAt,
      isDeleted: isDeleted,
      revision: revision,
    );
  }

  /// Converts a domain [Task] entity into this DTO.
  factory TaskDto.fromDomain(Task task) {
    return TaskDto(
      id: task.id,
      title: task.title,
      description: task.description,
      isCompleted: task.isCompleted,
      createdAt: task.createdAt,
      updatedAt: task.updatedAt,
      isDeleted: task.isDeleted,
      revision: task.remoteRevision ?? task.localRevision,
    );
  }

  final String id;
  final String title;
  final String? description;
  final bool isCompleted;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isDeleted;
  final int revision;

  TaskDto copyWith({
    String? id,
    String? title,
    String? description,
    bool? isCompleted,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? isDeleted,
    int? revision,
  }) {
    return TaskDto(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      isCompleted: isCompleted ?? this.isCompleted,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      revision: revision ?? this.revision,
    );
  }

  /// Converts this DTO into a JSON map adhering to standard REST/JSON conventions.
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'is_completed': isCompleted,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'is_deleted': isDeleted,
      'revision': revision,
    };
  }

  /// Converts this DTO into a domain [Task] entity.
  Task toDomain({
    SyncStatus syncStatus = SyncStatus.synced,
    int? localRevision,
  }) {
    return Task(
      id: id,
      title: title,
      description: description,
      isCompleted: isCompleted,
      createdAt: createdAt,
      updatedAt: updatedAt,
      isDeleted: isDeleted,
      syncStatus: syncStatus,
      localRevision: localRevision ?? revision,
      remoteRevision: revision,
    );
  }
}
