import 'dart:convert';

import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/network/http_api_client.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('Remote API Clients', () {
    final now = DateTime.utc(2026, 1, 1, 12, 0, 0);

    final sampleDto = TaskDto(
      id: 'task-1',
      title: 'Sample Task',
      description: 'Sample Description',
      isCompleted: false,
      createdAt: now,
      updatedAt: now,
      revision: 1,
    );

    group('FakeRemoteApiClient', () {
      late FakeRemoteApiClient fakeClient;

      setUp(() {
        fakeClient = FakeRemoteApiClient(latency: Duration.zero);
      });

      test('creates and retrieves task', () async {
        final created = await fakeClient.createTask(sampleDto);
        expect(created.id, sampleDto.id);
        expect(created.revision, 1);

        final fetched = await fakeClient.getTask(sampleDto.id);
        expect(fetched.title, sampleDto.title);
      });

      test('updates task and increments revision', () async {
        await fakeClient.createTask(sampleDto);
        final updated = await fakeClient.updateTask(sampleDto);
        expect(updated.revision, 2);
      });

      test('throws NetworkFailure when offline', () async {
        fakeClient.isOffline = true;
        expect(
          () => fakeClient.createTask(sampleDto),
          throwsA(isA<NetworkFailure>()),
        );
      });

      test('throws ConflictFailure when simulateConflict is enabled', () async {
        fakeClient.simulateConflict = true;
        expect(
          () => fakeClient.createTask(sampleDto),
          throwsA(isA<ConflictFailure>()),
        );
      });
    });

    group('HttpRemoteApiClient', () {
      test('enforces HTTPS for remote production hosts', () {
        expect(
          () => HttpRemoteApiClient(baseUrl: 'http://api.production.com/v1'),
          throwsArgumentError,
        );
      });

      test('permits HTTP for localhost and local development IPs', () {
        expect(
          () => HttpRemoteApiClient(baseUrl: 'http://localhost:8080'),
          returnsNormally,
        );
        expect(
          () => HttpRemoteApiClient(baseUrl: 'http://127.0.0.1:8080'),
          returnsNormally,
        );
        expect(
          () => HttpRemoteApiClient(baseUrl: 'http://10.0.2.2:8080'),
          returnsNormally,
        );
      });

      test('sends Idempotency-Key header on mutations', () async {
        String? capturedHeader;

        final mockClient = MockClient((request) async {
          capturedHeader = request.headers['Idempotency-Key'];
          return http.Response(
            jsonEncode(sampleDto.toJson()),
            201,
            headers: {'content-type': 'application/json'},
          );
        });

        final client = HttpRemoteApiClient(
          baseUrl: 'http://localhost:8080',
          client: mockClient,
        );

        await client.createTask(sampleDto, idempotencyKey: 'idemp-xyz-123');
        expect(capturedHeader, 'idemp-xyz-123');
      });

      test('parses 409 Conflict with remote payload and revision', () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'error': 'Version conflict',
              'id': 'task-1',
              'revision': 3,
              'current_state': {
                'id': 'task-1',
                'title': 'Server Title',
                'is_completed': true,
              },
            }),
            409,
            headers: {'content-type': 'application/json'},
          );
        });

        final client = HttpRemoteApiClient(
          baseUrl: 'http://localhost:8080',
          client: mockClient,
        );

        expect(
          () => client.updateTask(sampleDto),
          throwsA(
            isA<ConflictFailure>()
                .having((c) => c.serverVersion, 'serverVersion', 3)
                .having((c) => c.entityId, 'entityId', 'task-1'),
          ),
        );
      });

      test('parses 400 Bad Request into PermanentSyncFailure', () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({'message': 'Invalid title'}),
            400,
            headers: {'content-type': 'application/json'},
          );
        });

        final client = HttpRemoteApiClient(
          baseUrl: 'http://localhost:8080',
          client: mockClient,
        );

        expect(
          () => client.createTask(sampleDto),
          throwsA(isA<PermanentSyncFailure>()),
        );
      });

      test('parses 500 Server Error into retryable NetworkFailure', () async {
        final mockClient = MockClient((request) async {
          return http.Response('Internal Server Error', 500);
        });

        final client = HttpRemoteApiClient(
          baseUrl: 'http://localhost:8080',
          client: mockClient,
        );

        expect(
          () => client.createTask(sampleDto),
          throwsA(
            isA<NetworkFailure>()
                .having((n) => n.isRetryable, 'isRetryable', isTrue)
                .having((n) => n.statusCode, 'statusCode', 500),
          ),
        );
      });

      test(
        'fetchTasks correctly parses top-level JSON array response',
        () async {
          final mockClient = MockClient((request) async {
            final arrayJson = jsonEncode([
              sampleDto.toJson(),
              sampleDto.copyWith(id: 'task-2', title: 'Task 2').toJson(),
            ]);
            return http.Response(
              arrayJson,
              200,
              headers: {'content-type': 'application/json'},
            );
          });

          final client = HttpRemoteApiClient(
            baseUrl: 'http://localhost:8080',
            client: mockClient,
          );

          final items = await client.fetchTasks();
          expect(items.length, 2);
          expect(items[0].id, 'task-1');
          expect(items[1].id, 'task-2');
        },
      );

      test('TaskDto parses integer epoch timestamps safely', () {
        final json = {
          'id': 'epoch-task',
          'title': 'Epoch Task',
          'created_at': 1767225600000, // 2026-01-01 00:00:00 UTC
          'updated_at': 1767225600000,
          'revision': 1,
        };

        final dto = TaskDto.fromJson(json);
        expect(dto.id, 'epoch-task');
        expect(dto.createdAt, DateTime.utc(2026, 1, 1, 0, 0, 0));
        expect(dto.updatedAt, DateTime.utc(2026, 1, 1, 0, 0, 0));
      });

      test(
        'deleteTask treats 404 response as idempotent deletion success',
        () async {
          final mockClient = MockClient((request) async {
            return http.Response(
              jsonEncode({'message': 'Task not found'}),
              404,
              headers: {'content-type': 'application/json'},
            );
          });

          final client = HttpRemoteApiClient(
            baseUrl: 'http://localhost:8080',
            client: mockClient,
          );

          // Should return normally without throwing NotFoundFailure
          await expectLater(client.deleteTask('already-deleted-id'), completes);
        },
      );

      test('HttpRemoteApiClient rejects non-http/https URL schemes', () {
        expect(
          () => HttpRemoteApiClient(baseUrl: 'ftp://ftp.server.com/v1'),
          throwsArgumentError,
        );
        expect(
          () => HttpRemoteApiClient(baseUrl: 'custom-scheme://host'),
          throwsArgumentError,
        );
      });
    });
  });
}
