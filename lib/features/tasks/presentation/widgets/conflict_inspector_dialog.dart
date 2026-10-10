import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/features/tasks/application/providers/task_providers.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Modal dialog for inspecting local vs remote conflict details and selecting a resolution strategy.
class ConflictInspectorDialog extends ConsumerWidget {
  const ConflictInspectorDialog({super.key, required this.conflict});

  final ConflictRecord conflict;

  static Future<void> show(BuildContext context, ConflictRecord conflict) {
    return showDialog<void>(
      context: context,
      builder: (context) => ConflictInspectorDialog(conflict: conflict),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Colors.amber.shade900),
          const SizedBox(width: 8),
          const Text('Conflict Detected'),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'A concurrent mutation occurred on the remote server while this task was modified locally.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            _buildVersionCard(
              context,
              title: 'Local Client Version (rev ${conflict.localRevision})',
              taskTitle: conflict.localTitle,
              taskDesc: conflict.localDescription,
              completed: conflict.localIsCompleted,
              borderColor: Colors.indigo.shade300,
              badgeColor: Colors.indigo,
            ),
            const SizedBox(height: 12),
            _buildVersionCard(
              context,
              title: 'Remote Server Version (rev ${conflict.serverRevision})',
              taskTitle: conflict.serverTitle,
              taskDesc: conflict.serverDescription,
              completed: conflict.serverIsCompleted,
              borderColor: Colors.teal.shade300,
              badgeColor: Colors.teal,
            ),
            const SizedBox(height: 16),
            Text(
              'Choose how to resolve this conflict:',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.arrow_upward_rounded, size: 16),
          label: const Text('Client Wins'),
          onPressed: () async {
            Navigator.of(context).pop();
            await ref
                .read(taskServiceProvider)
                .resolveConflict(
                  conflict: conflict,
                  strategy: ConflictResolutionStrategy.clientWins,
                );
          },
        ),
        FilledButton.icon(
          icon: const Icon(Icons.cloud_download_outlined, size: 16),
          label: const Text('Server Wins'),
          onPressed: () async {
            Navigator.of(context).pop();
            await ref
                .read(taskServiceProvider)
                .resolveConflict(
                  conflict: conflict,
                  strategy: ConflictResolutionStrategy.serverWins,
                );
          },
        ),
      ],
    );
  }

  Widget _buildVersionCard(
    BuildContext context, {
    required String title,
    required String taskTitle,
    required String? taskDesc,
    required bool completed,
    required Color borderColor,
    required Color badgeColor,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderColor),
        color: borderColor.withAlpha(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: badgeColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: badgeColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            taskTitle,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          ),
          if (taskDesc != null)
            Text(
              taskDesc,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.outline,
              ),
            ),
          const SizedBox(height: 4),
          Text(
            completed ? 'Status: Completed' : 'Status: Pending',
            style: const TextStyle(fontSize: 11),
          ),
        ],
      ),
    );
  }
}
