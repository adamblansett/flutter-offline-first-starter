import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/database/tables/conflicts_table.dart';

part 'conflict_dao.g.dart';

@DriftAccessor(tables: [ConflictsTable])
class ConflictDao extends DatabaseAccessor<AppDatabase>
    with _$ConflictDaoMixin {
  ConflictDao(super.db);

  /// Inserts a newly detected conflict record.
  Future<void> insertConflict(ConflictsTableCompanion companion) {
    return into(conflictsTable).insert(companion);
  }

  /// Marks a specific conflict record as resolved.
  Future<void> markResolved(String id) {
    return (update(conflictsTable)..where((c) => c.id.equals(id))).write(
      const ConflictsTableCompanion(isResolved: Value(true)),
    );
  }

  /// Marks any unresolved conflicts for a task as resolved.
  Future<void> markResolvedForTask(String taskId) {
    return (update(conflictsTable)..where((c) => c.taskId.equals(taskId)))
        .write(const ConflictsTableCompanion(isResolved: Value(true)));
  }

  /// Watches all unresolved conflict records ordered by newest first.
  Stream<List<ConflictEntry>> watchUnresolvedConflicts() {
    return (select(conflictsTable)
          ..where((c) => c.isResolved.equals(false))
          ..orderBy([(c) => OrderingTerm.desc(c.detectedAt)]))
        .watch();
  }

  /// Retrieves all unresolved conflict records.
  Future<List<ConflictEntry>> getUnresolvedConflicts() {
    return (select(conflictsTable)
          ..where((c) => c.isResolved.equals(false))
          ..orderBy([(c) => OrderingTerm.desc(c.detectedAt)]))
        .get();
  }

  /// Retrieves the latest unresolved conflict for a specific task.
  Future<ConflictEntry?> getConflictForTask(String taskId) {
    return (select(conflictsTable)
          ..where((c) => c.taskId.equals(taskId) & c.isResolved.equals(false))
          ..orderBy([(c) => OrderingTerm.desc(c.detectedAt)])
          ..limit(1))
        .getSingleOrNull();
  }
}
