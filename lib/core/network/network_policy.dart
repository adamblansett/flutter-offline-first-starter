/// Policy governing which network types are permitted to execute synchronization.
enum SyncNetworkPolicy {
  /// Allows synchronization on any network (cellular, metered, Wi-Fi, Ethernet).
  any,

  /// Restricts synchronization strictly to unmetered connections (Wi-Fi, Ethernet).
  unmeteredOnly,
}
