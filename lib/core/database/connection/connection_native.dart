import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart';

/// Opens a native SQLite database connection managed in a background isolate.
QueryExecutor openConnection({String name = 'offline_first_starter'}) {
  return driftDatabase(name: name);
}

/// Opens an isolated in-memory native SQLite database for automated testing.
QueryExecutor openInMemoryConnection() {
  return NativeDatabase.memory();
}
