import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Task Domain Entity', () {
    final now = DateTime.utc(2026, 1, 1, 12, 0, 0);

    test('validates valid task successfully', () {
      final task = Task(
        id: 'task-1',
        title: 'Review offline architecture',
        description: 'Ensure local SQLite is authoritative',
        createdAt: now,
        updatedAt: now,
      );

      final result = task.validate();
      expect(result.isSuccess, isTrue);
    });

    test('rejects empty or whitespace-only title', () {
      final task = Task(
        id: 'task-2',
        title: '   ',
        createdAt: now,
        updatedAt: now,
      );

      final result = task.validate();
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<ValidationFailure>());
      expect(
        result.failureOrNull?.message,
        contains('cannot be empty or whitespace only'),
      );
    });

    test('rejects title exceeding maximum character length', () {
      final longTitle = 'A' * (Task.maxTitleLength + 1);
      final task = Task(
        id: 'task-3',
        title: longTitle,
        createdAt: now,
        updatedAt: now,
      );

      final result = task.validate();
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<ValidationFailure>());
    });

    test('rejects description exceeding maximum length', () {
      final longDesc = 'D' * (Task.maxDescriptionLength + 1);
      final task = Task(
        id: 'task-4',
        title: 'Valid Title',
        description: longDesc,
        createdAt: now,
        updatedAt: now,
      );

      final result = task.validate();
      expect(result.isFailure, isTrue);
    });

    test('rejects invalid localRevision less than 1', () {
      final task = Task(
        id: 'task-5',
        title: 'Valid Title',
        localRevision: 0,
        createdAt: now,
        updatedAt: now,
      );

      final result = task.validate();
      expect(result.isFailure, isTrue);
    });

    test('copyWith creates modified copy preserving unmentioned fields', () {
      final task = Task(
        id: 'task-1',
        title: 'Original Title',
        description: 'Original Description',
        isCompleted: false,
        createdAt: now,
        updatedAt: now,
        syncStatus: SyncStatus.pending,
        localRevision: 1,
      );

      final updated = task.copyWith(
        title: 'Updated Title',
        isCompleted: true,
        localRevision: 2,
      );

      expect(updated.id, 'task-1');
      expect(updated.title, 'Updated Title');
      expect(updated.description, 'Original Description');
      expect(updated.isCompleted, isTrue);
      expect(updated.localRevision, 2);
      expect(updated.syncStatus, SyncStatus.pending);
    });

    test(
      'supports clearing optional description via clearDescription flag',
      () {
        final task = Task(
          id: 'task-1',
          title: 'Title',
          description: 'Existing Description',
          createdAt: now,
          updatedAt: now,
        );

        final cleared = task.copyWith(clearDescription: true);
        expect(cleared.description, isNull);
      },
    );

    test('implements value equality based on all properties', () {
      final taskA = Task(
        id: 'task-1',
        title: 'Same Title',
        createdAt: now,
        updatedAt: now,
      );

      final taskB = Task(
        id: 'task-1',
        title: 'Same Title',
        createdAt: now,
        updatedAt: now,
      );

      expect(taskA, equals(taskB));
      expect(taskA.hashCode, equals(taskB.hashCode));
    });
  });
}
