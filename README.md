# Flutter Offline-First Starter Kit

A production-quality, modular, and reusable architecture foundation for building Flutter applications that operate seamlessly without network connectivity.

Built with **Flutter 3.50**, **Dart 3.14**, **Drift (SQLite + Web/WASM)**, and **Riverpod**.

> **Web/WASM Support (`v1.3.0+`):** `lib/core/database/connection/connection.dart` uses conditional platform exports (`connection_native.dart` on IO, `connection_web.dart` on JS/WASM). `flutter build web --release` compiles cleanly in CI with zero `drift/native.dart` imports in `lib/`. For runtime browser persistence, place `sqlite3.wasm` and `drift_worker.js` in `web/` (see [Drift Web setup](https://drift.simonbinder.eu/web/)).

> **Important Starter Kit Disclaimer (Test Persistence & Sync Thoroughly):**
> `flutter-offline-first-starter` is a reference starter template provided **"as is"**, without warranty of any kind, under the MIT License. Users are responsible for thoroughly testing offline data persistence, conflict resolution, authentication, encryption, and platform compliance in staging before production deployment.
> **AI & Automated Output Notice:** AI models and automated tools can make mistakes—outputs may be inaccurate, incomplete, outdated, or hallucinated and do not constitute financial, investment, accounting, tax, legal, or other professional advice. Always verify results independently with a qualified professional before acting or relying on them.
> **No Liability (Use at Your Own Risk):** Neither the author nor any contributors shall be held liable for any direct, indirect, incidental, consequential, financial, or other damages, losses, penalties, or decisions arising from the use of or reliance on this software or its outputs.

---

## Table of Contents

1. [Architecture Overview](#architecture-overview)
2. [Core Principles](#core-principles)
3. [Component Hierarchy & Clean Architecture](#component-hierarchy--clean-architecture)
4. [Offline-First Data Flow & Mermaid Diagram](#offline-first-data-flow--mermaid-diagram)
5. [Local Persistence (Drift & SQLite)](#local-persistence-drift--sqlite)
6. [Synchronization Engine Architecture](#synchronization-engine-architecture)
   - [Single-Flight Locking](#single-flight-locking)
   - [Durable Queue & Outbox Pattern](#durable-queue--outbox-pattern)
   - [Mutation Coalescing](#mutation-coalescing)
   - [Exponential Backoff with Jitter](#exponential-backoff-with-jitter)
   - [Crash Recovery & Orphan Re-queueing](#crash-recovery--orphan-re-queueing)
   - [Tombstone Deletion & Purge Lifecycle](#tombstone-deletion--purge-lifecycle)
7. [Conflict Detection & Resolution](#conflict-detection--resolution)
8. [Abstract HTTP Client & Testing Capabilities](#abstract-http-client--testing-capabilities)
9. [Demonstration Application & Simulation Controls](#demonstration-application--simulation-controls)
10. [Developer Guide: Adding a New Feature](#developer-guide-adding-a-new-feature)
11. [Code Generation & Build Commands](#code-generation--build-commands)
12. [Security & Privacy Hardening](#security--privacy-hardening)
13. [Automated Verification & Test Suite](#automated-verification--test-suite)
14. [Known Limitations & Production Roadmap](#known-limitations--production-roadmap)
15. [Legal Disclaimer & Limitation of Liability](#legal-disclaimer--limitation-of-liability)
16. [License](#license)

---

## Architecture Overview

In an offline-first mobile application, **local persistence is the authoritative source of truth**. Network connectivity is treated as an opportunistic synchronization mechanism rather than a prerequisite for user actions.

This starter kit enforces:
- **Immediate Local Writes**: All user actions (create, edit, toggle, delete) commit to SQLite immediately within an ACID transaction. The UI updates instantly through reactive streams without waiting for network acknowledgment.
- **Durable Change Tracking**: Every mutation enqueues a corresponding record into a durable SQLite `sync_operations` outbox table.
- **Decoupled Synchronization**: A standalone, headless `SyncEngine` reads the pending change queue, communicates with remote endpoints, handles retries, and resolves conflicts without coupling to UI widgets.
- **Fail-Safe Operation**: Network loss, server 500 errors, or device process termination do not cause data loss or inconsistent state.

```
┌────────────────────────────────────────────────────────┐
│                   Presentation Layer                   │
│   (Widgets, Dialogs, State Notifiers, Banners)        │
└───────────────────────────▲────────────────────────────┘
                            │ Watches Reactive Streams / Dispatches Actions
┌───────────────────────────┴────────────────────────────┐
│                    Application Layer                   │
│     (TaskService, Riverpod Providers, SyncEngine)      │
└───────────────────────────┬────────────────────────────┘
                            │ Invokes Domain Repositories & API Contracts
┌───────────────────────────▼────────────────────────────┐
│                      Domain Layer                      │
│   (Pure Entities, Failures, Result<T>, Contracts)      │
│   * Zero dependencies on Flutter, Drift, or HTTP *    │
└───────────────────────────▲────────────────────────────┘
                            │ Implements Interfaces
┌───────────────────────────┴────────────────────────────┐
│                  Infrastructure Layer                  │
│  (Drift SQLite DB, DAOs, HTTP Client, Network Monitor) │
└────────────────────────────────────────────────────────┘
```

---

## Core Principles

1. **Zero UI Blocking**: The user interface never blocks on remote HTTP round trips. Local writes always succeed immediately offline.
2. **Deterministic State**: State is modeled through functional `Result<T>` sealed classes (`Success<T>`, `Failure<T>`) rather than untyped thrown exceptions.
3. **Domain Isolation**: Domain entities (`Task`, `SyncOperation`, `ConflictRecord`) are pure Dart classes with built-in validation. They have zero dependencies on Flutter UI, Riverpod, Drift tables, or network packages.
4. **Resilient Outbox**: Synchronization requests are stored durably on disk in SQLite, surviving app termination and crashes.
5. **Security & Privacy by Default**: HTTP client strictly requires HTTPS in production, and logger automatically redacts authorization tokens, bearer headers, and passwords.

---

## Offline-First Data Flow & Mermaid Diagram

The diagram below illustrates the complete lifecycle of a local mutation through local persistence, reactive UI update, queued synchronization, network transmission, and server acknowledgment.

```mermaid
sequenceDiagram
    autonumber
    actor User as User / UI
    participant Service as TaskService
    participant Repo as OfflineFirstTaskRepository
    participant DB as SQLite (Drift DAOs)
    participant Engine as SyncEngine
    participant Client as RemoteApiClient
    participant Server as Remote Server

    User->>Service: createTask(title, description)
    Service->>Repo: createTask(title, description)
    
    rect rgb(240, 248, 255)
    Note over Repo,DB: Atomic Local Transaction
    Repo->>DB: INSERT into tasks (status=pending, rev=1)
    Repo->>DB: INSERT into sync_operations (type=create, status=pending)
    end
    
    DB-->>User: Reactive Stream emits updated task list immediately!
    
    Service->>Engine: sync() [Triggers opportunistic sync]
    
    alt Device is Offline
        Engine->>Engine: Detects offline (skips sweep, leaves queue pending)
    else Device is Online
        Engine->>DB: Lock queue (UPDATE sync_operations status=in_flight)
        Engine->>Client: pushTask(task, idempotencyKey)
        Client->>Server: POST /tasks (HTTPS + Headers)
        
        alt 200/201 OK Success
            Server-->>Client: 200 OK (serverRevision=1)
            Client-->>Engine: RemoteSyncResult(success, remoteRev=1)
            Engine->>Repo: applyRemoteSuccess(taskId, remoteRev)
            Repo->>DB: UPDATE tasks (status=synced, remoteRev=1)
            Repo->>DB: DELETE from sync_operations WHERE id=opId
            DB-->>User: Reactive Stream emits synced status badge
        else 409 Conflict Detected
            Server-->>Client: 409 Conflict (remoteRev=2, remoteData)
            Client-->>Engine: RemoteSyncResult(conflict, serverTask)
            Engine->>Repo: recordConflict(taskId, clientTask, serverTask)
            Repo->>DB: INSERT into conflicts & UPDATE tasks status=conflict
            DB-->>User: Reactive Stream alerts user of conflict
        else 500 / Network Timeout
            Client-->>Engine: NetworkFailure / ServerError
            Engine->>Repo: markOperationFailed(opId, retryAfter)
            Repo->>DB: UPDATE sync_operations (status=failed, retryCount++, retryAfter=now+backoff)
        end
    end
```

---

## Local Persistence (Drift & SQLite)

The starter kit uses **Drift** (formerly Moor) with SQLite Native engine for durable persistence:

- **Authoritative Tables**:
  - `tasks`: Holds task entity data, `localRevision`, `remoteRevision`, `syncStatus`, `isDeleted` tombstone flag, and timestamps.
  - `sync_operations`: Durable outbox queue tracking `entityId`, `entityType`, `operationType`, `payloadJson`, `status`, `retryCount`, `createdAt`, and `retryAfter`.
  - `conflicts`: Durable conflict storage capturing `taskId`, `clientPayload`, `serverPayload`, `detectedAt`, and `status`.
- **Database Access Objects (DAOs)**:
  - `TaskDao`: Provides reactive `watchAllActiveTasks()`, CRUD mutations, and tombstone purging.
  - `SyncQueueDao`: Handles transactional enqueueing, status transitions (`pending` -> `in_flight` -> `failed`), retry scheduling, and orphan recovery.
  - `ConflictDao`: Manages conflict storage and resolution workflows.
- **Foreign Key Pragma & Transactions**: SQLite enforces foreign keys (`PRAGMA foreign_keys = ON`). All mutations and their accompanying sync queue operations execute inside atomic `db.transaction()`.
- **Database Migrations & Schema Versioning**: The database is initialized at `schemaVersion = 1` with an explicit `MigrationStrategy`. Speculative migrations beyond v1 are avoided to prevent premature schema divergence. Future schema upgrades follow Drift's `onUpgrade` step-by-step strategy, paired with `drift_dev make-migrations` and migration regression tests.
- **Persistence Verification**: Local persistence is tested using file-backed SQLite connections (`test/unit/database/database_test.dart`), verifying data durability across database close and reopen cycles.

---

## Synchronization Engine Architecture

The `SyncEngine` (`lib/sync/application/sync_engine.dart`) coordinates the transfer of state between the local SQLite database and remote endpoints:

### Single-Flight Locking
To prevent race conditions, redundant requests, or parallel mutation hazards, the engine enforces a re-entrant single-flight lock (`_isSyncing`). If a sync sweep is initiated while another is running, the secondary request is cleanly skipped or queued.

### Durable Queue & Outbox Pattern
Instead of syncing ephemeral in-memory state, every domain mutation writes an outbox record into `sync_operations`. Status progresses through:
1. `pending`: Awaiting next synchronization sweep.
2. `inFlight`: Locked and currently dispatched over the network.
3. `succeeded`: Remote server acknowledged; local operation row is deleted.
4. `failed`: Error occurred; scheduled for retry based on backoff delay.
5. `conflict`: Data version mismatch; routed to conflict handler.

### Mutation Coalescing
When offline, users frequently edit the same entity multiple times or create and subsequently delete an entity. The repository coalesces pending changes:
- Consecutive edits on the same un-synced entity update the existing pending queue payload rather than queueing redundant operations.
- Deleting an un-synced local entity cancels the pending `create` operation and hard-deletes the entity from disk without sending unnecessary traffic over the wire.

### Exponential Backoff with Jitter
Failed sync operations are scheduled using Decorrelated Full Jitter:
$$\text{delay} = \min(\text{maxDelay}, \text{initialDelay} \times \text{factor}^{\text{retryCount}-1}) \times \text{random}(0.5, 1.0)$$

- Prevents thundering herd problems when a backend service recovers from an outage.
- Caps retries at `maxRetries = 5`. Beyond this threshold, operations transition to `permanent_failure` for manual inspection.

### Crash Recovery & Orphan Re-queueing
If the app process terminates while operations are `inFlight` (e.g. low-memory killer, power loss, crash), the next engine startup identifies orphaned `inFlight` operations and resets their status to `pending`, ensuring zero dropped mutations.

### Tombstone Deletion & Purge Lifecycle
Deleting an entity that exists on the remote server creates a local **tombstone** (`isDeleted = true`).
- The item is immediately excluded from active user-facing UI queries.
- A `delete` sync operation is queued.
- Once the remote server acknowledges the deletion with HTTP 200, the local tombstone is permanently purged from SQLite.

---

## Conflict Detection & Resolution

Data conflicts occur when a local client updates an entity whose remote revision has already advanced on the server.

### Conflict Detection Matrix
The remote API checks entity revisions (`remoteRevision`). If `client.remoteRevision < server.remoteRevision`, the server returns **HTTP 409 Conflict** with the current remote entity state.

### Resolution Strategies
The `ConflictResolver` (`lib/sync/domain/conflict_resolver.dart`) supports three standard policies:

| Strategy | Description | Best For |
|---|---|---|
| **Server-Wins** | Overwrite local modifications with server's authoritative version. Mark local status as `synced`. | Collaborative documents, read-mostly inventories, server-computed balances. |
| **Client-Wins** | Force-push local draft to the server with incremented revision number. | Personal drafts, local user preferences, private notes. |
| **Manual (Default)** | Persist `ConflictRecord` in SQLite, flag task as `conflict`, display visual Diff Inspector in UI, and let the user decide. | Critical business data, fields with distinct changes in both copies. |

---

## Abstract HTTP Client & Testing Capabilities

Production network access and test simulation are completely decoupled:

- **`RemoteApiClient` Interface**:
  - `createTask(TaskDto dto, {String? idempotencyKey})`
  - `updateTask(TaskDto dto, {String? idempotencyKey})`
  - `deleteTask(String id, {int? expectedRevision, String? idempotencyKey})`
  - `getTask(String id)`
  - `fetchTasks({DateTime? since})`
- **`HttpRemoteApiClient` (Production)**:
  - Enforces HTTPS for production hosts; throws `ArgumentError` if insecure HTTP is targeted.
  - Whitelists explicit local development hosts: `localhost`, `127.0.0.1`, `10.0.2.2` (Android emulator loopback), and `10.0.3.2` (Genymotion loopback).
  - Injects `Idempotency-Key` headers on `POST`, `PUT`, and `DELETE` requests to ensure duplicate-safe retry semantics.
  - Configurable timeouts (default 15 seconds) and injectable `authTokenProvider` generating `Authorization: Bearer <token>` headers.
  - Comprehensive status code mapping: `409` to `ConflictFailure`, `404` to `NotFoundFailure`, `400/422` to `PermanentSyncFailure`, `401/403` to non-retryable `NetworkFailure`, and `5xx` to retryable `NetworkFailure`.
- **`FakeRemoteApiClient` (Out of the Box Demonstration & Testing)**:
  - In-memory simulated remote server with zero external dependencies, enabling interactive testing and automated end-to-end verification.
  - Dynamic simulation flags:
    - `isOffline = true/false`
    - `shouldFailWith500 = true/false`
    - `shouldConflict = true/false`
    - `shouldTimeout = true/false`
    - `failingEntityIds = {id1, id2}` (Simulates partial batch failure)
    - Configurable network latency simulation.
- **Cloud Sync Adapters (`lib/core/network/adapters/`)**:
  - **`FirebaseSyncAdapter`**: Production-ready Cloud Firestore REST API v1 adapter implementing `RemoteApiClient` over `package:http` (zero native SDK plugin dependencies). Supports typed Firestore document encoding/decoding, `If-Match` / `revision` optimistic concurrency with server-state 409 conflict hydration, `:runQuery` `updated_at` cursor delta pagination, `:commit` batch sync with per-item conflict isolation fallback, Bearer token refresh (`OAuth2TokenManager`), `x-goog-api-key`, and Firebase Emulator Suite local URLs.
  - **`SupabaseSyncAdapter`**: Production-ready Supabase PostgREST v1 adapter implementing `RemoteApiClient` over `package:http`. Supports `apikey` + Bearer JWT auth headers, conditional `PATCH`/`DELETE` optimistic concurrency (`?id=eq.<id>&revision=eq.<rev>` + `If-Match`) with automatic conflict vs. not-found disambiguation, cursor-based delta pull, bulk upsert/delete batching, custom Postgres schemas, and local Supabase CLI URLs.
  - See [**`docs/SYNC_ADAPTERS.md`**](docs/SYNC_ADAPTERS.md) for complete Riverpod wiring examples, Firestore Security Rules, and Supabase Postgres schema + Row Level Security (RLS) SQL migrations.
- **Integrating a Production Backend**:
  - Override `remoteApiClientProvider` in `ProviderScope` with `FirebaseSyncAdapter`, `SupabaseSyncAdapter`, or `HttpRemoteApiClient`.
  - Configure backend endpoints: `POST /tasks`, `PUT /tasks/{id}`, `DELETE /tasks/{id}`, `GET /tasks` (with optional `since` ISO timestamp query parameter).
  - Implement server-side idempotency cache matching `Idempotency-Key` headers to guarantee deduplication on network retries.
  - Return `HTTP 409 Conflict` with the authoritative server version and record payload when `client.remoteRevision < server.remoteRevision`.
  - Provide an authentication token callback to `authTokenProvider` or an `OAuth2TokenManager` for JWT or OAuth2 bearer tokens.

---

## Demonstration Application & Simulation Controls

The starter kit includes a complete Task Management demonstration UI (`lib/features/tasks/presentation/pages/task_list_page.dart`):

### UI Features
- **Reactive Task List**: Filter by *All*, *Active*, or *Completed*. Updates instantly upon local edit.
- **Sync Status Badges**: Displays `synced` (green), `pending` (amber), `syncing` (blue animated), `failed` (red), or `conflict` (purple).
- **Interactive Simulation Bar**:
  - Toggle **Offline Mode** to verify offline creation and editing.
  - Toggle **Simulate 500 Error** to test exponential backoff and retry scheduling.
  - Toggle **Simulate 409 Conflict** to trigger conflict detection.
  - Tap **Sync Now** to trigger an immediate manual synchronization sweep.
  - Diagnostic counters for Pending Queue Size and Sync Status.
- **Conflict Inspector Dialog**: View side-by-side title and description diffs, choose *Accept Server*, *Keep Local*, or *Merge Changes*.

---

## Developer Guide: Adding a New Feature

Follow this step-by-step checklist to add a new offline-first entity (e.g. `Note` or `Project`):

### 1. Define Pure Domain Entity
Create `lib/features/<feature>/domain/entities/<entity>.dart`:
```dart
class Note {
  final String id;
  final String content;
  final DateTime updatedAt;
  final SyncStatus syncStatus;
  final int localRevision;
  final int remoteRevision;
  // Constructor with validation + copyWith
}
```

### 2. Define Drift Table
Create `lib/features/<feature>/infrastructure/database/notes_table.dart`:
```dart
class NotesTable extends Table {
  TextColumn get id => text()();
  TextColumn get content => text()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get syncStatus => text()();
  IntColumn get localRevision => integer()();
  IntColumn get remoteRevision => integer()();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
  
  @override
  Set<Column> get primaryKey => {id};
}
```

### 3. Register in Database and Regenerate
Add `NotesTable` to `@DriftDatabase(tables: [...])` in `lib/core/database/app_database.dart` and run:
```bash
dart run build_runner build --delete-conflicting-outputs
```

### 4. Create Repository
Implement `OfflineFirstNoteRepository` that executes SQLite writes and enqueues operations into `SyncQueueDao` inside a transaction.

### 5. Wire Riverpod Providers
Expose your repository and reactive query streams (`notesStreamProvider`) in `lib/features/<feature>/application/providers/`.

---

## Code Generation & Build Commands

### Regenerate Drift & Riverpod Code
```bash
dart run build_runner build --delete-conflicting-outputs
```

### Run Static Analysis
```bash
flutter analyze
```

### Verify Code Formatting
```bash
dart format --output=none --set-exit-if-changed .
```

### Run Automated Tests
```bash
flutter test
```

### Build Android Debug APK
```bash
flutter build apk --debug
```

---

## Developer Tooling & CLI Utilities

### 1. Scaffolding Feature Generator
Quickly generate boilerplate for a new offline-first entity with pure domain models, Drift SQLite tables, DTO mappers, and repository implementations:

```bash
dart run tool/generator/generate_feature.dart --name note --plural notes
```

This scaffolds:
- `lib/features/notes/domain/entities/note.dart`
- `lib/features/notes/infrastructure/database/notes_table.dart`
- `lib/features/notes/infrastructure/dto/note_dto.dart`

### 2. Standalone Mock API Server
Run a local HTTP mock backend to test real network requests, delta sync pagination, batch synchronization, and conflict simulation:

```bash
dart run tool/mock_server/bin/server.dart
```

Endpoints provided:
- `GET /tasks` / `POST /tasks` / `PUT /tasks/:id` / `DELETE /tasks/:id`
- `POST /sync/batch`: Atomic multi-operation batch endpoint
- `GET /sync/changes`: Delta sync endpoint supporting cursor-based pagination
- Simulation flags: `?simulate_conflict=true`, `?simulate_delay=1500`, `?simulate_failure=500`

---

## Security & Privacy Hardening

1. **Log Redaction**: The `SafeConsoleLogger` automatically scrubs sensitive values matching regex patterns for Bearer tokens (`Bearer [REDACTED]`) and sensitive key-value pairs (API keys, secrets, passwords).
2. **HTTPS Protocol Enforcement**: The production `HttpRemoteApiClient` enforces HTTPS for all remote endpoints and restricts plain HTTP exclusively to verified local development loopbacks (`localhost`, `127.0.0.1`, `10.0.2.2`, `10.0.3.2`).
3. **TLS Certificate Pinning**: `TlsSecurityPolicy` supports SHA-256 certificate public key pinning (SPKI) with expired certificate rejections and configurable cipher suites.
4. **OAuth2 Automatic Token Refresh**: `TokenRefreshInterceptor` seamlessly detects 401 Unauthorized errors, acquires a refreshed token via an OAuth2 token refresh provider, and automatically retries the original request with minimal latency.
5. **SQLCipher Encryption at Rest**: `DatabaseKeyManager` provides PBKDF2/HMAC-SHA256 cryptographic key derivation and SQLCipher pragma setup for full AES-256 database encryption at rest.
6. **SQL Injection Prevention**: All SQLite queries are executed using Drift's typed query builder and parameterized statements.
7. **Foreign Key Integrity**: Foreign keys are enabled by default on connection opening (`PRAGMA foreign_keys = ON;`) to preserve referential integrity.

---

## Automated Verification & Test Suite

The starter kit features a comprehensive automated test suite with **130 passing tests** across 27 test files (verified in GitHub Actions CI with `flutter analyze`, `flutter test`, and `flutter build bundle --debug`):

- **Unit Tests**:
  - `test/unit/adapters/firebase_sync_adapter_test.dart` (17 tests): Cloud Firestore REST API v1 document serialization, HTTPS/emulator URL validation, CRUD + auth headers, 401 OAuth2 token refresh, 409 conflict hydration, error mapping, `:runQuery` cursor pagination, `:commit` batch sync with conflict isolation, and `SyncEngine` wiring.
  - `test/unit/adapters/supabase_sync_adapter_test.dart` (15 tests): Supabase PostgREST v1 HTTPS/CLI URL validation, `apikey` + Bearer JWT + custom schema headers, 401 token refresh, conditional `PATCH`/`DELETE` optimistic concurrency (409 conflict vs. 404 disambiguation), error mapping, `updated_at` cursor pagination, bulk upsert/delete batching, and `SyncEngine` wiring.
  - `test/unit/database/database_test.dart` (6 tests): Drift schema initialization, CRUD operations, reactive query streams, transaction rollback on failure, orphaned in-flight recovery, and file-backed SQLite persistence across close and reopen.
  - `test/unit/database/schema_migration_test.dart` (2 tests): Drift schema v1 to v2 evolution, checkpoint table migration, and dependency column additions.
  - `test/unit/domain/backoff_strategy_test.dart` (5 tests): Exponential progression, jitter distribution, max delay caps, and retry limit validation.
  - `test/unit/domain/conflict_resolver_test.dart` (4 tests): Server-wins, Client-wins, and Manual resolution policies.
  - `test/unit/domain/field_level_merger_test.dart` (4 tests): 3-way field-level conflict merge resolution, non-overlapping property retention, and collision arbitration.
  - `test/unit/domain/task_test.dart` (8 tests): Pure entity immutability, title/status constraints, copyWith logic, and revision counters.
  - `test/unit/network/api_client_test.dart` (14 tests): Remote API contract, HTTP status code mapping (409 conflict, 404 not found, 400/422 permanent, 5xx retryable), 404 idempotent deletion handling, strict URL scheme validation, top-level JSON array handling, and timeout enforcement.
  - `test/unit/network/connectivity_test.dart` (3 tests): Auto-sync trigger on reconnect, connection loss handling, and network state queries.
  - `test/unit/network/tls_policy_test.dart` (3 tests): TLS certificate pinning validation, hostname verification, and untrusted certificate rejections.
  - `test/unit/network/token_refresh_test.dart` (3 tests): Automatic OAuth2 Bearer token refreshing on 401 with queued retry.
  - `test/unit/repositories/task_repository_test.dart` (13 tests): Offline transactional writes, queue insertion, mutation coalescing, tombstone handling, conflict recording and queue clearing upon resolution, multi-edit un-synced entity queue purging, delete superseding pending updates, and rejecting updates to non-existent or deleted tasks.
  - `test/unit/riverpod/riverpod_providers_test.dart` (4 tests): Provider tree initialization, reactive stream emission, filter state transitions, and simulation controls.
  - `test/unit/security/database_key_manager_test.dart` (2 tests): Cryptographic 256-bit passphrase generation and SQLCipher pragma generation.
  - `test/unit/security/security_test.dart` (5 tests): HTTPS enforcement, local-dev loopback exceptions, token redaction, and secret parameter scrubbing.
  - `test/unit/sync/background_sync_test.dart` (2 tests): Background sync dispatcher execution and network-aware scheduling.
  - `test/unit/sync/batch_sync_test.dart` (2 tests): Multi-operation batch request generation and response parsing.
  - `test/unit/sync/delta_sync_test.dart` (2 tests): Cursor-based delta pagination and checkpoint tracking.
  - `test/unit/sync/dependency_queue_test.dart` (2 tests): Causal dependency ordering in sync queue operations.
  - `test/unit/sync/inbound_processor_test.dart` (2 tests): Inbound delta change application and local snapshot reconciliation.
  - `test/unit/sync/outbox_pruner_test.dart` (2 tests): Outbox queue retention pruning and safe tombstone preservation.
  - `test/unit/sync/sync_telemetry_test.dart` (2 tests): Sync duration metrics, success/failure telemetry counters, and observer streams.
  - `test/unit/sync/sync_engine_test.dart` (9 tests): Single-flight locking, retry exhaustion limits, non-retryable 404 NotFoundFailure handling, 409 conflict routing, partial batch failures, crash recovery, and disposal cleanup.
- **Widget Tests**:
  - `test/widget/conflict_resolution_page_test.dart`: Side-by-side 409 diff viewer, Keep Local, Merge, and Accept Server resolution actions.
  - `test/widget/task_list_page_test.dart` (4 tests): Empty state rendering, local task creation dialog, delete flow, and manual sync button interaction.
- **Integration Tests**:
  - `test/integration/offline_sync_e2e_test.dart` (1 test): Full offline lifecycle (offline creation -> mutation -> reconnect -> sync -> remote acknowledgment -> remote delete).

---

## Advanced Architecture & Production Extensions

1. **Delta Synchronization with Cursors**: Uses `SyncCheckpointDao` and `InboundSyncProcessor` to query only changes occurring after the last acknowledged cursor, drastically minimizing bandwidth.
2. **Atomic Batch Synchronization**: Groups pending outbox operations into a single atomic HTTP POST `/sync/batch` request, reducing round-trips and radio wakeups on mobile devices.
3. **Field-Level 3-Way Conflict Merging**: `FieldLevelMerger` merges non-overlapping property modifications between local edits and concurrent server updates rather than bluntly discarding changes.
4. **Causal Dependency Ordering**: Supports `dependsOnOperationId` in `SyncOperation` to ensure dependent operations (e.g. parent entity creation before child entity insertion) execute in strictly causal order.
5. **Outbox Pruning & Retention**: Automatically purges acknowledged operations older than a configurable retention threshold while guaranteeing tombstone persistence.
6. **Telemetry & Observability**: Real-time sync event streams, duration histograms, and error metrics via `SyncTelemetryObserver`.

---

## 15. ⚖️ Legal Disclaimer & Limitation of Liability

### 1. "AS IS" and Express Warranty Disclaimer
This software, documentation, sample application, database schemas, and synchronization architecture are provided on an **"AS IS"** and **"AS AVAILABLE"** basis, **WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND**, either express, implied, statutory, or otherwise. To the maximum extent permitted by applicable law, the author, copyright holders, and contributors expressly disclaim all warranties, including but not limited to implied warranties of merchantability, fitness for a particular purpose, title, quiet enjoyment, and non-infringement.

### 2. Architectural Starter Kit & Data Synchronization Notice
- **Reference Architecture Scope:** This repository is an educational and architectural starter template. It demonstrates patterns for local SQLite storage (via Drift), mutation queueing, optimistic UI updates, exponential backoff, and conflict resolution (server-wins, client-wins, manual).
- **Data Loss & Conflict Resolution Risks:** Distributed offline synchronization is subject to edge conditions, network partitions, split-brain scenarios, and clock skew. Last-write-wins and revision-based conflict resolution may overwrite concurrent edits or discard un-synced local mutations under certain failure conditions.
- **No Guarantee of Zero Data Loss:** The author and contributors do not warrant that data stored or synchronized using this starter kit will never be lost, corrupted, overwritten, or delayed. Developers must evaluate and test conflict resolution strategies against their specific domain integrity rules.
- **Unencrypted Local Storage:** By default, the SQLite database utilizes standard Drift file storage without database-level encryption. Applications processing sensitive, protected health (HIPAA), or financial data must integrate database encryption (such as SQLCipher) and secure platform key storage (e.g. Flutter Secure Storage / KeyStore / Keychain).

### 3. Limitation of Liability
To the maximum extent permitted by applicable law, **IN NO EVENT SHALL THE AUTHOR, COPYRIGHT HOLDERS, OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, PUNITIVE, OR CONSEQUENTIAL DAMAGES** (including, but not limited to, loss of use, data, revenue, profits, business, or goodwill; data loss or corruption; sync failures; application crashes; or procurement of substitute goods or services), however caused and on any theory of liability, whether in contract, strict liability, tort (including negligence or otherwise), or statute, arising in any way out of the use, reproduction, modification, distribution, or reliance upon this software, even if advised of the possibility of such damages.

### 4. Third-Party Trademarks & Non-Affiliation
All product names, logos, brands, and registered trademarks mentioned within this project (including Flutter, Google, Dart, SQLite, Drift, and Riverpod) are the property of their respective owners. Mention of these entities does not imply endorsement, sponsorship, or affiliation with the author.

---

## 16. 📄 License

This project is open-source software licensed under the [MIT License](LICENSE).
