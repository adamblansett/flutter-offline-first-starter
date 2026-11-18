import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/repositories/offline_first_task_repository.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_offline_first_starter/sync/domain/field_merger.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Field-Level / Granular Conflict Merging', () {
    const merger = FieldLevelMerger();
    final now = DateTime.utc(2026, 1, 1, 12, 0, 0);

    test('cleanly merges non-overlapping property edits', () {
      // Local client updated description; Remote server marked task completed
      final conflict = ConflictRecord(
        id: 'c-1',
        taskId: 'task-1',
        operationId: 'op-1',
        localTitle: 'Base Title',
        localDescription: 'Local Updated Description',
        localIsCompleted: false,
        localRevision: 2,
        serverTitle: 'Base Title',
        serverDescription: 'Original Description',
        serverIsCompleted: true,
        serverRevision: 3,
        detectedAt: now,
      );

      final result = merger.merge(
        conflict: conflict,
        baseTitle: 'Base Title',
        baseDescription: 'Original Description',
        baseIsCompleted: false,
      );

      expect(result.hadCollisions, isFalse);
      expect(result.collidingFields, isEmpty);
      expect(result.mergedTask.title, 'Base Title');
      expect(result.mergedTask.description, 'Local Updated Description');
      expect(result.mergedTask.isCompleted, isTrue); // Taken from server!
      expect(
        result.mergedTask.syncStatus,
        SyncStatus.pending,
      ); // Local edit needs sync
    });

    test('detects collision when both client and server modify the same property differently', () {
      final conflict = ConflictRecord(
        id: 'c-2',
        taskId: 'task-2',
        operationId: 'op-2',
        localTitle: 'Client Changed Title',
        localIsCompleted: false,
        localRevision: 2,
        serverTitle: 'Server Changed Title',
        serverIsCompleted: false,
        serverRevision: 3,
        detectedAt: now,
      );

      final result = merger.merge(conflict: conflict, baseTitle: 'Base Title');

      expect(result.hadCollisions, isTrue);
      expect(result.collidingFields, contains('title'));
    });

    test('ConflictResolver with fieldLevelMerge strategy applies merged task into repository', () async {
      final db = AppDatabase.inMemory();
      final clock = TestClock(initialTime: now);
      final repository = OfflineFirstTaskRepository(db: db, clock: clock);
      final resolver = ConflictResolver(
        repository: repository,
        defaultStrategy: ConflictResolutionStrategy.fieldLevelMerge,
      );

      final createRes = await repository.createTask(
        title: 'Original Title',
        description: 'Original Desc',
      );
      final task = createRes.dataOrNull!;

      final conflict = ConflictRecord(
        id: 'c-3',
        taskId: task.id,
        operationId: 'op-3',
        localTitle: 'Original Title',
        localDescription: 'Client Changed Description',
        localIsCompleted: false,
        localRevision: 2,
        serverTitle: 'Server Changed Title',
        serverDescription: 'Original Desc',
        serverIsCompleted: false,
        serverRevision: 3,
        detectedAt: now,
      );

      final res = await resolver.resolve(conflict: conflict);
      expect(res.isSuccess, isTrue);

      final resolved = await repository.getTaskById(task.id);
      expect(resolved?.title, 'Server Changed Title');
      expect(resolved?.description, 'Client Changed Description');

      await db.close();
    });
  });
}
