import 'dart:convert';

import 'package:flutter_offline_first_starter/core/network/http_api_client.dart';
import 'package:flutter_offline_first_starter/core/network/token_refresh_interceptor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('OAuth2 Token Refresh Interceptor', () {
    test(
      'mutex locks concurrent token refresh requests to a single execution',
      () async {
        int refreshCallCount = 0;

        final manager = OAuth2TokenManager(
          onRefreshToken: () async {
            refreshCallCount++;
            await Future<void>.delayed(const Duration(milliseconds: 50));
            return 'new-access-token-$refreshCallCount';
          },
        );

        // Trigger 3 concurrent refresh calls simultaneously
        final future1 = manager.refreshToken();
        final future2 = manager.refreshToken();
        final future3 = manager.refreshToken();

        final results = await Future.wait([future1, future2, future3]);

        // Only ONE underlying refresh call was made
        expect(refreshCallCount, 1);
        expect(results[0], 'new-access-token-1');
        expect(results[1], 'new-access-token-1');
        expect(results[2], 'new-access-token-1');
      },
    );

    test('HttpRemoteApiClient automatically refreshes token and retries on 401 Unauthorized', () async {
      int requestAttempts = 0;
      int refreshAttempts = 0;

      final tokenManager = OAuth2TokenManager(
        initialToken: 'expired-token',
        onRefreshToken: () async {
          refreshAttempts++;
          return 'fresh-token';
        },
      );

      final mockClient = MockClient((request) async {
        requestAttempts++;
        if (request.headers['Authorization'] == 'Bearer expired-token') {
          return http.Response(jsonEncode({'error': 'Unauthorized'}), 401);
        }
        return http.Response(
          jsonEncode({
            'id': 'task-1',
            'title': 'Authenticated Task',
            'created_at': DateTime.now().toUtc().toIso8601String(),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
            'revision': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final apiClient = HttpRemoteApiClient(
        baseUrl: 'http://localhost:8080',
        client: mockClient,
        tokenManager: tokenManager,
      );

      final task = await apiClient.getTask('task-1');

      expect(task.id, 'task-1');
      expect(refreshAttempts, 1);
      expect(
        requestAttempts,
        2,
      ); // Initial expired attempt + retried attempt with fresh token
    });
  });
}
