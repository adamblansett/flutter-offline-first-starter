import 'package:drift/drift.dart';

@DataClassName('TaskEntry')
class TasksTable extends Table {
  @override
  String get tableName => 'tasks';

  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get description => text().nullable()();
  BoolColumn get isCompleted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();
  IntColumn get localRevision => integer().withDefault(const Constant(1))();
  IntColumn get remoteRevision => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
