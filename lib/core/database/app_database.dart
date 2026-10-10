import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_offline_first_starter/core/database/connection/connection.dart';
import 'package:flutter_offline_first_starter/core/database/tables/conflicts_table.dart';
import 'package:flutter_offline_first_starter/core/database/tables/sync_operations_table.dart';
import 'package:flutter_offline_first_starter/core/database/tables/tasks_table.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/database/task_dao.dart';
import 'package:flutter_offline_first_starter/sync/infrastructure/conflict_dao.dart';
import 'package:flutter_offline_first_starter/sync/infrastructure/sync_queue_dao.dart';

part 'app_database.g.dart';

/// The authoritative local SQLite database managed by Drift.
@DriftDatabase(
  tables: [TasksTable, SyncOperationsTable, ConflictsTable],
  daos: [TaskDao, SyncQueueDao, ConflictDao],
)
class AppDatabase extends _$AppDatabase {
  /// Default production constructor using platform-appropriate persistent storage.
  AppDatabase([QueryExecutor? executor]) : super(executor ?? openConnection());

  /// In-memory constructor for isolated, deterministic automated testing.
  AppDatabase.inMemory() : super(NativeDatabase.memory());

  /// Custom connection constructor for migration and reopen tests.
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (Migrator m) async {
        await m.createAll();
      },
      onUpgrade: (Migrator m, int from, int to) async {
        // Future migrations go here
      },
      beforeOpen: (details) async {
        // Enforce SQLite integrity constraints
        await customStatement('PRAGMA foreign_keys = ON;');
      },
    );
  }
}
