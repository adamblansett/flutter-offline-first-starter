# Cloud Sync Adapters Guide (Firebase Firestore & Supabase)

This guide explains how to swap the default in-memory `FakeRemoteApiClient` for a production backend using the starter kit's built-in **Cloud Firestore REST API v1** (`FirebaseSyncAdapter`) or **Supabase PostgREST v1** (`SupabaseSyncAdapter`) adapters.

Both adapters implement [`RemoteApiClient`](../lib/core/network/api_client.dart) over the project's existing `package:http` transport—requiring **zero native SDK plugins**, keeping headless CI fast, and preserving full compatibility with `SyncEngine`, `OAuth2TokenManager`, delta cursor pulls, batch synchronization, and `ConflictResolutionPage`.

---

## Adapter Comparison

| Capability | `FirebaseSyncAdapter` (Firestore REST v1) | `SupabaseSyncAdapter` (PostgREST v1) |
|---|---|---|
| **Import** | `package:flutter_offline_first_starter/core/network/adapters/sync_adapters.dart` | `package:flutter_offline_first_starter/core/network/adapters/sync_adapters.dart` |
| **Auth Headers** | `Authorization: Bearer <firebaseIdToken>`, optional `x-goog-api-key` | `apikey: <anonKey>`, `Authorization: Bearer <userJwt \| anonKey>` |
| **Token Refresh** | Built-in 401 retry via `OAuth2TokenManager` | Built-in 401 retry via `OAuth2TokenManager` |
| **Optimistic Concurrency** | `PATCH` with `currentDocument.exists=true`, `If-Match: "<rev>"`, incremented `revision`, 409/412 -> `ConflictFailure` + server hydration | Conditional `PATCH ?id=eq.<id>&revision=eq.<rev>` + `If-Match: "<rev>"`, maps 409/412 & empty `[]` -> `ConflictFailure` + server hydration |
| **Delta Pull (`fetchDelta`)** | `POST :runQuery` ordered by `updated_at ASC` (`limit + 1` lookahead) | `GET /rest/v1/<table>?updated_at=gt.<cursor>&order=updated_at.asc&limit=<limit+1>` |
| **Batch Sync (`syncBatch`)** | Atomic `POST :commit` with per-item conflict isolation fallback on 409/412 | Bulk upsert `POST` (`Prefer: resolution=merge-duplicates`) + bulk `DELETE ?id=in.(...)` + isolated optimistic updates |
| **Local Emulator URL** | `http://localhost:8080/v1` (`10.0.2.2:8080/v1` on Android emulator) | `http://localhost:54321` (`10.0.2.2:54321` on Android emulator) |

---

## 1. Wiring Firebase Cloud Firestore (`FirebaseSyncAdapter`)

### Riverpod Provider Override

Override `remoteApiClientProvider` in your app entrypoint (`lib/main.dart`):

```dart
import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/app/app.dart';
import 'package:flutter_offline_first_starter/core/network/adapters/sync_adapters.dart';
import 'package:flutter_offline_first_starter/core/network/token_refresh_interceptor.dart';
import 'package:flutter_offline_first_starter/shared/providers/core_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  final tokenManager = OAuth2TokenManager(
    onRefreshToken: () async {
      // Return a fresh Firebase Auth ID token from your auth layer:
      // e.g. return await FirebaseAuth.instance.currentUser?.getIdToken(true);
      return const String.fromEnvironment('FIREBASE_ID_TOKEN');
    },
  );

  runApp(
    ProviderScope(
      overrides: [
        remoteApiClientProvider.overrideWith((ref) {
          return FirebaseSyncAdapter(
            projectId: const String.fromEnvironment('FIREBASE_PROJECT_ID'),
            collectionPath: 'tasks', // Or 'users/$uid/tasks' for per-user collections
            apiKey: const String.fromEnvironment('FIREBASE_API_KEY'),
            tokenManager: tokenManager,
            logger: ref.watch(loggerProvider),
          );
        }),
      ],
      child: const OfflineFirstStarterApp(),
    ),
  );
}
```

### Local Development with Firebase Emulator Suite

Plain HTTP is rejected for production hosts, while local emulator hosts (`localhost`, `127.0.0.1`, `10.0.2.2`, `10.0.3.2`) are explicitly permitted:

```dart
final emulatorAdapter = FirebaseSyncAdapter(
  projectId: 'demo-offline-starter',
  baseUrl: 'http://localhost:8080/v1',
);
```

### Recommended Firestore Security Rules

To enforce authentication, document ownership, schema validation, and revision-based optimistic concurrency in Cloud Firestore, deploy rules like the following:

```firestore
rules_version = '2';

service cloud.firestore {
  match /databases/{database}/documents {
    // Scope tasks under each authenticated user: users/{userId}/tasks/{taskId}
    // (Configure FirebaseSyncAdapter(collectionPath: 'users/$uid/tasks'))
    match /users/{userId}/tasks/{taskId} {
      allow read: if request.auth != null && request.auth.uid == userId;

      allow create: if request.auth != null
        && request.auth.uid == userId
        && request.resource.data.id == taskId
        && request.resource.data.title is string
        && request.resource.data.title.size() > 0
        && request.resource.data.revision == 1;

      allow update: if request.auth != null
        && request.auth.uid == userId
        && request.resource.data.id == resource.data.id
        && request.resource.data.title is string
        && request.resource.data.title.size() > 0
        // Optimistic concurrency: client must advance revision by exactly +1
        && request.resource.data.revision == resource.data.revision + 1;

      allow delete: if request.auth != null && request.auth.uid == userId;
    }
  }
}
```

> **Note on Firestore `updated_at` Queries**: Firestore automatically creates single-field ascending indexes on `updated_at`, so `fetchDelta` (`runQuery` filtering `updated_at > cursor` ordered by `updated_at ASC`) works out of the box with no custom composite index required.

---

## 2. Wiring Supabase PostgREST (`SupabaseSyncAdapter`)

### Riverpod Provider Override

Override `remoteApiClientProvider` in your app entrypoint (`lib/main.dart`):

```dart
import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/app/app.dart';
import 'package:flutter_offline_first_starter/core/network/adapters/sync_adapters.dart';
import 'package:flutter_offline_first_starter/core/network/token_refresh_interceptor.dart';
import 'package:flutter_offline_first_starter/shared/providers/core_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  final tokenManager = OAuth2TokenManager(
    onRefreshToken: () async {
      // Return a fresh Supabase Auth access JWT after refreshing the session.
      return const String.fromEnvironment('SUPABASE_ACCESS_TOKEN');
    },
  );

  runApp(
    ProviderScope(
      overrides: [
        remoteApiClientProvider.overrideWith((ref) {
          return SupabaseSyncAdapter(
            supabaseUrl: const String.fromEnvironment('SUPABASE_URL'),
            anonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
            tableName: 'tasks',
            tokenManager: tokenManager,
            logger: ref.watch(loggerProvider),
          );
        }),
      ],
      child: const OfflineFirstStarterApp(),
    ),
  );
}
```

### Local Development with Supabase CLI

```dart
final localSupabaseAdapter = SupabaseSyncAdapter(
  supabaseUrl: 'http://localhost:54321',
  anonKey: '<local-supabase-anon-key>',
);
```

### Recommended Postgres Schema & Row Level Security (RLS) SQL

Run this migration in the Supabase SQL Editor or `supabase/migrations/`:

```sql
-- 1. Tasks table matching TaskDto JSON schema
create table if not exists public.tasks (
  id text primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  title text not null check (char_length(trim(title)) > 0),
  description text,
  is_completed boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  is_deleted boolean not null default false,
  revision integer not null default 1 check (revision >= 1)
);

-- 2. Index for fast cursor-based delta pull (updated_at > cursor ORDER BY updated_at ASC)
create index if not exists idx_tasks_user_updated_at
  on public.tasks (user_id, updated_at asc);

-- 3. Enable Row Level Security (RLS)
alter table public.tasks enable row level security;

create policy "Users can read their own tasks"
  on public.tasks
  for select
  to authenticated
  using (auth.uid() = user_id);

create policy "Users can insert their own tasks"
  on public.tasks
  for insert
  to authenticated
  with check (auth.uid() = user_id and revision = 1);

create policy "Users can update their own tasks"
  on public.tasks
  for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create policy "Users can delete their own tasks"
  on public.tasks
  for delete
  to authenticated
  using (auth.uid() = user_id);

-- 4. Optional trigger to enforce server-authoritative updated_at timestamps
create or replace function public.set_tasks_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := timezone('utc', now());
  return new;
end;
$$;

drop trigger if exists trg_tasks_updated_at on public.tasks;
create trigger trg_tasks_updated_at
  before update on public.tasks
  for each row
  execute function public.set_tasks_updated_at();
```

### How Optimistic Concurrency Works on Supabase

When `SyncEngine` pushes an update at revision `r`, `SupabaseSyncAdapter` executes:

```http
PATCH /rest/v1/tasks?id=eq.<id>&revision=eq.<r>
Prefer: return=representation
If-Match: "<r>"
```

with `"revision": r + 1` in the request body:
1. If the server row is still at revision `r`, Postgres updates it atomically to `r + 1` and returns the updated row.
2. If another client already advanced the row to `r + k`, Postgres matches zero rows and returns `200 []` (or a custom trigger returns `409 Conflict`).
3. `SupabaseSyncAdapter` performs a targeted `GET /rest/v1/tasks?id=eq.<id>&limit=1`:
   - If the row exists at a newer revision, it throws `ConflictFailure` containing the authoritative server row so `SyncEngine` records a `ConflictRecord` for `ConflictResolutionPage`.
   - If the row no longer exists, it throws `NotFoundFailure` so `SyncEngine` marks the stale update non-retryable instead of looping forever.

---

## 3. Verifying Adapters Locally

Run the dedicated adapter test suite, static analysis, and build verification:

```bash
flutter analyze
flutter test test/unit/adapters/
flutter test
flutter build bundle --debug
```
