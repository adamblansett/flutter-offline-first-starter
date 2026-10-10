import 'package:flutter_offline_first_starter/features/tasks/application/services/task_service.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/shared/providers/core_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Provides the high-level application service for task actions.
final taskServiceProvider = Provider<TaskService>((ref) {
  final repository = ref.watch(taskRepositoryProvider);
  final syncEngine = ref.watch(syncEngineProvider);
  final conflictResolver = ref.watch(conflictResolverProvider);

  return TaskService(
    repository: repository,
    syncEngine: syncEngine,
    conflictResolver: conflictResolver,
  );
});

/// Reactive stream of non-deleted tasks from the local SQLite database.
///
/// Any write to Drift causes this provider to emit the latest snapshot automatically.
final tasksStreamProvider = StreamProvider<List<Task>>((ref) {
  final repository = ref.watch(taskRepositoryProvider);
  return repository.watchTasks();
});

/// Filter state for the task list (all, active, completed).
enum TaskFilter { all, active, completed }

class TaskFilterNotifier extends Notifier<TaskFilter> {
  @override
  TaskFilter build() => TaskFilter.all;

  void setFilter(TaskFilter filter) {
    state = filter;
  }
}

final taskFilterProvider = NotifierProvider<TaskFilterNotifier, TaskFilter>(
  TaskFilterNotifier.new,
);

/// Filtered tasks based on [taskFilterProvider].
final filteredTasksProvider = Provider<AsyncValue<List<Task>>>((ref) {
  final AsyncValue<List<Task>> tasksAsync = ref.watch(tasksStreamProvider);
  final TaskFilter filter = ref.watch(taskFilterProvider);

  return tasksAsync.whenData((List<Task> tasks) {
    return switch (filter) {
      TaskFilter.all => tasks,
      TaskFilter.active => tasks.where((t) => !t.isCompleted).toList(),
      TaskFilter.completed => tasks.where((t) => t.isCompleted).toList(),
    };
  });
});
