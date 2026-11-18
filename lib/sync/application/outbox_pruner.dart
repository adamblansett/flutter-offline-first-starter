import 'package:drift/drift.dart';
import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/logging/app_logger.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:meta/meta.dart';

/// Diagnostics report produced after pruning old synchronization artifacts.
@immutable
class PruningReport {
  const PruningReport({
    required this.prunedOperationsCount,
    required this.prunedConflictsCount,
    required this.timestamp,
    required this.vacuumExecuted,
  });

  final int prunedOperationsCount;
  final int prunedConflictsCount;
  final DateTime timestamp;
  final bool vacuumExecuted;

  @override
  String toString() {
    return 'PruningReport(operations: $prunedOperationsCount, conflicts: $prunedConflictsCount, '
        'vacuum: $vacuumExecuted, at: $timestamp)';
  }
}

/// Housekeeping service that prunes acknowledged outbox records and compacts local storage.
class OutboxPruner {
  OutboxPruner({
    required this._db,
    this._clock = const SystemClock(),
    this._logger,
  });

  final AppDatabase _db;
  final Clock _clock;
  final AppLogger? _logger;

  /// Prunes completed operations and resolved conflicts older than [retentionPeriod].
  ///
  /// Optionally runs SQLite `incremental_vacuum` or full `VACUUM` to reclaim deleted pages.
  Future<PruningReport> prune({
    Duration retentionPeriod = const Duration(days: 7),
    bool executeVacuum = false,
  }) async {
    final now = _clock.now();
    final threshold = now.subtract(retentionPeriod);

    _logger?.info(
      'OutboxPruner: Pruning completed outbox operations before $threshold',
    );

    final prunedOps = await _db.syncQueueDao.purgeCompletedOperationsOlderThan(
      threshold,
    );

    // Prune resolved conflicts older than threshold
    final prunedConflicts =
        await (_db.delete(_db.conflictsTable)..where(
              (c) =>
                  c.isResolved.equals(true) &
                  c.detectedAt.isSmallerThanValue(threshold),
            ))
            .go();

    if (executeVacuum) {
      _logger?.info(
        'OutboxPruner: Executing database compaction (incremental_vacuum)',
      );
      try {
        await _db.customStatement('PRAGMA incremental_vacuum(50);');
      } catch (e) {
        _logger?.warning('OutboxPruner: vacuum error (non-fatal): $e');
      }
    }

    final report = PruningReport(
      prunedOperationsCount: prunedOps,
      prunedConflictsCount: prunedConflicts,
      timestamp: now,
      vacuumExecuted: executeVacuum,
    );

    _logger?.info('OutboxPruner: Pruning completed: $report');
    return report;
  }
}
