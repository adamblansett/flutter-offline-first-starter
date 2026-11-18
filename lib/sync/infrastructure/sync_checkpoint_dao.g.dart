// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_checkpoint_dao.dart';

// ignore_for_file: type=lint
mixin _$SyncCheckpointDaoMixin on DatabaseAccessor<AppDatabase> {
  $SyncCheckpointsTableTable get syncCheckpointsTable =>
      attachedDatabase.syncCheckpointsTable;
  SyncCheckpointDaoManager get managers => SyncCheckpointDaoManager(this);
}

class SyncCheckpointDaoManager {
  final _$SyncCheckpointDaoMixin _db;
  SyncCheckpointDaoManager(this._db);
  $$SyncCheckpointsTableTableTableManager get syncCheckpointsTable =>
      $$SyncCheckpointsTableTableTableManager(
        _db.attachedDatabase,
        _db.syncCheckpointsTable,
      );
}
