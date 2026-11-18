import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:meta/meta.dart';

/// Paginated delta synchronization response containing changes since a high-water mark cursor.
@immutable
class DeltaSyncPage {
  const DeltaSyncPage({
    required this.collection,
    required this.items,
    this.nextCursor,
    this.hasMore = false,
    required this.serverTimestamp,
  });

  factory DeltaSyncPage.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'] as List<dynamic>? ?? [];
    return DeltaSyncPage(
      collection: json['collection'] as String? ?? 'task',
      items: rawItems
          .map((i) => TaskDto.fromJson(i as Map<String, dynamic>))
          .toList(),
      nextCursor: json['next_cursor'] as String?,
      hasMore: json['has_more'] as bool? ?? false,
      serverTimestamp: json['server_timestamp'] != null
          ? DateTime.parse(json['server_timestamp'] as String)
          : DateTime.now().toUtc(),
    );
  }

  final String collection;
  final List<TaskDto> items;
  final String? nextCursor;
  final bool hasMore;
  final DateTime serverTimestamp;

  Map<String, dynamic> toJson() {
    return {
      'collection': collection,
      'items': items.map((i) => i.toJson()).toList(),
      if (nextCursor != null) 'next_cursor': nextCursor,
      'has_more': hasMore,
      'server_timestamp': serverTimestamp.toIso8601String(),
    };
  }
}
