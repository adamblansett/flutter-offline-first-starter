/// Production-ready backend sync adapters implementing [RemoteApiClient].
///
/// Import this library to wire either Cloud Firestore REST API v1
/// ([FirebaseSyncAdapter]) or Supabase PostgREST v1 ([SupabaseSyncAdapter])
/// into the starter's `remoteApiClientProvider` and `SyncEngine`.
library;

export 'firebase_sync_adapter.dart';
export 'supabase_sync_adapter.dart';
