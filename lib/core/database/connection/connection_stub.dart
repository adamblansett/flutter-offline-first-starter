import 'package:drift/drift.dart';

/// Opens the platform-appropriate SQLite database connection.
QueryExecutor openConnection({String name = 'offline_first_starter'}) {
  throw UnsupportedError(
    'Cannot open a Drift database on this platform without dart.library.io or dart.library.js_interop.',
  );
}

/// Opens an isolated in-memory Drift database connection.
QueryExecutor openInMemoryConnection() {
  throw UnsupportedError(
    'Cannot open an in-memory Drift database on this platform without dart.library.io or dart.library.js_interop.',
  );
}
