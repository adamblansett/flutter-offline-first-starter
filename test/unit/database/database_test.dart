import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  group('AppDatabase & DAOs (SQLite Persistence)', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.inMemory();
    });

    tearDown(() async {
      await db.close();
    });

    test('initializes schema and table creation cleanly', () async {
      expect(db.schemaVersion, 2);
      final tasks = await db.taskDao.getAllTasks();
      expect(tasks, isEmpty);
    });

    test('performs CRUD operations on tasks table', () async {
      final now = DateTime.utc(2026, 1, 1, 10, 0, 0);

      // Create
      await db.taskDao.insertTask(
        TasksTableCompanion.insert(
          id: 'task-1',
          title: 'Initial Title',
          description: const Value('Initial Description'),
          createdAt: now,
          updatedAt: now,
        ),
      );

      var task = await db.taskDao.getTaskById('task-1');
      expect(task, isNotNull);
      expect(task?.title, 'Initial Title');
      expect(task?.isCompleted, isFalse);

      // Update
      await db.taskDao.updateTaskEntry(
        TasksTableCompanion(
          id: const Value('task-1'),
          title: const Value('Modified Title'),
          isCompleted: const Value(true),
          updatedAt: Value(now.add(const Duration(minutes: 5))),
        ),
      );

      task = await db.taskDao.getTaskById('task-1');
      expect(task?.title, 'Modified Title');
      expect(task?.isCompleted, isTrue);

      // Soft delete (tombstone)
      await db.taskDao.softDeleteTask(
        'task-1',
        now.add(const Duration(minutes: 10)),
      );
      task = await db.taskDao.getTaskById('task-1');
      expect(task?.isDeleted, isTrue);

      // Default getAllTasks hides soft-deleted records
      final activeTasks = await db.taskDao.getAllTasks();
      expect(activeTasks, isEmpty);

      final allTasks = await db.taskDao.getAllTasks(includeDeleted: true);
      expect(allTasks.length, 1);

      // Purge
      await db.taskDao.purgeTask('task-1');
      final purged = await db.taskDao.getTaskById('task-1');
      expect(purged, isNull);
    });

    test(
      'reactive query updates emit new list automatically on insert',
      () async {
        final now = DateTime.utc(2026, 1, 1);

        final streamExpectation = expectLater(
          db.taskDao.watchAllTasks(),
          emitsInOrder([isEmpty, hasLength(1)]),
        );

        await Future<void>.delayed(Duration.zero);

        await db.taskDao.insertTask(
          TasksTableCompanion.insert(
            id: 'reactive-1',
            title: 'Reactive Task',
            createdAt: now,
            updatedAt: now,
          ),
        );

        await streamExpectation;
      },
    );

    test('transaction rolls back all changes if an error is thrown', () async {
      final now = DateTime.utc(2026, 1, 1);

      try {
        await db.transaction(() async {
          await db.taskDao.insertTask(
            TasksTableCompanion.insert(
              id: 'rollback-task',
              title: 'Will Rollback',
              createdAt: now,
              updatedAt: now,
            ),
          );

          await db.syncQueueDao.enqueue(
            SyncOperationsTableCompanion.insert(
              id: 'rollback-op',
              entityType: 'task',
              entityId: 'rollback-task',
              operationType: 'create',
              payload: '{}',
              createdAt: now,
              updatedAt: now,
              idempotencyKey: 'key-1',
            ),
          );

          throw StateError('Simulated crash during transaction');
        });
      } catch (e) {
        expect(e, isA<StateError>());
      }

      // Assert neither table contains uncommitted rows
      final task = await db.taskDao.getTaskById('rollback-task');
      expect(task, isNull);

      final pendingOps = await db.syncQueueDao.getPendingOperations();
      expect(pendingOps, isEmpty);
    });

    test(
      'recovers orphaned in_flight operations back to pending status',
      () async {
        final now = DateTime.utc(2026, 1, 1);

        await db.syncQueueDao.enqueue(
          SyncOperationsTableCompanion.insert(
            id: 'op-inflight',
            entityType: 'task',
            entityId: 'task-1',
            operationType: 'create',
            payload: '{}',
            status: const Value('in_flight'),
            createdAt: now,
            updatedAt: now,
            idempotencyKey: 'key-2',
          ),
        );

        final recoveredCount = await db.syncQueueDao
            .recoverOrphanedInFlightOperations(now);
        expect(recoveredCount, 1);

        final pendingOps = await db.syncQueueDao.getPendingOperations();
        expect(pendingOps.length, 1);
        expect(pendingOps.first.status, 'pending');
      },
    );

    test(
      'persists data across database close and reopen with file-backed SQLite',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('drift_test_');
        final dbFile = File('${tempDir.path}/persistence_test.sqlite');

        try {
          // 1. Open database, write data, and close
          final db1 = AppDatabase.forTesting(NativeDatabase(dbFile));
          final now = DateTime.utc(2026, 1, 1);
          await db1.taskDao.insertTask(
            TasksTableCompanion.insert(
              id: 'durable-task',
              title: 'Durable across reopen',
              createdAt: now,
              updatedAt: now,
            ),
          );
          await db1.close();

          // 2. Reopen same database file with fresh connection
          final db2 = AppDatabase.forTesting(NativeDatabase(dbFile));
          final recovered = await db2.taskDao.getTaskById('durable-task');
          expect(recovered, isNotNull);
          expect(recovered?.title, 'Durable across reopen');
          await db2.close();
        } finally {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        }
      },
    );

    test(
      'AppDatabase.inMemory opens via conditional openInMemoryConnection()',
      () async {
        final memDb = AppDatabase.inMemory();
        try {
          expect(memDb.schemaVersion, 2);
          final tasks = await memDb.taskDao.getAllTasks();
          expect(tasks, isEmpty);
        } finally {
          await memDb.close();
        }
      },
    );
  });
}
