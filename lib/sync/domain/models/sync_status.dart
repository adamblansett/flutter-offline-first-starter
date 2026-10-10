/// Represents the synchronization status of an entity or queue item.
enum SyncStatus {
  /// Local changes match the acknowledged remote server state.
  synced,

  /// Local changes are persisted and waiting to be synchronized.
  pending,

  /// Changes are currently in-flight across the network.
  syncing,

  /// The most recent synchronization attempt failed and requires retry or attention.
  failed,

  /// A conflict was detected between local and remote state that requires resolution.
  conflict;

  bool get isSynced => this == SyncStatus.synced;
  bool get isPending => this == SyncStatus.pending;
  bool get isSyncing => this == SyncStatus.syncing;
  bool get isFailed => this == SyncStatus.failed;
  bool get isConflict => this == SyncStatus.conflict;
}
