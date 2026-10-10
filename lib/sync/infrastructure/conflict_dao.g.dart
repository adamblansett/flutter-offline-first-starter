// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'conflict_dao.dart';

// ignore_for_file: type=lint
mixin _$ConflictDaoMixin on DatabaseAccessor<AppDatabase> {
  $ConflictsTableTable get conflictsTable => attachedDatabase.conflictsTable;
  ConflictDaoManager get managers => ConflictDaoManager(this);
}

class ConflictDaoManager {
  final _$ConflictDaoMixin _db;
  ConflictDaoManager(this._db);
  $$ConflictsTableTableTableManager get conflictsTable =>
      $$ConflictsTableTableTableManager(
        _db.attachedDatabase,
        _db.conflictsTable,
      );
}
