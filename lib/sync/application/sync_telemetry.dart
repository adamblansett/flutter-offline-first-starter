import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:meta/meta.dart';

/// Instantaneous telemetry metrics snapshot for synchronization health observability.
@immutable
class SyncTelemetrySnapshot {
  const SyncTelemetrySnapshot({
    required this.timestamp,
    required this.pendingQueueDepth,
    required this.failedQueueDepth,
    required this.unresolvedConflictsCount,
    required this.maxQueueLag,
    required this.totalRetriesAcrossQueue,
  });

  final DateTime timestamp;
  final int pendingQueueDepth;
  final int failedQueueDepth;
  final int unresolvedConflictsCount;

  /// Duration the oldest pending/failed item has been waiting in the queue.
  final Duration maxQueueLag;

  final int totalRetriesAcrossQueue;

  bool get isHealthy =>
      failedQueueDepth == 0 &&
      unresolvedConflictsCount == 0 &&
      maxQueueLag < const Duration(hours: 1);

  @override
  String toString() {
    return 'SyncTelemetrySnapshot(pending: $pendingQueueDepth, failed: $failedQueueDepth, '
        'conflicts: $unresolvedConflictsCount, maxLag: ${maxQueueLag.inSeconds}s, '
        'healthy: $isHealthy)';
  }
}

/// Computes queue metrics, queue lag, and error rates for diagnostics dashboards and APM tools.
class SyncTelemetryCollector {
  SyncTelemetryCollector({
    required this._db,
    this._clock = const SystemClock(),
  });

  final AppDatabase _db;
  final Clock _clock;

  /// Gathers a single instantaneous snapshot of synchronization health metrics.
  Future<SyncTelemetrySnapshot> collectSnapshot() async {
    final now = _clock.now();

    final allPendingOrFailed =
        await (_db.select(_db.syncOperationsTable)..where(
              (o) => o.status.equals('pending') | o.status.equals('failed'),
            ))
            .get();

    final pendingCount = allPendingOrFailed
        .where((o) => o.status == 'pending')
        .length;
    final failedCount = allPendingOrFailed
        .where((o) => o.status == 'failed')
        .length;

    Duration maxLag = Duration.zero;
    int totalRetries = 0;

    for (final op in allPendingOrFailed) {
      final lag = now.difference(op.createdAt);
      if (lag > maxLag) {
        maxLag = lag;
      }
      totalRetries += op.retryCount;
    }

    final unresolvedConflicts = await _db.conflictDao.getUnresolvedConflicts();

    return SyncTelemetrySnapshot(
      timestamp: now,
      pendingQueueDepth: pendingCount,
      failedQueueDepth: failedCount,
      unresolvedConflictsCount: unresolvedConflicts.length,
      maxQueueLag: maxLag,
      totalRetriesAcrossQueue: totalRetries,
    );
  }
}
