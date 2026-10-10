import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/result/result.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/repositories/task_repository.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:flutter_test/flutter_test.dart';

class MockTaskRepository implements TaskRepository {
  Task? lastResolvedTask;
  String? lastResolvedTaskId;

  @override
  Future<Result<void>> resolveConflict(String taskId, Task resolvedTask) async {
    lastResolvedTaskId = taskId;
    lastResolvedTask = resolvedTask;
    return const Result.success(null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('ConflictResolver', () {
    late MockTaskRepository repository;
    late ConflictResolver resolver;

    final conflict = ConflictRecord(
      id: 'conflict-1',
      taskId: 'task-100',
      operationId: 'op-1',
      localTitle: 'Client Task Title',
      localDescription: 'Client Description',
      localIsCompleted: false,
      localRevision: 2,
      serverTitle: 'Server Task Title',
      serverDescription: 'Server Description',
      serverIsCompleted: true,
      serverRevision: 5,
      detectedAt: DateTime.utc(2026, 1, 1, 12, 0, 0),
    );

    setUp(() {
      repository = MockTaskRepository();
      resolver = ConflictResolver(repository: repository);
    });

    test(
      'Server-Wins strategy adopts server values and marks synced',
      () async {
        final result = await resolver.resolve(
          conflict: conflict,
          strategy: ConflictResolutionStrategy.serverWins,
        );

        expect(result.isSuccess, isTrue);
        expect(repository.lastResolvedTaskId, 'task-100');
        expect(repository.lastResolvedTask?.title, 'Server Task Title');
        expect(repository.lastResolvedTask?.description, 'Server Description');
        expect(repository.lastResolvedTask?.isCompleted, isTrue);
        expect(repository.lastResolvedTask?.syncStatus, SyncStatus.synced);
        expect(repository.lastResolvedTask?.localRevision, 5);
        expect(repository.lastResolvedTask?.remoteRevision, 5);
      },
    );

    test('Client-Wins strategy adopts client values and increments revision past server', () async {
      final result = await resolver.resolve(
        conflict: conflict,
        strategy: ConflictResolutionStrategy.clientWins,
      );

      expect(result.isSuccess, isTrue);
      expect(repository.lastResolvedTaskId, 'task-100');
      expect(repository.lastResolvedTask?.title, 'Client Task Title');
      expect(repository.lastResolvedTask?.description, 'Client Description');
      expect(repository.lastResolvedTask?.isCompleted, isFalse);
      expect(repository.lastResolvedTask?.syncStatus, SyncStatus.pending);
      // Client revision bumped higher than server revision (5 + 1 = 6)
      expect(repository.lastResolvedTask?.localRevision, 6);
      expect(repository.lastResolvedTask?.remoteRevision, 5);
    });

    test('Manual strategy uses explicitly provided task state', () async {
      final customTask = Task(
        id: 'task-100',
        title: 'Merged Best Title',
        description: 'Merged Description',
        isCompleted: true,
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1),
        syncStatus: SyncStatus.pending,
        localRevision: 6,
      );

      final result = await resolver.resolve(
        conflict: conflict,
        strategy: ConflictResolutionStrategy.manual,
        manualTask: customTask,
      );

      expect(result.isSuccess, isTrue);
      expect(repository.lastResolvedTask?.title, 'Merged Best Title');
    });

    test(
      'Manual strategy returns ValidationFailure when manualTask is omitted',
      () async {
        final result = await resolver.resolve(
          conflict: conflict,
          strategy: ConflictResolutionStrategy.manual,
          manualTask: null,
        );

        expect(result.isFailure, isTrue);
        expect(result.failureOrNull, isA<ValidationFailure>());
      },
    );
  });
}
