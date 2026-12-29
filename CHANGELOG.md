# Changelog

All notable changes to the Flutter Offline-First Starter Kit will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.3.0] - 2026-12-29

### Added
- **Drift Web/WASM Database Adapter (`lib/core/database/connection/`)**:
  - Replaced the direct `package:drift/native.dart` import in `AppDatabase` with conditional platform exports (`connection.dart`, `connection_stub.dart`, `connection_native.dart`, `connection_web.dart`).
  - Native platforms use `driftDatabase(name: name)` / `NativeDatabase.memory()`; Web platforms use `DriftWebOptions` (`sqlite3.wasm` + `drift_worker.js`) and `WasmDatabase.open(...)`.
- **Web Build CI**:
  - Added `flutter build web --release` to `.github/workflows/ci.yml` (WASM dry run passes cleanly).

## [1.2.0] - 2026-12-27

### Added
- **Cloud Sync Adapters (`lib/core/network/adapters/`)**:
  - `FirebaseSyncAdapter`: Production-ready Cloud Firestore REST API v1 implementation of `RemoteApiClient` with typed Firestore field encoding/decoding, `If-Match` / `revision` optimistic concurrency with server-state conflict hydration, `updated_at` cursor-based delta pull via `:runQuery`, atomic `:commit` batch sync with per-item conflict isolation fallback, Bearer token refresh via `OAuth2TokenManager`, `x-goog-api-key` support, and HTTPS enforcement with local emulator exemptions.
  - `SupabaseSyncAdapter`: Production-ready Supabase PostgREST v1 implementation of `RemoteApiClient` with `apikey` + Bearer JWT auth headers, conditional `PATCH`/`DELETE` optimistic concurrency (`?id=eq.<id>&revision=eq.<rev>` + `If-Match`) with automatic conflict vs. not-found disambiguation, cursor-based delta pull with `limit + 1` lookahead pagination, bulk upsert / bulk delete batch sync with isolated update conflicts, custom Postgres schema support, and HTTPS enforcement with local Supabase CLI exemptions.
  - Barrel export `lib/core/network/adapters/sync_adapters.dart`.
- **Documentation & CI Build Verification**:
  - Added [`docs/SYNC_ADAPTERS.md`](docs/SYNC_ADAPTERS.md) with Riverpod wiring guides, local emulator setup, Firestore Security Rules, and Supabase Postgres schema + Row Level Security (RLS) SQL migrations.
  - Added `flutter build bundle --debug` compilation verification step to `.github/workflows/ci.yml`.
- **Automated Verification**:
  - Added dedicated adapter unit and `SyncEngine` integration tests in `test/unit/adapters/firebase_sync_adapter_test.dart` and `test/unit/adapters/supabase_sync_adapter_test.dart`.

## [1.1.0] - 2026-12-06

### Added
- **Conflict Resolution UI**:
  - Added `ConflictResolutionPage` side-by-side 409 diff viewer supporting Keep Local, Merge, and Accept Server workflows.
  - Added `Conflicts (N)` AppBar badge in `TaskListPage` and widget tests in `test/widget/conflict_resolution_page_test.dart`.
- **CI Pipeline**:
  - Added GitHub Actions workflow (`.github/workflows/ci.yml`) running `flutter analyze` and `flutter test`.

## [1.0.0+1] - 2026-10-10

### Added
- **Core Architecture & Layering**:
  - Pure domain models (`Task`, `SyncOperation`, `ConflictRecord`) with zero external framework dependencies.
  - Functional `Result<T>` sealed class pattern (`Success<T>`, `Failure<T>`) for type-safe error propagation.
  - Domain-specific failure hierarchy (`AppFailure`, `DatabaseFailure`, `NetworkFailure`, `ConflictFailure`, `ValidationFailure`, `NotFoundFailure`, `PermanentSyncFailure`).
- **Local Persistence & Transactions**:
  - Authoritative SQLite local database powered by Drift with reactive stream queries (`watchAllActiveTasks`, `watchConflicts`, `watchPendingCount`).
  - Strict foreign key enforcement (`PRAGMA foreign_keys = ON;`) on SQLite connection opening.
  - Atomic database transactions ensuring local mutations and durable outbox operations are persisted or rolled back atomically.
- **Synchronization Engine & Outbox Pattern**:
  - Headless `SyncEngine` with re-entrant single-flight execution locking to prevent parallel sync sweeps.
  - Durable SQLite outbox table (`sync_operations`) with status lifecycle (`pending`, `in_flight`, `completed`, `failed`, `conflict`).
  - Automatic crash recovery for orphaned `in_flight` operations resetting to `pending` upon engine startup.
  - Decorrelated full jitter exponential backoff with configurable retry limits (`maxRetries = 5`) and permanent failure tagging.
  - Partial batch failure resilience ensuring one failing operation does not halt unrelated queue progress.
- **Mutation Coalescing & Deletion Semantics**:
  - Offline mutation coalescing collapsing consecutive offline updates on un-synced entities into single payloads.
  - Immediate local purge for un-synced entities deleted before initial network upload without generating redundant server traffic.
  - Durable tombstone soft-deletion for synced entities, superseded update cancellation, and permanent purge upon server acknowledgment.
  - Idempotent deletion semantics treating remote 404 Not Found responses as successful deletions.
  - Non-retryable classification for `NotFoundFailure` to prevent futile retry loops on deleted remote entities.
- **Conflict Detection & Resolution**:
  - Revision-based optimistic concurrency detecting concurrent updates via HTTP 409 Conflict.
  - Three resolution strategies: Server-Wins, Client-Wins, and Manual.
  - Queue cleanup upon conflict resolution removing stalled conflicted operations from `sync_operations`.
  - Durable conflict storage table (`conflicts`) preserving unresolved conflict records across app restarts.
- **Network & Security**:
  - Abstract `RemoteApiClient` contract decoupling business logic from network transport.
  - Production `HttpRemoteApiClient` with strict URL scheme validation enforcing HTTPS for remote hosts and restricting plain HTTP to verified local development loopbacks (`localhost`, `127.0.0.1`, `10.0.2.2`, `10.0.3.2`).
  - Automatic injection of `Idempotency-Key` headers on mutations to ensure safe retry semantics.
  - Configurable timeouts and pluggable `authTokenProvider` generating Bearer authorization headers.
  - `SafeConsoleLogger` with automatic regex redaction of Bearer tokens, API keys, passwords, and secrets.
  - In-memory `FakeRemoteApiClient` supporting interactive simulation (offline toggling, 500 error injection, 409 conflict simulation, partial entity failures).
- **User Interface & State Management**:
  - Flutter Riverpod state management providing decoupled, testable reactive state providers.
  - Demonstration Task Management app with instant local UI updates, status badges, and filtering.
  - Interactive Simulation Controls bar for testing offline modes, server errors, and manual sync sweeps.
  - Visual Conflict Inspector dialog supporting side-by-side diff review and manual resolution.
- **Verification Suite**:
  - 76 automated tests across 12 test files covering unit tests, widget tests, and full end-to-end integration workflows.
  - Verified Android debug APK build output (`app-debug.apk`).
