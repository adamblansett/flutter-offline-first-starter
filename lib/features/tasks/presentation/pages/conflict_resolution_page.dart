import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/features/tasks/application/providers/task_providers.dart';
import 'package:flutter_offline_first_starter/sync/application/providers/sync_providers.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Full-page side-by-side resolution view for 409 sync conflicts.
class ConflictResolutionPage extends ConsumerWidget {
  const ConflictResolutionPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conflictsAsync = ref.watch(unresolvedConflictsProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Resolve Sync Conflicts')),
      body: conflictsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Failed to load conflicts: $err')),
        data: (List<ConflictRecord> conflicts) {
          if (conflicts.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.verified_rounded,
                      size: 56,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'All sync conflicts resolved',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Your local SQLite database and remote server are in agreement.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: conflicts.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final conflict = conflicts[index];
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Task ${conflict.taskId}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _DiffPane(
                              heading: 'Local (rev ${conflict.localRevision})',
                              title: conflict.localTitle,
                              description: conflict.localDescription,
                              isCompleted: conflict.localIsCompleted,
                              accentColor: Colors.indigo,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _DiffPane(
                              heading: 'Server (rev ${conflict.serverRevision})',
                              title: conflict.serverTitle,
                              description: conflict.serverDescription,
                              isCompleted: conflict.serverIsCompleted,
                              accentColor: Colors.teal,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: () => _resolve(
                              context,
                              ref,
                              conflict,
                              ConflictResolutionStrategy.clientWins,
                              'Kept local version',
                            ),
                            child: const Text('Keep Local'),
                          ),
                          FilledButton.tonal(
                            onPressed: () => _resolve(
                              context,
                              ref,
                              conflict,
                              ConflictResolutionStrategy.fieldLevelMerge,
                              'Merged non-overlapping fields',
                            ),
                            child: const Text('Merge'),
                          ),
                          FilledButton(
                            onPressed: () => _resolve(
                              context,
                              ref,
                              conflict,
                              ConflictResolutionStrategy.serverWins,
                              'Accepted server version',
                            ),
                            child: const Text('Accept Server'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _resolve(
    BuildContext context,
    WidgetRef ref,
    ConflictRecord conflict,
    ConflictResolutionStrategy strategy,
    String feedback,
  ) async {
    await ref
        .read(taskServiceProvider)
        .resolveConflict(conflict: conflict, strategy: strategy);
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(feedback)));
    }
  }
}

class _DiffPane extends StatelessWidget {
  const _DiffPane({
    required this.heading,
    required this.title,
    required this.description,
    required this.isCompleted,
    required this.accentColor,
  });

  final String heading;
  final String title;
  final String? description;
  final bool isCompleted;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accentColor.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            heading,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 12,
              color: accentColor,
            ),
          ),
          const SizedBox(height: 6),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (description != null && description!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(description!, style: Theme.of(context).textTheme.bodySmall),
          ],
          const SizedBox(height: 4),
          Text(
            isCompleted ? 'Completed' : 'Active',
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}
