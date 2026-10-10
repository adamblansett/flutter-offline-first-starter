import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

/// Opens the platform-appropriate SQLite database connection.
///
/// Uses `drift_flutter` to manage background isolates, file paths,
/// and web storage transparently across mobile, desktop, and web.
QueryExecutor openConnection({String name = 'offline_first_starter'}) {
  return driftDatabase(name: name);
}
