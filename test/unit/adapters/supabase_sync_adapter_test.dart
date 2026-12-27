import 'dart:convert';

import 'package:flutter_offline_first_starter/core/database/app_database.dart';
import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/network/adapters/sync_adapters.dart';
import 'package:flutter_offline_first_starter/core/network/token_refresh_interceptor.dart';
import 'package:flutter_offline_first_starter/core/time/clock.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/repositories/offline_first_task_repository.dart';
import 'package:flutter_offline_first_starter/sync/application/sync_engine.dart';
import 'package:flutter_offline_first_starter/sync/domain/backoff_strategy.dart';
import 'package:flutter_offline_first_starter/sync/domain/conflict_resolver.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/batch_sync.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_operation.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('SupabaseSyncAdapter (Supabase PostgREST v1)', () {
    const supabaseUrl = 'https://demo-project.supabase.co';
    const anonKey = 'sb-anon-key-example';
    final baseTime = DateTime.utc(2026, 3, 1, 12, 0, 0);

    final sampleDto = TaskDto(
      id: 'task-sb-1',
      title: 'Supabase Task',
      description: 'Synced via PostgREST v1',
      isCompleted: false,
      createdAt: baseTime,
      updatedAt: baseTime,
      revision: 1,
    );

    group('Configuration & URL Validation', () {
      test('enforces HTTPS for remote production Supabase hosts', () {
        expect(
          () => SupabaseSyncAdapter(
            supabaseUrl: 'http://demo-project.supabase.co',
            anonKey: anonKey,
          ),
          throwsArgumentError,
        );
      });

      test('allows HTTP for local Supabase CLI hosts', () {
        expect(
          () => SupabaseSyncAdapter(
            supabaseUrl: 'http://localhost:54321',
            anonKey: anonKey,
          ),
          returnsNormally,
        );
        expect(
          () => SupabaseSyncAdapter(
            supabaseUrl: 'http://127.0.0.1:54321',
            anonKey: anonKey,
          ),
          returnsNormally,
        );
        expect(
          () => SupabaseSyncAdapter(
            supabaseUrl: 'http://10.0.2.2:54321',
            anonKey: anonKey,
          ),
          returnsNormally,
        );
      });

      test('rejects empty anonKey, empty tableName, and invalid schemes', () {
        expect(
          () => SupabaseSyncAdapter(supabaseUrl: supabaseUrl, anonKey: '  '),
          throwsArgumentError,
        );
        expect(
          () => SupabaseSyncAdapter(
            supabaseUrl: supabaseUrl,
            anonKey: anonKey,
            tableName: '',
          ),
          throwsArgumentError,
        );
        expect(
          () => SupabaseSyncAdapter(
            supabaseUrl: 'ws://demo-project.supabase.co',
            anonKey: anonKey,
          ),
          throwsArgumentError,
        );
      });
    });

    group('CRUD & Auth Headers', () {
      test('createTask sends apikey, Bearer JWT, Prefer return=representation, and Idempotency-Key', () async {
        late http.Request captured;

        final mockClient = MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode([sampleDto.toJson()]),
            201,
            headers: {'content-type': 'application/json'},
          );
        });

        final adapter = SupabaseSyncAdapter(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          authTokenProvider: () async => 'user-jwt-token-abc',
          client: mockClient,
        );

        final created = await adapter.createTask(
          sampleDto,
          idempotencyKey: 'idemp-sb-1',
        );

        expect(captured.method, 'POST');
        expect(captured.url.toString(), '$supabaseUrl/rest/v1/tasks');
        expect(captured.headers['apikey'], anonKey);
        expect(captured.headers['Authorization'], 'Bearer user-jwt-token-abc');
        expect(captured.headers['Prefer'], 'return=representation');
        expect(captured.headers['Idempotency-Key'], 'idemp-sb-1');
        expect(created.id, 'task-sb-1');
        expect(created.revision, 1);
      });

      test('falls back to anonKey in Authorization header when no user JWT is present and sets custom schema headers', () async {
        late http.Request captured;

        final mockClient = MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode([sampleDto.toJson()]), 200);
        });

        final adapter = SupabaseSyncAdapter(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          schema: 'app_sync',
          client: mockClient,
        );

        await adapter.getTask('task-sb-1');

        expect(captured.headers['apikey'], anonKey);
        expect(captured.headers['Authorization'], 'Bearer $anonKey');
        expect(captured.headers['Accept-Profile'], 'app_sync');
      });

      test('updateTask uses conditional revision filter, If-Match header, and increments revision', () async {
        late http.Request captured;
        final updatedRow = sampleDto.copyWith(
          title: 'Updated in Supabase',
          revision: 2,
        );

        final mockClient = MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode([updatedRow.toJson()]), 200);
        });

        final adapter = SupabaseSyncAdapter(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          client: mockClient,
        );

        final result = await adapter.updateTask(
          sampleDto.copyWith(title: 'Updated in Supabase', revision: 1),
          idempotencyKey: 'idemp-sb-upd',
        );

        expect(captured.method, 'PATCH');
        expect(captured.url.path, '/rest/v1/tasks');
        expect(captured.url.queryParameters['id'], 'eq.task-sb-1');
        expect(captured.url.queryParameters['revision'], 'eq.1');
        expect(captured.headers['If-Match'], '"1"');
        expect(captured.headers['Prefer'], 'return=representation');

        final sentPayload = jsonDecode(captured.body) as Map<String, dynamic>;
        expect(sentPayload['revision'], 2);
        expect(result.revision, 2);
        expect(result.title, 'Updated in Supabase');
      });

      test('deleteTask sends conditional filter and handles 404 or missing row idempotently', () async {
        final requests = <http.Request>[];

        final mockClient = MockClient((request) async {
          requests.add(request);
          if (request.method == 'DELETE' &&
              request.url.queryParameters['id'] == 'eq.task-sb-1') {
            return http.Response(jsonEncode([sampleDto.toJson()]), 200);
          }
          if (request.method == 'DELETE') {
            return http.Response('[]', 200);
          }
          return http.Response('[]', 200);
        });

        final adapter = SupabaseSyncAdapter(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          client: mockClient,
        );

        await adapter.deleteTask(
          'task-sb-1',
          expectedRevision: 2,
          idempotencyKey: 'idemp-sb-del',
        );
        expect(requests[0].method, 'DELETE');
        expect(requests[0].url.queryParameters['id'], 'eq.task-sb-1');
        expect(requests[0].url.queryParameters['revision'], 'eq.2');
        expect(requests[0].headers['If-Match'], '"2"');

        // Already-deleted row returns [] on DELETE and [] on GET -> completes idempotently
        await expectLater(
          adapter.deleteTask('already-deleted', expectedRevision: 1),
          completes,
        );
      });

      test(
        'automatically refreshes JWT via OAuth2TokenManager on 401',
        () async {
          var refreshCount = 0;
          var requestCount = 0;

          final tokenManager = OAuth2TokenManager(
            initialToken: 'expired-jwt',
            onRefreshToken: () async {
              refreshCount++;
              return 'refreshed-jwt';
            },
          );

          final mockClient = MockClient((request) async {
            requestCount++;
            if (request.headers['Authorization'] == 'Bearer expired-jwt') {
              return http.Response(jsonEncode({'message': 'JWT expired'}), 401);
            }
            return http.Response(jsonEncode([sampleDto.toJson()]), 200);
          });

          final adapter = SupabaseSyncAdapter(
            supabaseUrl: supabaseUrl,
            anonKey: anonKey,
            tokenManager: tokenManager,
            client: mockClient,
          );

          final task = await adapter.getTask('task-sb-1');
          expect(task.id, 'task-sb-1');
          expect(refreshCount, 1);
          expect(requestCount, 2);
        },
      );
    });

    group('Conflict Detection & Error Mapping', () {
      test('maps empty conditional PATCH result (200 []) to ConflictFailure when newer server row exists', () async {
        final serverRow = sampleDto.copyWith(
          title: 'Concurrent Server Edit',
          isCompleted: true,
          revision: 6,
        );

        final mockClient = MockClient((request) async {
          if (request.method == 'PATCH') {
            return http.Response('[]', 200);
          }
          if (request.method == 'GET') {
            return http.Response(jsonEncode([serverRow.toJson()]), 200);
          }
          return http.Response('Unexpected', 500);
        });

        final adapter = SupabaseSyncAdapter(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          client: mockClient,
        );

        await expectLater(
          () => adapter.updateTask(sampleDto),
          throwsA(
            isA<ConflictFailure>()
                .having((c) => c.entityId, 'entityId', 'task-sb-1')
                .having((c) => c.serverVersion, 'serverVersion', 6)
                .having(
                  (c) => c.remoteData?['title'],
                  'remoteData.title',
                  'Concurrent Server Edit',
                ),
          ),
        );
      });

      test('maps empty conditional PATCH result (200 []) to NotFoundFailure when row was deleted remotely', () async {
        final mockClient = MockClient((request) async {
          return http.Response('[]', 200);
        });

        final adapter = SupabaseSyncAdapter(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          client: mockClient,
        );

        await expectLater(
          () => adapter.updateTask(sampleDto),
          throwsA(isA<NotFoundFailure>()),
        );
      });

      test('maps HTTP 409 unique violation on createTask to ConflictFailure hydrated with existing row', () async {
        final existingServerRow = sampleDto.copyWith(
          title: 'Existing Server Row',
          revision: 3,
        );

        final mockClient = MockClient((request) async {
          if (request.method == 'POST') {
            return http.Response(
              jsonEncode({
                'code': '23505',
                'message': 'duplicate key value violates unique constraint',
              }),
              409,
            );
          }
          if (request.method == 'GET') {
            return http.Response(jsonEncode([existingServerRow.toJson()]), 200);
          }
          return http.Response('Unexpected', 500);
        });

        final adapter = SupabaseSyncAdapter(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          client: mockClient,
        );

        await expectLater(
          () => adapter.createTask(sampleDto),
          throwsA(
            isA<ConflictFailure>()
                .having((c) => c.serverVersion, 'serverVersion', 3)
                .having(
                  (c) => c.remoteData?['title'],
                  'remoteData.title',
                  'Existing Server Row',
                ),
          ),
        );
      });

      test(
        'maps HTTP 400/422, 401/403, 429/500, and timeout errors properly',
        () async {
          Future<void> expectStatus(int status, Matcher matcher) async {
            final adapter = SupabaseSyncAdapter(
              supabaseUrl: supabaseUrl,
              anonKey: anonKey,
              client: MockClient(
                (_) async => http.Response(
                  jsonEncode({'message': 'Error $status'}),
                  status,
                ),
              ),
            );
            await expectLater(() => adapter.fetchTasks(), throwsA(matcher));
          }

          await expectStatus(400, isA<PermanentSyncFailure>());
          await expectStatus(422, isA<PermanentSyncFailure>());
          await expectStatus(
            403,
            isA<NetworkFailure>()
                .having((n) => n.statusCode, 'statusCode', 403)
                .having((n) => n.isRetryable, 'isRetryable', isFalse),
          );
          await expectStatus(
            429,
            isA<NetworkFailure>()
                .having((n) => n.statusCode, 'statusCode', 429)
                .having((n) => n.isRetryable, 'isRetryable', isTrue),
          );
          await expectStatus(
            500,
            isA<NetworkFailure>()
                .having((n) => n.statusCode, 'statusCode', 500)
                .having((n) => n.isRetryable, 'isRetryable', isTrue),
          );

          final timeoutAdapter = SupabaseSyncAdapter(
            supabaseUrl: supabaseUrl,
            anonKey: anonKey,
            timeout: const Duration(milliseconds: 20),
            client: MockClient((_) async {
              await Future<void>.delayed(const Duration(milliseconds: 100));
              return http.Response('[]', 200);
            }),
          );

          await expectLater(
            () => timeoutAdapter.fetchTasks(),
            throwsA(
              isA<NetworkFailure>().having(
                (n) => n.isRetryable,
                'isRetryable',
                isTrue,
              ),
            ),
          );
        },
      );
    });

    group('Delta Pull & Batch Sync', () {
      test('fetchDelta paginates via updated_at=gt.<cursor> with limit+1 lookahead', () async {
        final t1 = sampleDto.copyWith(
          id: 't1',
          updatedAt: DateTime.utc(2026, 3, 1, 12, 0, 0),
        );
        final t2 = sampleDto.copyWith(
          id: 't2',
          updatedAt: DateTime.utc(2026, 3, 1, 12, 1, 0),
        );
        final t3 = sampleDto.copyWith(
          id: 't3',
          updatedAt: DateTime.utc(2026, 3, 1, 12, 2, 0),
        );

        final requests = <http.Request>[];

        final mockClient = MockClient((request) async {
          requests.add(request);
          if (!request.url.queryParameters.containsKey('updated_at')) {
            return http.Response(
              jsonEncode([t1.toJson(), t2.toJson(), t3.toJson()]),
              200,
            );
          }
          return http.Response(jsonEncode([t3.toJson()]), 200);
        });

        final adapter = SupabaseSyncAdapter(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          client: mockClient,
        );

        final page1 = await adapter.fetchDelta(collection: 'task', limit: 2);
        expect(page1.items.map((e) => e.id), ['t1', 't2']);
        expect(page1.hasMore, isTrue);
        expect(page1.nextCursor, '2026-03-01T12:01:00.000Z');
        expect(requests[0].url.queryParameters['order'], 'updated_at.asc');
        expect(requests[0].url.queryParameters['limit'], '3');

        final page2 = await adapter.fetchDelta(
          collection: 'task',
          cursor: page1.nextCursor,
          limit: 2,
        );
        expect(page2.items.map((e) => e.id), ['t3']);
        expect(page2.hasMore, isFalse);
        expect(
          requests[1].url.queryParameters['updated_at'],
          'gt.2026-03-01T12:01:00.000Z',
        );
      });

      test('syncBatch bulk-upserts creates, bulk-deletes unversioned deletes, and isolates update conflicts', () async {
        final capturedRequests = <http.Request>[];
        final createdA = sampleDto.copyWith(id: 'create-a');
        final createdB = sampleDto.copyWith(id: 'create-b');
        final serverConflict = sampleDto.copyWith(
          id: 'upd-conflict',
          title: 'Server Beat Us',
          revision: 9,
        );

        final mockClient = MockClient((request) async {
          capturedRequests.add(request);
          if (request.method == 'POST') {
            return http.Response(
              jsonEncode([createdA.toJson(), createdB.toJson()]),
              201,
            );
          }
          if (request.method == 'PATCH' &&
              request.url.queryParameters['id'] == 'eq.upd-conflict') {
            return http.Response('[]', 200);
          }
          if (request.method == 'GET' &&
              request.url.queryParameters['id'] == 'eq.upd-conflict') {
            return http.Response(jsonEncode([serverConflict.toJson()]), 200);
          }
          if (request.method == 'DELETE') {
            return http.Response('', 204);
          }
          return http.Response('Unexpected', 500);
        });

        final adapter = SupabaseSyncAdapter(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          client: mockClient,
        );

        final response = await adapter.syncBatch(
          BatchSyncRequest(
            batchId: 'batch-sb-1',
            operations: [
              BatchOperationItem(
                id: 'op-c1',
                entityType: 'task',
                entityId: 'create-a',
                operationType: SyncOperationType.create,
                payload: createdA.toJson(),
                idempotencyKey: 'ik-c1',
              ),
              BatchOperationItem(
                id: 'op-u1',
                entityType: 'task',
                entityId: 'upd-conflict',
                operationType: SyncOperationType.update,
                payload: sampleDto.copyWith(id: 'upd-conflict').toJson(),
                idempotencyKey: 'ik-u1',
                revision: 1,
              ),
              BatchOperationItem(
                id: 'op-c2',
                entityType: 'task',
                entityId: 'create-b',
                operationType: SyncOperationType.create,
                payload: createdB.toJson(),
                idempotencyKey: 'ik-c2',
              ),
              const BatchOperationItem(
                id: 'op-d1',
                entityType: 'task',
                entityId: 'del-1',
                operationType: SyncOperationType.delete,
                payload: <String, dynamic>{},
                idempotencyKey: 'ik-d1',
              ),
              const BatchOperationItem(
                id: 'op-d2',
                entityType: 'task',
                entityId: 'del-2',
                operationType: SyncOperationType.delete,
                payload: <String, dynamic>{},
                idempotencyKey: 'ik-d2',
              ),
            ],
          ),
        );

        // Order of results matches input request order
        expect(response.results.map((r) => r.operationId), [
          'op-c1',
          'op-u1',
          'op-c2',
          'op-d1',
          'op-d2',
        ]);
        expect(response.successCount, 4);
        expect(response.conflictCount, 1);
        expect(response.results[1].isConflict, isTrue);
        expect(response.results[1].serverRevision, 9);
        expect(response.results[1].conflictData?['title'], 'Server Beat Us');

        // Verify bulk create Prefer header and bulk delete in.(...) predicate
        final postReq = capturedRequests.firstWhere((r) => r.method == 'POST');
        expect(
          postReq.headers['Prefer'],
          'resolution=merge-duplicates,return=representation',
        );
        final deleteReq = capturedRequests.firstWhere(
          (r) => r.method == 'DELETE',
        );
        expect(deleteReq.url.queryParameters['id'], 'in.(del-1,del-2)');
      });
    });

    group('SyncEngine Integration Wiring', () {
      late AppDatabase db;
      late TestClock clock;
      late OfflineFirstTaskRepository repository;
      late ConflictResolver conflictResolver;

      setUp(() {
        db = AppDatabase.inMemory();
        clock = TestClock(initialTime: baseTime);
        repository = OfflineFirstTaskRepository(db: db, clock: clock);
        conflictResolver = ConflictResolver(repository: repository);
      });

      tearDown(() async {
        await db.close();
      });

      test('wires SupabaseSyncAdapter into SyncEngine for push, conditional 409 conflict, and delta pull', () async {
        final remoteRows = <String, TaskDto>{};
        var simulateRemoteConcurrentEdit = false;

        final mockClient = MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path == '/rest/v1/tasks') {
            final row = TaskDto.fromJson(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            remoteRows[row.id] = row;
            return http.Response(jsonEncode([row.toJson()]), 201);
          }

          if (request.method == 'PATCH' &&
              request.url.path == '/rest/v1/tasks') {
            final id = request.url.queryParameters['id']!.replaceFirst(
              'eq.',
              '',
            );
            if (simulateRemoteConcurrentEdit) {
              remoteRows[id] = remoteRows[id]!.copyWith(
                title: 'Supabase Concurrent Row',
                isCompleted: true,
                revision: 4,
              );
              // PostgREST conditional PATCH matches 0 rows
              return http.Response('[]', 200);
            }
          }

          if (request.method == 'GET' && request.url.path == '/rest/v1/tasks') {
            if (request.url.queryParameters.containsKey('id')) {
              final id = request.url.queryParameters['id']!.replaceFirst(
                'eq.',
                '',
              );
              final row = remoteRows[id];
              return http.Response(
                jsonEncode(row != null ? [row.toJson()] : <dynamic>[]),
                200,
              );
            }
            // Delta query
            final remoteOnly = TaskDto(
              id: 'remote-sb-42',
              title: 'Created in Supabase Studio',
              description: 'Pulled via PostgREST delta cursor',
              isCompleted: true,
              createdAt: baseTime,
              updatedAt: baseTime.add(const Duration(minutes: 15)),
              revision: 2,
            );
            return http.Response(jsonEncode([remoteOnly.toJson()]), 200);
          }

          return http.Response(
            'Unhandled: ${request.method} ${request.url}',
            500,
          );
        });

        final adapter = SupabaseSyncAdapter(
          supabaseUrl: supabaseUrl,
          anonKey: anonKey,
          authTokenProvider: () async => 'user-jwt',
          client: mockClient,
        );

        final engine = SyncEngine(
          repository: repository,
          apiClient: adapter,
          conflictResolver: conflictResolver,
          checkpointDao: db.syncCheckpointDao,
          backoffStrategy: const ImmediateBackoffStrategy(),
          clock: clock,
        );
        addTearDown(engine.dispose);

        // 1. Offline create -> push to Supabase
        final created = (await repository.createTask(
          title: 'Local Supabase Task',
        )).dataOrNull!;
        final pushResult = await engine.sync();

        expect(pushResult.isSuccess, isTrue);
        final synced = await repository.getTaskById(created.id);
        expect(synced?.syncStatus, SyncStatus.synced);
        expect(synced?.remoteRevision, 1);

        // 2. Local edit hits conditional PATCH mismatch -> ConflictRecord recorded
        await repository.updateTask(
          synced!.copyWith(title: 'Local Edited Title'),
        );
        simulateRemoteConcurrentEdit = true;
        final conflictResult = await engine.sync();

        expect(conflictResult.conflictsDetected, 1);
        final conflicts = await repository.watchConflicts().first;
        expect(conflicts.length, 1);
        expect(conflicts.first.serverTitle, 'Supabase Concurrent Row');
        expect(conflicts.first.serverIsCompleted, isTrue);
        expect(conflicts.first.serverRevision, 4);

        // 3. Delta pull -> remote row applied locally and cursor persisted
        final applied = await engine.pullDeltaChanges();
        expect(applied, 1);
        final pulled = await repository.getTaskById('remote-sb-42');
        expect(pulled?.title, 'Created in Supabase Studio');
        final checkpoint = await db.syncCheckpointDao.getCheckpoint('task');
        expect(checkpoint?.lastCursor, '2026-03-01T12:15:00.000Z');
      });
    });
  });
}
