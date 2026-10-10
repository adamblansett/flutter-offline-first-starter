import 'package:drift/drift.dart';

@DataClassName('ConflictEntry')
class ConflictsTable extends Table {
  @override
  String get tableName => 'conflicts';

  TextColumn get id => text()();
  TextColumn get taskId => text()();
  TextColumn get operationId => text()();
  TextColumn get localTitle => text()();
  TextColumn get localDescription => text().nullable()();
  BoolColumn get localIsCompleted => boolean()();
  IntColumn get localRevision => integer()();
  TextColumn get serverTitle => text()();
  TextColumn get serverDescription => text().nullable()();
  BoolColumn get serverIsCompleted => boolean()();
  IntColumn get serverRevision => integer()();
  DateTimeColumn get detectedAt => dateTime()();
  BoolColumn get isResolved => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}
