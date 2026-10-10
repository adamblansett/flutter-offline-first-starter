import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';

/// Renders an individual task with its offline-first sync status badge.
class TaskTile extends StatelessWidget {
  const TaskTile({
    super.key,
    required this.task,
    required this.onToggleComplete,
    required this.onTap,
    required this.onDelete,
    this.onInspectConflict,
  });

  final Task task;
  final ValueChanged<bool?> onToggleComplete;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final VoidCallback? onInspectConflict;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      elevation: 0.5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: task.syncStatus.isConflict
              ? Colors.red.shade400
              : Theme.of(context).colorScheme.outlineVariant.withAlpha(80),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Checkbox(
                value: task.isCompleted,
                onChanged: onToggleComplete,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        decoration: task.isCompleted
                            ? TextDecoration.lineThrough
                            : TextDecoration.none,
                        color: task.isCompleted
                            ? Theme.of(context).colorScheme.outline
                            : Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                    if (task.description != null &&
                        task.description!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          task.description!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ),
                    const SizedBox(height: 4),
                    _buildSyncStatusBadge(context),
                  ],
                ),
              ),
              if (task.syncStatus.isConflict && onInspectConflict != null)
                IconButton(
                  tooltip: 'Resolve conflict',
                  icon: const Icon(Icons.handshake_outlined, color: Colors.red),
                  onPressed: onInspectConflict,
                ),
              IconButton(
                tooltip: 'Delete task',
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: Theme.of(context).colorScheme.outline,
                ),
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSyncStatusBadge(BuildContext context) {
    final (label, icon, color) = switch (task.syncStatus) {
      SyncStatus.synced => (
        'Synced (v${task.remoteRevision ?? 1})',
        Icons.check_circle_outline,
        Colors.teal,
      ),
      SyncStatus.pending => (
        'Pending sync (r${task.localRevision})',
        Icons.cloud_queue,
        Colors.indigo,
      ),
      SyncStatus.syncing => ('Syncing...', Icons.sync, Colors.blue),
      SyncStatus.failed => (
        'Sync failed',
        Icons.error_outline,
        Colors.deepOrange,
      ),
      SyncStatus.conflict => (
        'Conflict detected',
        Icons.warning_amber_rounded,
        Colors.red,
      ),
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: color,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
