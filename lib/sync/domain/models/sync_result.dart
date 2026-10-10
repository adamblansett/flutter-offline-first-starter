import 'package:meta/meta.dart';

/// Structured outcome of a single synchronization cycle.
@immutable
class SyncResult {
  const SyncResult({
    required this.operationsProcessed,
    required this.operationsSucceeded,
    required this.operationsFailed,
    required this.conflictsDetected,
    required this.timestamp,
    this.sanitizedError,
  });

  /// An empty or no-op sync result when no pending operations exist.
  factory SyncResult.empty({DateTime? timestamp}) {
    return SyncResult(
      operationsProcessed: 0,
      operationsSucceeded: 0,
      operationsFailed: 0,
      conflictsDetected: 0,
      timestamp: timestamp ?? DateTime.now().toUtc(),
    );
  }

  final int operationsProcessed;
  final int operationsSucceeded;
  final int operationsFailed;
  final int conflictsDetected;
  final DateTime timestamp;
  final String? sanitizedError;

  bool get isSuccess =>
      operationsFailed == 0 && conflictsDetected == 0 && sanitizedError == null;

  @override
  String toString() {
    return 'SyncResult(processed: $operationsProcessed, succeeded: $operationsSucceeded, '
        'failed: $operationsFailed, conflicts: $conflictsDetected, success: $isSuccess)';
  }
}

/// Aggregated synchronization diagnostics for observability and UI status widgets.
@immutable
class SyncDiagnostics {
  const SyncDiagnostics({
    this.lastSyncAttempt,
    this.lastSuccessfulSync,
    this.pendingCount = 0,
    this.inFlightCount = 0,
    this.failedCount = 0,
    this.conflictCount = 0,
    this.totalProcessedCount = 0,
    this.isSyncing = false,
    this.lastErrorCategory,
  });

  final DateTime? lastSyncAttempt;
  final DateTime? lastSuccessfulSync;
  final int pendingCount;
  final int inFlightCount;
  final int failedCount;
  final int conflictCount;
  final int totalProcessedCount;
  final bool isSyncing;
  final String? lastErrorCategory;

  SyncDiagnostics copyWith({
    DateTime? lastSyncAttempt,
    DateTime? lastSuccessfulSync,
    int? pendingCount,
    int? inFlightCount,
    int? failedCount,
    int? conflictCount,
    int? totalProcessedCount,
    bool? isSyncing,
    String? lastErrorCategory,
    bool clearLastError = false,
  }) {
    return SyncDiagnostics(
      lastSyncAttempt: lastSyncAttempt ?? this.lastSyncAttempt,
      lastSuccessfulSync: lastSuccessfulSync ?? this.lastSuccessfulSync,
      pendingCount: pendingCount ?? this.pendingCount,
      inFlightCount: inFlightCount ?? this.inFlightCount,
      failedCount: failedCount ?? this.failedCount,
      conflictCount: conflictCount ?? this.conflictCount,
      totalProcessedCount: totalProcessedCount ?? this.totalProcessedCount,
      isSyncing: isSyncing ?? this.isSyncing,
      lastErrorCategory: clearLastError
          ? null
          : (lastErrorCategory ?? this.lastErrorCategory),
    );
  }

  @override
  String toString() {
    return 'SyncDiagnostics(pending: $pendingCount, failed: $failedCount, '
        'conflicts: $conflictCount, syncing: $isSyncing, lastSuccess: $lastSuccessfulSync)';
  }
}
