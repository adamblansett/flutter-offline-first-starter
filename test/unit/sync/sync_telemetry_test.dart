import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/sync/application/sync_telemetry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SyncTelemetryCollector (Observability & APM Metrics)', () {
    late AppDatabase db;
    late TestClock clock;
    late SyncTelemetryCollector collector;

    setUp(() {
      db = AppDatabase.inMemory();
      clock = TestClock(initialTime: DateTime.utc(2026, 1, 1, 12, 0, 0));
      collector = SyncTelemetryCollector(db: db, clock: clock);
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'accurately calculates queue depth, retry counts, and max queue lag',
      () async {
        final now = clock.now();
        final tenMinutesAgo = now.subtract(const Duration(minutes: 10));

        // Add a pending operation created 10 minutes ago
        await db.syncQueueDao.enqueue(
          SyncOperationsTableCompanion.insert(
            id: 'op-1',
            entityType: 'task',
            entityId: 't-1',
            operationType: 'create',
            payload: '{}',
            status: const Value('pending'),
            createdAt: tenMinutesAgo,
            updatedAt: tenMinutesAgo,
            idempotencyKey: 'idemp-1',
            retryCount: const Value(2),
          ),
        );

        // Add a failed operation created 5 minutes ago
        await db.syncQueueDao.enqueue(
          SyncOperationsTableCompanion.insert(
            id: 'op-2',
            entityType: 'task',
            entityId: 't-2',
            operationType: 'update',
            payload: '{}',
            status: const Value('failed'),
            createdAt: now.subtract(const Duration(minutes: 5)),
            updatedAt: now.subtract(const Duration(minutes: 5)),
            idempotencyKey: 'idemp-2',
            retryCount: const Value(3),
          ),
        );

        final snapshot = await collector.collectSnapshot();

        expect(snapshot.pendingQueueDepth, 1);
        expect(snapshot.failedQueueDepth, 1);
        expect(snapshot.totalRetriesAcrossQueue, 5);
        expect(snapshot.maxQueueLag, const Duration(minutes: 10));
        expect(snapshot.isHealthy, isFalse); // Because failedQueueDepth > 0
      },
    );
  });
}
