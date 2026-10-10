import 'package:flutter_offline_first_starter/core/logging/app_logger.dart';
import 'package:flutter_offline_first_starter/core/network/http_api_client.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Security Safeguards & Hardening', () {
    test('SafeConsoleLogger redacts Bearer tokens from log strings', () {
      const sensitive =
          'Sending authorization header: Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.token123';
      final sanitized = SafeConsoleLogger.sanitize(sensitive);

      expect(
        sanitized,
        isNot(contains('eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.token123')),
      );
      expect(sanitized, contains('Bearer [REDACTED]'));
    });

    test('SafeConsoleLogger redacts API keys and secrets from log strings', () {
      const sensitive =
          'Request failed with api_key="secret-key-9999" and password=SuperSecretPass!';
      final sanitized = SafeConsoleLogger.sanitize(sensitive);

      expect(sanitized, isNot(contains('secret-key-9999')));
      expect(sanitized, isNot(contains('SuperSecretPass!')));
      expect(sanitized, contains('api_key="[REDACTED]"'));
      expect(sanitized, contains('password=[REDACTED]'));
    });

    test('HttpRemoteApiClient rejects unencrypted HTTP URLs in production', () {
      expect(
        () => HttpRemoteApiClient(baseUrl: 'http://api.production-server.com'),
        throwsArgumentError,
      );
    });

    test('TaskDto handles malformed and incomplete JSON payloads safely without crashing', () {
      // Missing id
      expect(
        () => TaskDto.fromJson({'title': 'No ID', 'created_at': '2026-01-01'}),
        throwsFormatException,
      );

      // Missing title
      expect(
        () => TaskDto.fromJson({'id': '123', 'created_at': '2026-01-01'}),
        throwsFormatException,
      );

      // Corrupt datetime
      expect(
        () => TaskDto.fromJson({
          'id': '123',
          'title': 'Test',
          'created_at': 'not-a-date',
          'updated_at': '2026-01-01',
        }),
        throwsFormatException,
      );
    });

    test('Domain validation blocks oversized inputs to prevent resource exhaustion', () {
      final oversizedTitle = 'X' * (Task.maxTitleLength + 50);
      final task = Task(
        id: '1',
        title: oversizedTitle,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final result = task.validate();
      expect(result.isFailure, isTrue);
    });
  });
}
