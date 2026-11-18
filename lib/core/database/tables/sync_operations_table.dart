import 'package:drift/drift.dart';

@DataClassName('SyncOperationEntry')
class SyncOperationsTable extends Table {
  @override
  String get tableName => 'sync_operations';

  TextColumn get id => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get operationType => text()(); // 'create', 'update', 'delete'
  TextColumn get payload => text()(); // JSON string
  TextColumn get status => text().withDefault(const Constant('pending'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get retryCount => integer().withDefault(const Constant(0))();
  IntColumn get maxRetries => integer().withDefault(const Constant(5))();
  DateTimeColumn get nextRetryAt => dateTime().nullable()();
  TextColumn get lastError => text().nullable()();
  BoolColumn get isRetryable => boolean().withDefault(const Constant(true))();
  TextColumn get idempotencyKey => text()();
  TextColumn get dependsOnOperationId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
