import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/features/tasks/application/providers/task_providers.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/features/tasks/presentation/pages/conflict_resolution_page.dart';
import 'package:flutter_offline_first_starter/features/tasks/presentation/widgets/conflict_inspector_dialog.dart';
import 'package:flutter_offline_first_starter/features/tasks/presentation/widgets/simulation_controls_bar.dart';
import 'package:flutter_offline_first_starter/features/tasks/presentation/widgets/sync_status_banner.dart';
import 'package:flutter_offline_first_starter/features/tasks/presentation/widgets/task_form_dialog.dart';
import 'package:flutter_offline_first_starter/features/tasks/presentation/widgets/task_tile.dart';
import 'package:flutter_offline_first_starter/shared/providers/core_providers.dart';
import 'package:flutter_offline_first_starter/sync/application/providers/sync_providers.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Main demonstration screen showcasing the offline-first architecture end-to-end.
class TaskListPage extends ConsumerWidget {
  const TaskListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasksAsync = ref.watch(filteredTasksProvider);
    final TaskFilter activeFilter = ref.watch(taskFilterProvider);
    final conflictsAsync = ref.watch(unresolvedConflictsProvider);
    final List<ConflictRecord> conflicts = conflictsAsync.value ?? const [];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Offline-First Tasks'),
        actions: [
          if (conflicts.isNotEmpty)
            TextButton.icon(
              icon: const Icon(Icons.merge_type_rounded),
              label: Text('Conflicts (${conflicts.length})'),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ConflictResolutionPage(),
                  ),
                );
              },
            ),
          IconButton(
            tooltip: 'View Diagnostics',
            icon: const Icon(Icons.info_outline_rounded),
            onPressed: () => _showDiagnosticsDialog(context, ref),
          ),
        ],
      ),
      body: Column(
        children: [
          const SimulationControlsBar(),
          SyncStatusBanner(
            onViewConflicts: conflicts.isNotEmpty
                ? () => ConflictInspectorDialog.show(context, conflicts.first)
                : null,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                SegmentedButton<TaskFilter>(
                  segments: const [
                    ButtonSegment<TaskFilter>(
                      value: TaskFilter.all,
                      label: Text('All'),
                    ),
                    ButtonSegment<TaskFilter>(
                      value: TaskFilter.active,
                      label: Text('Active'),
                    ),
                    ButtonSegment<TaskFilter>(
                      value: TaskFilter.completed,
                      label: Text('Done'),
                    ),
                  ],
                  selected: {activeFilter},
                  onSelectionChanged: (Set<TaskFilter> selected) {
                    ref
                        .read(taskFilterProvider.notifier)
                        .setFilter(selected.first);
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: tasksAsync.when(
              data: (tasks) {
                if (tasks.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.task_alt_rounded,
                            size: 64,
                            color: Theme.of(context).colorScheme.outlineVariant,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No tasks found',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Create a task below. All changes persist immediately to local SQLite, '
                            'even without network connectivity.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.builder(
                  itemCount: tasks.length,
                  itemBuilder: (context, index) {
                    final task = tasks[index];
                    return TaskTile(
                      task: task,
                      onToggleComplete: (_) {
                        ref
                            .read(taskServiceProvider)
                            .toggleTaskCompletion(task);
                      },
                      onTap: () => _editTask(context, ref, task),
                      onDelete: () => _deleteTask(context, ref, task),
                      onInspectConflict: () {
                        final conflict = conflicts
                            .where((ConflictRecord c) => c.taskId == task.id)
                            .firstOrNull;
                        if (conflict != null) {
                          ConflictInspectorDialog.show(context, conflict);
                        }
                      },
                    );
                  },
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, stack) =>
                  Center(child: Text('Error loading tasks: $error')),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text('Add Task'),
        onPressed: () => _createTask(context, ref),
      ),
    );
  }

  Future<void> _createTask(BuildContext context, WidgetRef ref) async {
    final values = await TaskFormDialog.show(context);
    if (values != null) {
      final title = values['title']!;
      final description = values['description'];

      final result = await ref
          .read(taskServiceProvider)
          .createTask(title: title, description: description);

      if (context.mounted && result.isFailure) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: ${result.failureOrNull?.message}')),
        );
      }
    }
  }

  Future<void> _editTask(BuildContext context, WidgetRef ref, Task task) async {
    final values = await TaskFormDialog.show(context, task: task);
    if (values != null) {
      final updated = task.copyWith(
        title: values['title']!,
        description: values['description'],
        clearDescription: values['description'] == null,
      );

      final result = await ref.read(taskServiceProvider).updateTask(updated);

      if (context.mounted && result.isFailure) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: ${result.failureOrNull?.message}')),
        );
      }
    }
  }

  Future<void> _deleteTask(
    BuildContext context,
    WidgetRef ref,
    Task task,
  ) async {
    final result = await ref.read(taskServiceProvider).deleteTask(task.id);
    if (context.mounted && result.isFailure) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Error deleting task: ${result.failureOrNull?.message}',
          ),
        ),
      );
    }
  }

  void _showDiagnosticsDialog(BuildContext context, WidgetRef ref) {
    final diag = ref.read(syncEngineProvider).currentDiagnostics;
    final int pending = ref.read(pendingCountProvider).value ?? 0;
    final int failed = ref.read(failedCountProvider).value ?? 0;

    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Synchronization Diagnostics'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _diagRow('Pending queue items', '$pending'),
            _diagRow('Failed retryable items', '$failed'),
            _diagRow(
              'Total operations processed',
              '${diag.totalProcessedCount}',
            ),
            _diagRow(
              'Last sync attempt',
              diag.lastSyncAttempt?.toIso8601String() ?? 'None',
            ),
            _diagRow(
              'Last successful sync',
              diag.lastSuccessfulSync?.toIso8601String() ?? 'None',
            ),
            if (diag.lastErrorCategory != null)
              _diagRow('Last failure category', diag.lastErrorCategory!),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _diagRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }
}
