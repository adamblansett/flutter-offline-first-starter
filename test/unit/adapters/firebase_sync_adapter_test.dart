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

Map<String, dynamic> _firestoreDoc(
  TaskDto dto, {
  String projectId = 'demo-project',
  String collection = 'tasks',
}) {
  final encoded = FirebaseSyncAdapter.encodeDocument(dto);
  return <String, dynamic>{
    'name':
        'projects/$projectId/databases/(default)/documents/$collection/${dto.id}',
    'fields': encoded['fields'],
    'createTime': dto.createdAt.toUtc().toIso8601String(),
    'updateTime': dto.updatedAt.toUtc().toIso8601String(),
  };
}

void main() {
  group('FirebaseSyncAdapter (Cloud Firestore REST API v1)', () {
    final baseTime = DateTime.utc(2026, 3, 1, 10, 0, 0);

    final sampleDto = TaskDto(
      id: 'task-fb-1',
      title: 'Firestore Task',
      description: 'Synced via Firestore REST API v1',
      isCompleted: false,
      createdAt: baseTime,
      updatedAt: baseTime,
      revision: 1,
    );

    group('Configuration & URL Validation', () {
      test('enforces HTTPS for remote production hosts', () {
        expect(
          () => FirebaseSyncAdapter(
            projectId: 'prod-app',
            baseUrl: 'http://firestore.googleapis.com/v1',
          ),
          throwsArgumentError,
        );
      });

      test('allows HTTP for local Firebase Emulator hosts', () {
        expect(
          () => FirebaseSyncAdapter(
            projectId: 'demo-app',
            baseUrl: 'http://localhost:8080/v1',
          ),
          returnsNormally,
        );
        expect(
          () => FirebaseSyncAdapter(
            projectId: 'demo-app',
            baseUrl: 'http://127.0.0.1:8080/v1',
          ),
          returnsNormally,
        );
        expect(
          () => FirebaseSyncAdapter(
            projectId: 'demo-app',
            baseUrl: 'http://10.0.2.2:8080/v1',
          ),
          returnsNormally,
        );
      });

      test(
        'rejects empty projectId, empty collectionPath, and non-http schemes',
        () {
          expect(
            () => FirebaseSyncAdapter(projectId: '  '),
            throwsArgumentError,
          );
          expect(
            () => FirebaseSyncAdapter(projectId: 'demo', collectionPath: ''),
            throwsArgumentError,
          );
          expect(
            () => FirebaseSyncAdapter(
              projectId: 'demo',
              baseUrl: 'ftp://firestore.googleapis.com/v1',
            ),
            throwsArgumentError,
          );
        },
      );
    });

    group('Firestore Document Encoding & Decoding', () {
      test('encodes and decodes TaskDto with nullable description and integer revision', () {
        final withNullDesc = TaskDto(
          id: 'task-null',
          title: 'Minimal Task',
          description: null,
          isCompleted: true,
          createdAt: baseTime,
          updatedAt: baseTime.add(const Duration(minutes: 5)),
          isDeleted: false,
          revision: 4,
        );

        final encoded = FirebaseSyncAdapter.encodeDocument(
          withNullDesc,
          idempotencyKey: 'key-1',
        );
        final fields = encoded['fields'] as Map<String, dynamic>;

        expect(fields['id'], {'stringValue': 'task-null'});
        expect(fields['description'], {'nullValue': null});
        expect(fields['is_completed'], {'booleanValue': true});
        expect(fields['revision'], {'integerValue': '4'});
        expect(fields['idempotency_key'], {'stringValue': 'key-1'});

        final decoded = FirebaseSyncAdapter.decodeDocument(<String, dynamic>{
          'name': 'projects/demo-project/databases/(default)/documents/tasks/task-null',
          'fields': fields,
        });

        expect(decoded.id, 'task-null');
        expect(decoded.title, 'Minimal Task');
        expect(decoded.description, isNull);
        expect(decoded.isCompleted, isTrue);
        expect(decoded.revision, 4);
        expect(decoded.createdAt, baseTime);
        expect(decoded.updatedAt, baseTime.add(const Duration(minutes: 5)));
      });

      test('falls back to document name segment and updateTime when omitted from fields', () {
        final decoded = FirebaseSyncAdapter.decodeDocument(<String, dynamic>{
          'name':
              'projects/p/databases/(default)/documents/tasks/doc-from-name',
          'fields': <String, dynamic>{
            'title': <String, dynamic>{'stringValue': 'Derived ID'},
          },
          'createTime': baseTime.toIso8601String(),
          'updateTime': baseTime
              .add(const Duration(seconds: 30))
              .toIso8601String(),
        });

        expect(decoded.id, 'doc-from-name');
        expect(decoded.title, 'Derived ID');
        expect(decoded.revision, 1);
        expect(decoded.createdAt, baseTime);
        expect(decoded.updatedAt, baseTime.add(const Duration(seconds: 30)));
      });
    });

    group('CRUD & Auth Headers', () {
      test('createTask sends POST with documentId, Bearer auth, API key, and Idempotency-Key', () async {
        late http.Request captured;

        final mockClient = MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode(_firestoreDoc(sampleDto)),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final adapter = FirebaseSyncAdapter(
          projectId: 'demo-project',
          apiKey: 'AIzaSyFakeKey',
          authTokenProvider: () async => 'firebase-id-token-123',
          client: mockClient,
        );

        final created = await adapter.createTask(
          sampleDto,
          idempotencyKey: 'idemp-create-1',
        );

        expect(captured.method, 'POST');
        expect(
          captured.url.path,
          '/v1/projects/demo-project/databases/(default)/documents/tasks',
        );
        expect(captured.url.queryParameters['documentId'], 'task-fb-1');
        expect(
          captured.headers['Authorization'],
          'Bearer firebase-id-token-123',
        );
        expect(captured.headers['x-goog-api-key'], 'AIzaSyFakeKey');
        expect(captured.headers['Idempotency-Key'], 'idemp-create-1');

        expect(created.id, 'task-fb-1');
        expect(created.title, 'Firestore Task');
        expect(created.revision, 1);
      });

      test('updateTask sends PATCH with currentDocument.exists, updateMask, If-Match, and incremented revision', () async {
        late http.Request captured;

        final updatedFromServer = sampleDto.copyWith(
          title: 'Updated Title',
          revision: 2,
        );

        final mockClient = MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode(_firestoreDoc(updatedFromServer)),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final adapter = FirebaseSyncAdapter(
          projectId: 'demo-project',
          client: mockClient,
        );

        final result = await adapter.updateTask(
          sampleDto.copyWith(title: 'Updated Title', revision: 1),
          idempotencyKey: 'idemp-upd-1',
        );

        expect(captured.method, 'PATCH');
        expect(
          captured.url.path,
          '/v1/projects/demo-project/databases/(default)/documents/tasks/task-fb-1',
        );
        expect(captured.url.queryParameters['currentDocument.exists'], 'true');
        expect(
          captured.url.queryParametersAll['updateMask.fieldPaths'],
          containsAll(<String>['title', 'revision', 'updated_at']),
        );
        expect(captured.headers['If-Match'], '"1"');
        expect(captured.headers['Idempotency-Key'], 'idemp-upd-1');

        final sentBody = jsonDecode(captured.body) as Map<String, dynamic>;
        final sentFields = sentBody['fields'] as Map<String, dynamic>;
        expect(sentFields['revision'], {'integerValue': '2'});
        expect(result.revision, 2);
      });

      test('deleteTask sends DELETE with If-Match and treats 404 as idempotent success', () async {
        final requests = <http.Request>[];

        final mockClient = MockClient((request) async {
          requests.add(request);
          if (requests.length == 1) {
            return http.Response('{}', 200);
          }
          return http.Response(
            jsonEncode({
              'error': {'code': 404, 'message': 'Document not found'},
            }),
            404,
          );
        });

        final adapter = FirebaseSyncAdapter(
          projectId: 'demo-project',
          client: mockClient,
        );

        await adapter.deleteTask(
          'task-fb-1',
          expectedRevision: 3,
          idempotencyKey: 'idemp-del-1',
        );
        expect(requests[0].method, 'DELETE');
        expect(requests[0].headers['If-Match'], '"3"');
        expect(requests[0].headers['Idempotency-Key'], 'idemp-del-1');

        await expectLater(adapter.deleteTask('already-gone'), completes);
      });

      test(
        'getTask returns TaskDto on 200 and throws NotFoundFailure on 404',
        () async {
          final mockClient = MockClient((request) async {
            if (request.url.path.endsWith('/task-fb-1')) {
              return http.Response(jsonEncode(_firestoreDoc(sampleDto)), 200);
            }
            return http.Response(
              jsonEncode({
                'error': {'code': 404, 'message': 'Not found'},
              }),
              404,
            );
          });

          final adapter = FirebaseSyncAdapter(
            projectId: 'demo-project',
            client: mockClient,
          );

          final found = await adapter.getTask('task-fb-1');
          expect(found.title, 'Firestore Task');

          await expectLater(
            () => adapter.getTask('missing-id'),
            throwsA(isA<NotFoundFailure>()),
          );
        },
      );

      test(
        'automatically refreshes token via OAuth2TokenManager on 401',
        () async {
          var refreshCalls = 0;
          var httpCalls = 0;

          final tokenManager = OAuth2TokenManager(
            initialToken: 'stale-firebase-token',
            onRefreshToken: () async {
              refreshCalls++;
              return 'fresh-firebase-token';
            },
          );

          final mockClient = MockClient((request) async {
            httpCalls++;
            if (request.headers['Authorization'] ==
                'Bearer stale-firebase-token') {
              return http.Response(
                jsonEncode({
                  'error': {'code': 401, 'message': 'Token expired'},
                }),
                401,
              );
            }
            return http.Response(jsonEncode(_firestoreDoc(sampleDto)), 200);
          });

          final adapter = FirebaseSyncAdapter(
            projectId: 'demo-project',
            tokenManager: tokenManager,
            client: mockClient,
          );

          final task = await adapter.getTask('task-fb-1');
          expect(task.id, 'task-fb-1');
          expect(refreshCalls, 1);
          expect(httpCalls, 2);
        },
      );
    });

    group('Conflict Extraction & Error Mapping', () {
      test('409 Conflict hydrates server payload via follow-up GET when error body omits document', () async {
        final serverDoc = sampleDto.copyWith(
          title: 'Server Winner Title',
          isCompleted: true,
          revision: 5,
        );

        final mockClient = MockClient((request) async {
          if (request.method == 'PATCH') {
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 409,
                  'message': 'Revision precondition failed',
                  'status': 'ABORTED',
                },
              }),
              409,
            );
          }
          if (request.method == 'GET') {
            return http.Response(jsonEncode(_firestoreDoc(serverDoc)), 200);
          }
          return http.Response('Unexpected', 500);
        });

        final adapter = FirebaseSyncAdapter(
          projectId: 'demo-project',
          client: mockClient,
        );

        await expectLater(
          () => adapter.updateTask(sampleDto),
          throwsA(
            isA<ConflictFailure>()
                .having((c) => c.entityId, 'entityId', 'task-fb-1')
                .having((c) => c.serverVersion, 'serverVersion', 5)
                .having(
                  (c) => c.remoteData?['title'],
                  'remoteData.title',
                  'Server Winner Title',
                )
                .having(
                  (c) => c.remoteData?['is_completed'],
                  'remoteData.is_completed',
                  isTrue,
                ),
          ),
        );
      });

      test('maps 400 to PermanentSyncFailure, 403 to non-retryable NetworkFailure, and 429/503 to retryable NetworkFailure', () async {
        Future<void> expectStatusMapping(int status, Matcher matcher) async {
          final adapter = FirebaseSyncAdapter(
            projectId: 'demo-project',
            client: MockClient(
              (_) async => http.Response(
                jsonEncode({
                  'error': {'code': status, 'message': 'Status $status'},
                }),
                status,
              ),
            ),
          );
          await expectLater(
            () => adapter.getTask('task-fb-1'),
            throwsA(matcher),
          );
        }

        await expectStatusMapping(400, isA<PermanentSyncFailure>());
        await expectStatusMapping(
          403,
          isA<NetworkFailure>()
              .having((n) => n.statusCode, 'statusCode', 403)
              .having((n) => n.isRetryable, 'isRetryable', isFalse),
        );
        await expectStatusMapping(
          429,
          isA<NetworkFailure>()
              .having((n) => n.statusCode, 'statusCode', 429)
              .having((n) => n.isRetryable, 'isRetryable', isTrue),
        );
        await expectStatusMapping(
          503,
          isA<NetworkFailure>()
              .having((n) => n.statusCode, 'statusCode', 503)
              .having((n) => n.isRetryable, 'isRetryable', isTrue),
        );
      });

      test('maps request timeout to retryable NetworkFailure', () async {
        final adapter = FirebaseSyncAdapter(
          projectId: 'demo-project',
          timeout: const Duration(milliseconds: 20),
          client: MockClient((_) async {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            return http.Response('{}', 200);
          }),
        );

        await expectLater(
          () => adapter.getTask('task-fb-1'),
          throwsA(
            isA<NetworkFailure>().having(
              (n) => n.isRetryable,
              'isRetryable',
              isTrue,
            ),
          ),
        );
      });
    });

    group('Delta Pull & Batch Sync', () {
      test('fetchDelta paginates via runQuery with updated_at cursor and limit+1 lookahead', () async {
        final t1 = sampleDto.copyWith(
          id: 't1',
          updatedAt: DateTime.utc(2026, 3, 1, 10, 0, 0),
        );
        final t2 = sampleDto.copyWith(
          id: 't2',
          updatedAt: DateTime.utc(2026, 3, 1, 10, 5, 0),
        );
        final t3 = sampleDto.copyWith(
          id: 't3',
          updatedAt: DateTime.utc(2026, 3, 1, 10, 10, 0),
        );

        final capturedQueries = <Map<String, dynamic>>[];

        final mockClient = MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.path, endsWith('/documents:runQuery'));
          final decoded = jsonDecode(request.body) as Map<String, dynamic>;
          final sq = decoded['structuredQuery'] as Map<String, dynamic>;
          capturedQueries.add(sq);

          if (!sq.containsKey('where')) {
            // Return 3 docs for limit=2 (+1 lookahead)
            return http.Response(
              jsonEncode([
                {
                  'document': _firestoreDoc(t1),
                  'readTime': baseTime.toIso8601String(),
                },
                {
                  'document': _firestoreDoc(t2),
                  'readTime': baseTime.toIso8601String(),
                },
                {
                  'document': _firestoreDoc(t3),
                  'readTime': baseTime.toIso8601String(),
                },
              ]),
              200,
            );
          }

          return http.Response(
            jsonEncode([
              {
                'document': _firestoreDoc(t3),
                'readTime': baseTime.toIso8601String(),
              },
            ]),
            200,
          );
        });

        final adapter = FirebaseSyncAdapter(
          projectId: 'demo-project',
          client: mockClient,
        );

        final page1 = await adapter.fetchDelta(collection: 'task', limit: 2);
        expect(page1.items.map((e) => e.id), ['t1', 't2']);
        expect(page1.hasMore, isTrue);
        expect(page1.nextCursor, '2026-03-01T10:05:00.000Z');
        expect(capturedQueries[0]['limit'], 3);

        final page2 = await adapter.fetchDelta(
          collection: 'task',
          cursor: page1.nextCursor,
          limit: 2,
        );
        expect(page2.items.map((e) => e.id), ['t3']);
        expect(page2.hasMore, isFalse);
        expect(page2.nextCursor, '2026-03-01T10:10:00.000Z');

        final whereClause = capturedQueries[1]['where'] as Map<String, dynamic>;
        final fieldFilter = whereClause['fieldFilter'] as Map<String, dynamic>;
        expect(fieldFilter['op'], 'GREATER_THAN');
        expect(
          (fieldFilter['value'] as Map<String, dynamic>)['timestampValue'],
          '2026-03-01T10:05:00.000Z',
        );
      });

      test('syncBatch submits Firestore :commit writes and maps writeResults', () async {
        late Map<String, dynamic> capturedBody;

        final mockClient = MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.path, endsWith('/documents:commit'));
          capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'writeResults': [
                {'updateTime': baseTime.toIso8601String()},
                {'updateTime': baseTime.toIso8601String()},
              ],
              'commitTime': baseTime.toIso8601String(),
            }),
            200,
          );
        });

        final adapter = FirebaseSyncAdapter(
          projectId: 'demo-project',
          client: mockClient,
        );

        final batchReq = BatchSyncRequest(
          batchId: 'batch-fb-1',
          operations: [
            BatchOperationItem(
              id: 'op-1',
              entityType: 'task',
              entityId: 'task-fb-1',
              operationType: SyncOperationType.create,
              payload: sampleDto.toJson(),
              idempotencyKey: 'ik-1',
            ),
            const BatchOperationItem(
              id: 'op-2',
              entityType: 'task',
              entityId: 'task-fb-2',
              operationType: SyncOperationType.delete,
              payload: <String, dynamic>{},
              idempotencyKey: 'ik-2',
            ),
          ],
        );

        final response = await adapter.syncBatch(batchReq);
        final writes = capturedBody['writes'] as List<dynamic>;

        expect(writes.length, 2);
        expect((writes[0] as Map<String, dynamic>)['currentDocument'], {
          'exists': false,
        });
        expect(
          (writes[1] as Map<String, dynamic>)['delete'],
          'projects/demo-project/databases/(default)/documents/tasks/task-fb-2',
        );
        expect(response.successCount, 2);
        expect(response.results[0].serverRevision, 1);
      });

      test(
        'syncBatch isolates conflicts individually when :commit returns 409',
        () async {
          final serverConflictDoc = sampleDto.copyWith(
            id: 'task-conflict',
            title: 'Remote Modified',
            revision: 4,
          );

          final mockClient = MockClient((request) async {
            if (request.url.path.endsWith('/documents:commit')) {
              return http.Response(
                jsonEncode({
                  'error': {'code': 409, 'message': 'Precondition failed'},
                }),
                409,
              );
            }
            if (request.method == 'POST' &&
                request.url.queryParameters['documentId'] == 'task-ok') {
              return http.Response(
                jsonEncode(_firestoreDoc(sampleDto.copyWith(id: 'task-ok'))),
                200,
              );
            }
            if (request.method == 'PATCH' &&
                request.url.path.endsWith('/task-conflict')) {
              return http.Response(
                jsonEncode({
                  'error': {'code': 409, 'message': 'Revision mismatch'},
                }),
                409,
              );
            }
            if (request.method == 'GET' &&
                request.url.path.endsWith('/task-conflict')) {
              return http.Response(
                jsonEncode(_firestoreDoc(serverConflictDoc)),
                200,
              );
            }
            return http.Response('Not Found', 404);
          });

          final adapter = FirebaseSyncAdapter(
            projectId: 'demo-project',
            client: mockClient,
          );

          final response = await adapter.syncBatch(
            BatchSyncRequest(
              batchId: 'batch-conflict',
              operations: [
                BatchOperationItem(
                  id: 'op-ok',
                  entityType: 'task',
                  entityId: 'task-ok',
                  operationType: SyncOperationType.create,
                  payload: sampleDto.copyWith(id: 'task-ok').toJson(),
                  idempotencyKey: 'ik-ok',
                ),
                BatchOperationItem(
                  id: 'op-conflict',
                  entityType: 'task',
                  entityId: 'task-conflict',
                  operationType: SyncOperationType.update,
                  payload: sampleDto.copyWith(id: 'task-conflict').toJson(),
                  idempotencyKey: 'ik-conflict',
                  revision: 1,
                ),
              ],
            ),
          );

          expect(response.successCount, 1);
          expect(response.conflictCount, 1);
          expect(response.results[1].isConflict, isTrue);
          expect(response.results[1].serverRevision, 4);
          expect(response.results[1].conflictData?['title'], 'Remote Modified');
        },
      );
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

      test('wires FirebaseSyncAdapter into SyncEngine for push, 409 conflict, and delta pull', () async {
        final remoteDocs = <String, TaskDto>{};
        var forceConflictOnPatch = false;

        final mockClient = MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path.endsWith('/documents/tasks')) {
            final id = request.url.queryParameters['documentId']!;
            final doc = FirebaseSyncAdapter.decodeDocument(<String, dynamic>{
              'name':
                  'projects/demo-project/databases/(default)/documents/tasks/$id',
              'fields':
                  (jsonDecode(request.body) as Map<String, dynamic>)['fields'],
            });
            remoteDocs[id] = doc;
            return http.Response(jsonEncode(_firestoreDoc(doc)), 200);
          }

          if (request.method == 'PATCH' &&
              request.url.path.contains('/documents/tasks/')) {
            final id = request.url.pathSegments.last;
            if (forceConflictOnPatch) {
              remoteDocs[id] = remoteDocs[id]!.copyWith(
                title: 'Firestore Remote Concurrent Edit',
                isCompleted: true,
                revision: 7,
              );
              return http.Response(
                jsonEncode({
                  'error': {'code': 409, 'message': 'Version mismatch'},
                }),
                409,
              );
            }
          }

          if (request.method == 'GET' &&
              request.url.path.contains('/documents/tasks/')) {
            final id = request.url.pathSegments.last;
            final doc = remoteDocs[id];
            if (doc == null) return http.Response('{}', 404);
            return http.Response(jsonEncode(_firestoreDoc(doc)), 200);
          }

          if (request.method == 'POST' &&
              request.url.path.endsWith('/documents:runQuery')) {
            final remoteOnly = TaskDto(
              id: 'remote-fb-99',
              title: 'Created on Firestore Web',
              description: 'Pulled via delta sync',
              isCompleted: false,
              createdAt: baseTime,
              updatedAt: baseTime.add(const Duration(minutes: 10)),
              revision: 1,
            );
            return http.Response(
              jsonEncode([
                {
                  'document': _firestoreDoc(remoteOnly),
                  'readTime': baseTime
                      .add(const Duration(minutes: 10))
                      .toIso8601String(),
                },
              ]),
              200,
            );
          }

          return http.Response(
            'Unhandled: ${request.method} ${request.url}',
            500,
          );
        });

        final adapter = FirebaseSyncAdapter(
          projectId: 'demo-project',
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

        // 1. Offline create -> push sync
        final created = (await repository.createTask(
          title: 'Local Draft',
          description: 'Offline note',
        )).dataOrNull!;
        final pushResult = await engine.sync();

        expect(pushResult.isSuccess, isTrue);
        expect(pushResult.operationsSucceeded, 1);
        final synced = await repository.getTaskById(created.id);
        expect(synced?.syncStatus, SyncStatus.synced);
        expect(synced?.remoteRevision, 1);

        // 2. Local edit + concurrent Firestore 409 -> ConflictRecord stored
        await repository.updateTask(synced!.copyWith(title: 'Client Edit'));
        forceConflictOnPatch = true;
        final conflictResult = await engine.sync();

        expect(conflictResult.conflictsDetected, 1);
        final conflicts = await repository.watchConflicts().first;
        expect(conflicts.length, 1);
        expect(conflicts.first.serverTitle, 'Firestore Remote Concurrent Edit');
        expect(conflicts.first.serverIsCompleted, isTrue);
        expect(conflicts.first.serverRevision, 7);

        // 3. Delta pull -> remote doc stored locally and checkpoint saved
        final applied = await engine.pullDeltaChanges();
        expect(applied, 1);
        final pulled = await repository.getTaskById('remote-fb-99');
        expect(pulled?.title, 'Created on Firestore Web');
        final checkpoint = await db.syncCheckpointDao.getCheckpoint('task');
        expect(checkpoint?.lastCursor, '2026-03-01T10:10:00.000Z');
      });
    });
  });
}
