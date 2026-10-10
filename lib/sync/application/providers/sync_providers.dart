import 'package:flutter_offline_first_starter/shared/providers/core_providers.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/conflict.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_result.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Reactive provider exposing live synchronization diagnostics.
final syncDiagnosticsProvider = StreamProvider<SyncDiagnostics>((ref) {
  final engine = ref.watch(syncEngineProvider);
  return engine.diagnosticsStream;
});

/// Reactive count of operations currently pending synchronization.
final pendingCountProvider = StreamProvider<int>((ref) {
  final repo = ref.watch(taskRepositoryProvider);
  return repo.watchPendingOperationsCount();
});

/// Reactive count of synchronization operations that encountered failures.
final failedCountProvider = StreamProvider<int>((ref) {
  final repo = ref.watch(taskRepositoryProvider);
  return repo.watchFailedOperationsCount();
});

/// Reactive stream of currently unresolved conflicts.
final unresolvedConflictsProvider = StreamProvider<List<ConflictRecord>>((ref) {
  final repo = ref.watch(taskRepositoryProvider);
  return repo.watchConflicts();
});
