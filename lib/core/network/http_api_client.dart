import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/logging/app_logger.dart';
import 'package:flutter_offline_first_starter/core/network/api_client.dart';
import 'package:flutter_offline_first_starter/core/network/tls_security_policy.dart';
import 'package:flutter_offline_first_starter/core/network/token_refresh_interceptor.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/batch_sync.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/delta_sync.dart';
import 'package:http/http.dart' as http;

/// Production HTTP implementation of [RemoteApiClient].
///
/// Features:
/// - Enforces HTTPS for non-localhost hosts.
/// - Request timeout guarantees.
/// - Idempotency key transmission via HTTP headers.
/// - Safe error mapping and credential redaction.
/// - Automatic OAuth2 token refresh interceptor.
/// - Bulk batch synchronization and cursor-based delta pull.
class HttpRemoteApiClient implements RemoteApiClient {
  HttpRemoteApiClient({
    required this.baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
    this.logger,
    this.authTokenProvider,
    this.tokenManager,
    this.tlsPolicy,
  }) : _client = client ?? http.Client() {
    _validateBaseUrl(baseUrl);
  }

  final String baseUrl;
  final http.Client _client;
  final Duration timeout;
  final AppLogger? logger;
  final Future<String?> Function()? authTokenProvider;
  final OAuth2TokenManager? tokenManager;
  final TlsSecurityPolicy? tlsPolicy;

  /// Security invariant: Enforces HTTPS unless connecting to local development hosts.
  static void _validateBaseUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      throw ArgumentError('Invalid base URL: $url');
    }

    final isLocal =
        uri.host == 'localhost' ||
        uri.host == '127.0.0.1' ||
        uri.host == '10.0.2.2' || // Android emulator localhost
        uri.host == '10.0.3.2'; // Genymotion localhost

    final isHttp = uri.scheme == 'http';
    final isHttps = uri.scheme == 'https';

    if (!isHttp && !isHttps) {
      throw ArgumentError.value(
        url,
        'baseUrl',
        'Unsupported URL scheme "${uri.scheme}". Only HTTP and HTTPS are permitted.',
      );
    }

    if (isHttp && !isLocal) {
      throw ArgumentError.value(
        url,
        'baseUrl',
        'Insecure HTTP is strictly forbidden for production hosts. Use HTTPS.',
      );
    }
  }

  Future<Map<String, String>> _buildHeaders({String? idempotencyKey}) async {
    final headers = <String, String>{
      'Content-Type': 'application/json; charset=UTF-8',
      'Accept': 'application/json',
    };

    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      headers['Idempotency-Key'] = idempotencyKey;
    }

    if (tokenManager != null) {
      final token = await tokenManager!.getAccessToken();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    } else if (authTokenProvider != null) {
      final token = await authTokenProvider!();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    }

    return headers;
  }

  Uri _buildUri(String path, [Map<String, String>? queryParams]) {
    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final fullUrl = '$cleanBase$cleanPath';
    final uri = Uri.parse(fullUrl);
    if (queryParams != null && queryParams.isNotEmpty) {
      return uri.replace(queryParameters: queryParams);
    }
    return uri;
  }

  @override
  Future<TaskDto> createTask(TaskDto dto, {String? idempotencyKey}) async {
    final uri = _buildUri('/tasks');
    final body = jsonEncode(dto.toJson());

    logger?.debug('POST $uri (idempotencyKey: $idempotencyKey)');

    final response = await _sendRequest(
      (headers) => _client.post(uri, headers: headers, body: body),
      idempotencyKey: idempotencyKey,
    );

    return _handleResponse(
      response,
      (dynamic json) => TaskDto.fromJson(json as Map<String, dynamic>),
    );
  }

  @override
  Future<TaskDto> updateTask(TaskDto dto, {String? idempotencyKey}) async {
    final uri = _buildUri('/tasks/${dto.id}');
    final body = jsonEncode(dto.toJson());

    logger?.debug('PUT $uri (idempotencyKey: $idempotencyKey)');

    final response = await _sendRequest(
      (headers) => _client.put(uri, headers: headers, body: body),
      idempotencyKey: idempotencyKey,
    );

    return _handleResponse(
      response,
      (dynamic json) => TaskDto.fromJson(json as Map<String, dynamic>),
      entityId: dto.id,
    );
  }

  @override
  Future<void> deleteTask(
    String id, {
    int? expectedRevision,
    String? idempotencyKey,
  }) async {
    final queryParams = expectedRevision != null
        ? {'revision': expectedRevision.toString()}
        : null;
    final uri = _buildUri('/tasks/$id', queryParams);

    logger?.debug('DELETE $uri (idempotencyKey: $idempotencyKey)');

    final response = await _sendRequest(
      (headers) => _client.delete(uri, headers: headers),
      idempotencyKey: idempotencyKey,
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return;
    }

    if (response.statusCode == 404) {
      logger?.info(
        'HttpRemoteApiClient: DELETE $uri returned 404; treating as idempotently deleted.',
      );
      return;
    }

    _handleErrorStatus(response, entityId: id);
  }

  @override
  Future<List<TaskDto>> fetchTasks({DateTime? since}) async {
    final queryParams = since != null
        ? {'since': since.toIso8601String()}
        : null;
    final uri = _buildUri('/tasks', queryParams);

    final response = await _sendRequest(
      (headers) => _client.get(uri, headers: headers),
    );

    return _handleResponse(response, (dynamic json) {
      final List<dynamic> items;
      if (json is List) {
        items = json;
      } else if (json is Map<String, dynamic>) {
        items =
            json['items'] as List<dynamic>? ??
            json['data'] as List<dynamic>? ??
            json['tasks'] as List<dynamic>? ??
            [];
      } else {
        items = [];
      }
      return items
          .map((dynamic item) => TaskDto.fromJson(item as Map<String, dynamic>))
          .toList();
    });
  }

  @override
  Future<TaskDto> getTask(String id) async {
    final uri = _buildUri('/tasks/$id');

    final response = await _sendRequest(
      (headers) => _client.get(uri, headers: headers),
    );

    return _handleResponse(
      response,
      (dynamic json) => TaskDto.fromJson(json as Map<String, dynamic>),
      entityId: id,
    );
  }

  @override
  Future<BatchSyncResponse> syncBatch(BatchSyncRequest request) async {
    final uri = _buildUri('/sync/batch');
    final body = jsonEncode(request.toJson());

    logger?.debug(
      'POST $uri (Batch ${request.batchId}, ${request.operations.length} ops)',
    );

    final response = await _sendRequest(
      (headers) => _client.post(uri, headers: headers, body: body),
      idempotencyKey: request.batchId,
    );

    return _handleResponse(
      response,
      (dynamic json) =>
          BatchSyncResponse.fromJson(json as Map<String, dynamic>),
    );
  }

  @override
  Future<DeltaSyncPage> fetchDelta({
    required String collection,
    String? cursor,
    int limit = 50,
  }) async {
    final queryParams = <String, String>{
      'collection': collection,
      'limit': limit.toString(),
      'cursor': ?cursor,
    };
    final uri = _buildUri('/sync/changes', queryParams);

    final response = await _sendRequest(
      (headers) => _client.get(uri, headers: headers),
    );

    return _handleResponse(
      response,
      (dynamic json) => DeltaSyncPage.fromJson(json as Map<String, dynamic>),
    );
  }

  Future<http.Response> _sendRequest(
    Future<http.Response> Function(Map<String, String> headers) action, {
    String? idempotencyKey,
  }) async {
    try {
      var headers = await _buildHeaders(idempotencyKey: idempotencyKey);
      var response = await action(headers).timeout(timeout);
      if (response.statusCode == 401 && tokenManager != null) {
        logger?.info(
          'HttpRemoteApiClient: Received 401; attempting token refresh...',
        );
        await tokenManager!.refreshToken();
        headers = await _buildHeaders(idempotencyKey: idempotencyKey);
        response = await action(headers).timeout(timeout);
      }
      return response;
    } on TimeoutException {
      throw NetworkFailure(
        'Request to remote API timed out after ${timeout.inSeconds}s.',
        isRetryable: true,
      );
    } on SocketException catch (e) {
      throw NetworkFailure(
        'Network connection failed: ${e.message}',
        isRetryable: true,
      );
    } on http.ClientException catch (e) {
      throw NetworkFailure(
        'HTTP transport error: ${e.message}',
        isRetryable: true,
      );
    } catch (e) {
      throw NetworkFailure(
        'Unexpected transport failure: $e',
        isRetryable: true,
      );
    }
  }

  T _handleResponse<T>(
    http.Response response,
    T Function(dynamic json) parser, {
    String? entityId,
  }) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      try {
        final dynamic decoded = jsonDecode(response.body);
        return parser(decoded);
      } catch (e) {
        throw NetworkFailure(
          'Failed to parse server response payload: $e',
          statusCode: response.statusCode,
          isRetryable: false,
        );
      }
    }

    _handleErrorStatus(response, entityId: entityId);
  }

  Never _handleErrorStatus(http.Response response, {String? entityId}) {
    final statusCode = response.statusCode;
    Map<String, dynamic>? decodedBody;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        decodedBody = decoded;
      }
    } catch (_) {
      // Body was not JSON
    }

    final message =
        decodedBody?['message'] as String? ??
        decodedBody?['error'] as String? ??
        'HTTP $statusCode ${response.reasonPhrase ?? ''}';

    if (statusCode == 409) {
      final serverVersion =
          decodedBody?['revision'] as int? ??
          decodedBody?['version'] as int? ??
          decodedBody?['server_revision'] as int?;
      final remoteData =
          decodedBody?['current_state'] as Map<String, dynamic>? ??
          decodedBody?['data'] as Map<String, dynamic>? ??
          (decodedBody != null && decodedBody.containsKey('title')
              ? decodedBody
              : null);

      throw ConflictFailure(
        message,
        entityId: entityId ?? decodedBody?['id']?.toString() ?? 'unknown',
        serverVersion: serverVersion,
        remoteData: remoteData,
      );
    }

    if (statusCode == 404) {
      throw NotFoundFailure(message);
    }

    if (statusCode == 400 || statusCode == 422) {
      throw PermanentSyncFailure(
        'Validation error from server ($statusCode): $message',
      );
    }

    if (statusCode == 401 || statusCode == 403) {
      throw NetworkFailure(
        'Authentication/Authorization error ($statusCode): $message',
        statusCode: statusCode,
        isRetryable: false,
      );
    }

    final isServer5xx = statusCode >= 500 && statusCode < 600;
    throw NetworkFailure(
      'Server error ($statusCode): $message',
      statusCode: statusCode,
      isRetryable: isServer5xx,
    );
  }
}
