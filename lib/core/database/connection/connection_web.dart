import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';
import 'package:drift_flutter/drift_flutter.dart';

/// Opens a persistent web/WASM SQLite database connection using Drift's
/// OPFS/IndexedDB backend selection.
///
/// Requires `sqlite3.wasm` and `drift_worker.js` to be served from `web/`.
QueryExecutor openConnection({String name = 'offline_first_starter'}) {
  return driftDatabase(
    name: name,
    web: DriftWebOptions(
      sqlite3Wasm: Uri.parse('sqlite3.wasm'),
      driftWorker: Uri.parse('drift_worker.js'),
    ),
  );
}

/// Opens an ephemeral web/WASM SQLite database for browser previews or tests.
QueryExecutor openInMemoryConnection() {
  return DatabaseConnection.delayed(
    Future<DatabaseConnection>(() async {
      final result = await WasmDatabase.open(
        databaseName: 'offline_first_starter_memory',
        sqlite3Uri: Uri.parse('sqlite3.wasm'),
        driftWorkerUri: Uri.parse('drift_worker.js'),
      );
      return DatabaseConnection(result.resolvedExecutor);
    }),
  );
}
