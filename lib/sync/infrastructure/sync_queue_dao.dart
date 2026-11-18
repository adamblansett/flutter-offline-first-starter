import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/database/tables/sync_operations_table.dart';

part 'sync_queue_dao.g.dart';

@DriftAccessor(tables: [SyncOperationsTable])
class SyncQueueDao extends DatabaseAccessor<AppDatabase>
    with _$SyncQueueDaoMixin {
  SyncQueueDao(super.db);

  /// Enqueues a synchronization operation.
  Future<void> enqueue(SyncOperationsTableCompanion companion) {
    return into(syncOperationsTable).insert(companion);
  }

  /// Retrieves eligible operations awaiting dispatch to the remote server, respecting dependency ordering.
  Future<List<SyncOperationEntry>> getPendingOperations({
    int limit = 50,
    DateTime? eligibleBefore,
  }) async {
    final rawEligible =
        await (select(syncOperationsTable)
              ..where((o) {
                final isDirectPending = o.status.equals('pending');
                final isEligibleRetry =
                    o.status.equals('failed') &
                    o.isRetryable.equals(true) &
                    o.retryCount.isSmallerThan(o.maxRetries) &
                    (eligibleBefore != null
                        ? (o.nextRetryAt.isNull() |
                              o.nextRetryAt.isSmallerOrEqualValue(
                                eligibleBefore,
                              ))
                        : const Constant(true));
                return isDirectPending | isEligibleRetry;
              })
              ..orderBy([(o) => OrderingTerm.asc(o.createdAt)])
              ..limit(limit * 2))
            .get();

    // Enforce dependency graph (DAG) ordering:
    // If an operation depends on a parent operation that is not yet completed,
    // defer its dispatch.
    final result = <SyncOperationEntry>[];
    for (final op in rawEligible) {
      if (op.dependsOnOperationId != null) {
        final parent =
            await (select(syncOperationsTable)
                  ..where((p) => p.id.equals(op.dependsOnOperationId!)))
                .getSingleOrNull();
        if (parent != null && parent.status != 'completed') {
          continue;
        }
      }
      result.add(op);
      if (result.length >= limit) break;
    }

    return result;
  }

  /// Marks an operation as in-flight across the network.
  Future<void> markInFlight(String id, DateTime updatedAt) {
    return (update(syncOperationsTable)..where((o) => o.id.equals(id))).write(
      SyncOperationsTableCompanion(
        status: const Value('in_flight'),
        updatedAt: Value(updatedAt),
      ),
    );
  }

  /// Marks an operation as successfully completed and synchronized.
  Future<void> markCompleted(String id, DateTime updatedAt) {
    return (update(syncOperationsTable)..where((o) => o.id.equals(id))).write(
      SyncOperationsTableCompanion(
        status: const Value('completed'),
        updatedAt: Value(updatedAt),
      ),
    );
  }

  /// Records a failure on an operation, increments its retry count, and sets the next eligible retry time.
  Future<void> markFailed(
    String id, {
    required String error,
    required bool isRetryable,
    DateTime? nextRetryAt,
    required DateTime updatedAt,
  }) async {
    final existing = await (select(
      syncOperationsTable,
    )..where((o) => o.id.equals(id))).getSingleOrNull();
    final newRetryCount = (existing?.retryCount ?? 0) + 1;

    await (update(syncOperationsTable)..where((o) => o.id.equals(id))).write(
      SyncOperationsTableCompanion(
        status: const Value('failed'),
        retryCount: Value(newRetryCount),
        lastError: Value(error),
        isRetryable: Value(isRetryable),
        nextRetryAt: Value(nextRetryAt),
        updatedAt: Value(updatedAt),
      ),
    );
  }

  /// Marks an operation as encountering a conflict.
  Future<void> markConflict(String id, DateTime updatedAt) {
    return (update(syncOperationsTable)..where((o) => o.id.equals(id))).write(
      SyncOperationsTableCompanion(
        status: const Value('conflict'),
        updatedAt: Value(updatedAt),
      ),
    );
  }

  /// Recovers operations left in `in_flight` state on app restart or crash.
  Future<int> recoverOrphanedInFlightOperations(DateTime now) {
    return (update(
      syncOperationsTable,
    )..where((o) => o.status.equals('in_flight'))).write(
      SyncOperationsTableCompanion(
        status: const Value('pending'),
        updatedAt: Value(now),
      ),
    );
  }

  /// Watches count of pending and in-flight operations.
  Stream<int> watchPendingCount() {
    final countExp = syncOperationsTable.id.count();
    final query = selectOnly(syncOperationsTable)
      ..addColumns([countExp])
      ..where(
        syncOperationsTable.status.equals('pending') |
            syncOperationsTable.status.equals('in_flight'),
      );

    return query.map((row) => row.read(countExp) ?? 0).watchSingle();
  }

  /// Watches count of failed operations requiring retry or intervention.
  Stream<int> watchFailedCount() {
    final countExp = syncOperationsTable.id.count();
    final query = selectOnly(syncOperationsTable)
      ..addColumns([countExp])
      ..where(syncOperationsTable.status.equals('failed'));

    return query.map((row) => row.read(countExp) ?? 0).watchSingle();
  }

  /// Retrieves the latest pending or failed operation for an entity, if any (for coalescing).
  Future<SyncOperationEntry?> getLatestPendingForEntity(String entityId) {
    return (select(syncOperationsTable)
          ..where(
            (o) =>
                o.entityId.equals(entityId) &
                (o.status.equals('pending') | o.status.equals('failed')),
          )
          ..orderBy([(o) => OrderingTerm.desc(o.createdAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  /// Deletes completed operations older than the specified age to avoid database bloat.
  Future<int> purgeCompletedOperationsOlderThan(DateTime threshold) {
    return (delete(syncOperationsTable)..where(
          (o) =>
              o.status.equals('completed') &
              o.updatedAt.isSmallerThanValue(threshold),
        ))
        .go();
  }

  /// Deletes an operation record by ID.
  Future<int> deleteOperation(String id) {
    return (delete(syncOperationsTable)..where((o) => o.id.equals(id))).go();
  }

  /// Updates the payload, timestamp, and idempotency key of an existing pending operation (mutation coalescing).
  Future<void> updatePendingPayload(
    String id, {
    required String payload,
    required DateTime updatedAt,
    required String idempotencyKey,
  }) {
    return (update(syncOperationsTable)..where((o) => o.id.equals(id))).write(
      SyncOperationsTableCompanion(
        payload: Value(payload),
        updatedAt: Value(updatedAt),
        idempotencyKey: Value(idempotencyKey),
      ),
    );
  }

  /// Checks if there are active pending or in-flight operations for an entity, excluding an optional operation ID.
  Future<bool> hasRemainingPendingOrInFlight(
    String entityId, {
    String? excludeOperationId,
  }) async {
    final countExp = syncOperationsTable.id.count();
    final query = selectOnly(syncOperationsTable)
      ..addColumns([countExp])
      ..where(
        syncOperationsTable.entityId.equals(entityId) &
            (syncOperationsTable.status.equals('pending') |
                syncOperationsTable.status.equals('in_flight')) &
            (excludeOperationId != null
                ? syncOperationsTable.id.equals(excludeOperationId).not()
                : const Constant(true)),
      );
    final count = await query.map((row) => row.read(countExp) ?? 0).getSingle();
    return count > 0;
  }

  /// Clears any operations in `conflict` status for a specific entity once resolved.
  Future<int> clearConflictedOperationsForEntity(String entityId) {
    return (delete(syncOperationsTable)..where(
          (o) => o.entityId.equals(entityId) & o.status.equals('conflict'),
        ))
        .go();
  }

  /// Deletes all queued operations for a specific entity.
  Future<int> deleteOperationsForEntity(String entityId) {
    return (delete(
      syncOperationsTable,
    )..where((o) => o.entityId.equals(entityId))).go();
  }
}
