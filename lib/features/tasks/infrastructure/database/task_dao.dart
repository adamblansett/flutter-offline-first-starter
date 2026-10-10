import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/database/tables/tasks_table.dart';

part 'task_dao.g.dart';

@DriftAccessor(tables: [TasksTable])
class TaskDao extends DatabaseAccessor<AppDatabase> with _$TaskDaoMixin {
  TaskDao(super.db);

  /// Watches all tasks with reactive SQLite query notification.
  Stream<List<TaskEntry>> watchAllTasks({bool includeDeleted = false}) {
    final query = select(tasksTable);
    if (!includeDeleted) {
      query.where((t) => t.isDeleted.equals(false));
    }
    query.orderBy([(t) => OrderingTerm.desc(t.updatedAt)]);
    return query.watch();
  }

  /// Retrieves tasks snapshot.
  Future<List<TaskEntry>> getAllTasks({bool includeDeleted = false}) {
    final query = select(tasksTable);
    if (!includeDeleted) {
      query.where((t) => t.isDeleted.equals(false));
    }
    query.orderBy([(t) => OrderingTerm.desc(t.updatedAt)]);
    return query.get();
  }

  /// Finds a task by ID.
  Future<TaskEntry?> getTaskById(String id) {
    return (select(
      tasksTable,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// Inserts a new task entry.
  Future<void> insertTask(TasksTableCompanion companion) {
    return into(tasksTable).insert(companion);
  }

  /// Updates an existing task entry.
  Future<void> updateTaskEntry(TasksTableCompanion companion) {
    return (update(
      tasksTable,
    )..where((t) => t.id.equals(companion.id.value))).write(companion);
  }

  /// Marks a task with a deletion tombstone.
  Future<void> softDeleteTask(String id, DateTime updatedAt) {
    return (update(tasksTable)..where((t) => t.id.equals(id))).write(
      TasksTableCompanion(
        isDeleted: const Value(true),
        updatedAt: Value(updatedAt),
        syncStatus: const Value('pending'),
      ),
    );
  }

  /// Completely removes a task record from SQLite.
  Future<void> purgeTask(String id) {
    return (delete(tasksTable)..where((t) => t.id.equals(id))).go();
  }

  /// Removes tombstones for tasks that have been confirmed synchronized/deleted on remote.
  Future<int> purgeAcknowledgedTombstones() {
    return (delete(tasksTable)..where(
          (t) => t.isDeleted.equals(true) & t.syncStatus.equals('synced'),
        ))
        .go();
  }
}
