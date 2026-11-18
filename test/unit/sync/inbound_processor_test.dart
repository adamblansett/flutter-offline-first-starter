import 'dart:async';

import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/repositories/offline_first_task_repository.dart';
import 'package:flutter_offline_first_starter/sync/application/inbound_sync_processor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('InboundSyncProcessor (Real-Time Server Push)', () {
    late AppDatabase db;
    late OfflineFirstTaskRepository repository;
    late InboundSyncProcessor processor;

    setUp(() {
      db = AppDatabase.inMemory();
      repository = OfflineFirstTaskRepository(
        db: db,
        clock: const SystemClock(),
      );
      processor = InboundSyncProcessor(repository: repository);
    });

    tearDown(() async {
      processor.dispose();
      await db.close();
    });

    test(
      'reconciles real-time push events delivered via event stream',
      () async {
        final controller = StreamController<InboundChangeEvent>();
        processor.startListening(controller.stream);

        final now = DateTime.now().toUtc();
        final event = InboundChangeEvent(
          collection: 'task',
          source: 'websocket',
          timestamp: now,
          items: [
            TaskDto(
              id: 'push-task-1',
              title: 'Push Notified Task',
              description: 'Delivered via WebSocket',
              isCompleted: false,
              createdAt: now,
              updatedAt: now,
              revision: 1,
            ),
          ],
        );

        controller.add(event);

        // Yield event loop
        await Future<void>.delayed(Duration.zero);

        final localTasks = await repository.getTasks();
        expect(localTasks.length, 1);
        expect(localTasks.first.id, 'push-task-1');
        expect(localTasks.first.title, 'Push Notified Task');
        expect(processor.totalProcessedEvents, 1);

        await controller.close();
      },
    );
  });
}
