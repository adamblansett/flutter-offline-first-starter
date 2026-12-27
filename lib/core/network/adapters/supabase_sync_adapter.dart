import 'dart:async';
import 'dart:convert';

import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/logging/app_logger.dart';
import 'package:flutter_offline_first_starter/core/network/api_client.dart';
import 'package:flutter_offline_first_starter/core/network/token_refresh_interceptor.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/batch_sync.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/delta_sync.dart';
import 'package:flutter_offline_first_starter/sync/domain/models/sync_operation.dart';
import 'package:http/http.dart' as http;

/// Supabase PostgREST v1 implementation of [RemoteApiClient].
///
/// Communicates directly with Supabase's `/rest/v1` endpoints using the
/// starter's lightweight `package:http` transport—requiring zero heavy native
/// Supabase plugins and staying fully testable in headless Linux CI.
///
/// Key capabilities:
/// - Standard Supabase authentication (`apikey` header + `Authorization: Bearer`
///   using a user JWT from `authTokenProvider` / [OAuth2TokenManager], falling
///   back to [anonKey] when unauthenticated).
/// - Optimistic concurrency control using conditional PostgREST predicates
///   (`?id=eq.<id>&revision=eq.<rev>`) plus `If-Match` headers. Maps both
///   HTTP `409`/`412` and empty conditional `PATCH`/`DELETE` updates into
///   [ConflictFailure] enriched with the latest server row.
/// - Cursor-based delta pull using `updated_at=gt.<cursor>&order=updated_at.asc`
///   with `limit + 1` lookahead pagination.
/// - Batch synchronization combining bulk PostgREST upsert
///   (`Prefer: resolution=merge-duplicates,return=representation`) and bulk
///   deletes with isolated optimistic-concurrency updates.
/// - Strict HTTPS enforcement with local Supabase CLI exemptions (`localhost`,
///   `127.0.0.1`, `10.0.2.2`, `10.0.3.2`).
class SupabaseSyncAdapter implements RemoteApiClient {
  /// Creates a [SupabaseSyncAdapter] targeting [supabaseUrl] and [tableName].
  ///
  /// For local development with the Supabase CLI, pass
  /// `supabaseUrl: 'http://localhost:54321'` (or `http://10.0.2.2:54321` on
  /// Android emulators).
  SupabaseSyncAdapter({
    required this.supabaseUrl,
    required this.anonKey,
    this.tableName = 'tasks',
    this.schema = 'public',
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
    this.logger,
    this.authTokenProvider,
    this.tokenManager,
  }) : _client = client ?? http.Client() {
    if (anonKey.trim().isEmpty) {
      throw ArgumentError.value(
        anonKey,
        'anonKey',
        'Supabase anonKey must not be empty.',
      );
    }
    if (tableName.trim().isEmpty) {
      throw ArgumentError.value(
        tableName,
        'tableName',
        'Supabase tableName must not be empty.',
      );
    }
    _validateBaseUrl(supabaseUrl);
  }

  /// Supabase project URL (e.g. `https://<project-ref>.supabase.co`).
  final String supabaseUrl;

  /// Supabase project anon/publishable API key sent via the `apikey` header.
  final String anonKey;

  /// PostgREST table backing task synchronization (defaults to `'tasks'`).
  final String tableName;

  /// Postgres schema name (defaults to `'public'`).
  final String schema;

  /// Request timeout applied to each HTTP round-trip.
  final Duration timeout;

  /// Optional privacy-safe logger.
  final AppLogger? logger;

  /// Optional callback supplying a Supabase Auth access JWT for Bearer auth.
  final Future<String?> Function()? authTokenProvider;

  /// Optional OAuth2 token manager supporting automatic 401 refresh.
  final OAuth2TokenManager? tokenManager;

  final http.Client _client;

  String _resolveTable(String collection) {
    if (collection.isEmpty || collection == 'task') {
      return tableName;
    }
    return collection;
  }

  /// Security invariant: enforces HTTPS unless targeting a local CLI host.
  static void _validateBaseUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      throw ArgumentError('Invalid Supabase URL: $url');
    }

    final isLocal =
        uri.host == 'localhost' ||
        uri.host == '127.0.0.1' ||
        uri.host == '10.0.2.2' ||
        uri.host == '10.0.3.2';

    final isHttp = uri.scheme == 'http';
    final isHttps = uri.scheme == 'https';

    if (!isHttp && !isHttps) {
      throw ArgumentError.value(
        url,
        'supabaseUrl',
        'Unsupported URL scheme "${uri.scheme}". Only HTTP and HTTPS are permitted.',
      );
    }

    if (isHttp && !isLocal) {
      throw ArgumentError.value(
        url,
        'supabaseUrl',
        'Insecure HTTP is strictly forbidden for production hosts. Use HTTPS.',
      );
    }
  }

  Uri _buildRestUri(String table, [Map<String, String>? queryParams]) {
    final cleanBase = supabaseUrl.endsWith('/')
        ? supabaseUrl.substring(0, supabaseUrl.length - 1)
        : supabaseUrl;
    final baseWithRest = cleanBase.endsWith('/rest/v1')
        ? cleanBase
        : '$cleanBase/rest/v1';
    final uri = Uri.parse('$baseWithRest/$table');
    if (queryParams != null && queryParams.isNotEmpty) {
      return uri.replace(queryParameters: queryParams);
    }
    return uri;
  }

  Future<Map<String, String>> _buildHeaders({
    String? prefer,
    String? idempotencyKey,
    int? expectedRevision,
    bool isWrite = false,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json; charset=UTF-8',
      'Accept': 'application/json',
      'apikey': anonKey,
    };

    if (schema != 'public' && schema.isNotEmpty) {
      headers[isWrite ? 'Content-Profile' : 'Accept-Profile'] = schema;
    }

    if (prefer != null && prefer.isNotEmpty) {
      headers['Prefer'] = prefer;
    }

    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      headers['Idempotency-Key'] = idempotencyKey;
    }

    if (expectedRevision != null) {
      headers['If-Match'] = '"$expectedRevision"';
    }

    String? bearerToken;
    if (tokenManager != null) {
      bearerToken = await tokenManager!.getAccessToken();
    } else if (authTokenProvider != null) {
      bearerToken = await authTokenProvider!();
    }

    final effectiveBearer = (bearerToken != null && bearerToken.isNotEmpty)
        ? bearerToken
        : anonKey;
    headers['Authorization'] = 'Bearer $effectiveBearer';

    return headers;
  }

  @override
  Future<TaskDto> createTask(TaskDto dto, {String? idempotencyKey}) async {
    final uri = _buildRestUri(tableName);
    final payload = dto.copyWith(revision: 1).toJson();
    final body = jsonEncode(payload);

    logger?.debug('Supabase POST $uri (idempotencyKey: $idempotencyKey)');

    final response = await _sendRequest(
      (headers) => _client.post(uri, headers: headers, body: body),
      prefer: 'return=representation',
      idempotencyKey: idempotencyKey,
      isWrite: true,
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return _parseSingleRowResponse(response, entityId: dto.id);
    }

    await _throwMappedError(response, entityId: dto.id);
  }

  @override
  Future<TaskDto> updateTask(TaskDto dto, {String? idempotencyKey}) async {
    final uri = _buildRestUri(tableName, <String, String>{
      'id': 'eq.${dto.id}',
      'revision': 'eq.${dto.revision}',
    });
    final payload = dto.copyWith(revision: dto.revision + 1).toJson();
    final body = jsonEncode(payload);

    logger?.debug(
      'Supabase PATCH $uri (expectedRevision: ${dto.revision}, idempotencyKey: $idempotencyKey)',
    );

    final response = await _sendRequest(
      (headers) => _client.patch(uri, headers: headers, body: body),
      prefer: 'return=representation',
      idempotencyKey: idempotencyKey,
      expectedRevision: dto.revision,
      isWrite: true,
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      final rows = _parseRowList(response);
      if (rows.isNotEmpty) {
        return rows.first;
      }

      // Conditional PATCH matched zero rows: determine whether the row was
      // deleted remotely (404) or updated concurrently to a newer revision (409).
      final existing = await _tryFetchCurrentRow(dto.id);
      if (existing != null) {
        throw ConflictFailure(
          'Optimistic concurrency mismatch for task ${dto.id}: '
          'server revision (${existing.revision}) differs from expected (${dto.revision}).',
          entityId: dto.id,
          serverVersion: existing.revision,
          remoteData: existing.toJson(),
        );
      }

      throw NotFoundFailure(
        'Task ${dto.id} was not found on Supabase table "$tableName".',
      );
    }

    await _throwMappedError(response, entityId: dto.id);
  }

  @override
  Future<void> deleteTask(
    String id, {
    int? expectedRevision,
    String? idempotencyKey,
  }) async {
    final queryParams = <String, String>{
      'id': 'eq.$id',
      if (expectedRevision != null) 'revision': 'eq.$expectedRevision',
    };
    final uri = _buildRestUri(tableName, queryParams);

    logger?.debug(
      'Supabase DELETE $uri (expectedRevision: $expectedRevision, idempotencyKey: $idempotencyKey)',
    );

    final response = await _sendRequest(
      (headers) => _client.delete(uri, headers: headers),
      prefer: expectedRevision != null ? 'return=representation' : null,
      idempotencyKey: idempotencyKey,
      expectedRevision: expectedRevision,
      isWrite: true,
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (expectedRevision != null && response.body.trim().isNotEmpty) {
        final deletedRows = _parseRowList(response);
        if (deletedRows.isEmpty) {
          final existing = await _tryFetchCurrentRow(id);
          if (existing != null) {
            throw ConflictFailure(
              'Cannot delete task $id: server revision (${existing.revision}) '
              'differs from expected ($expectedRevision).',
              entityId: id,
              serverVersion: existing.revision,
              remoteData: existing.toJson(),
            );
          }
        }
      }
      return;
    }

    if (response.statusCode == 404) {
      logger?.info(
        'SupabaseSyncAdapter: DELETE $uri returned 404; treating as idempotently deleted.',
      );
      return;
    }

    await _throwMappedError(response, entityId: id);
  }

  @override
  Future<TaskDto> getTask(String id) async {
    final uri = _buildRestUri(tableName, <String, String>{
      'id': 'eq.$id',
      'limit': '1',
    });

    final response = await _sendRequest(
      (headers) => _client.get(uri, headers: headers),
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return _parseSingleRowResponse(response, entityId: id);
    }

    await _throwMappedError(response, entityId: id);
  }

  @override
  Future<List<TaskDto>> fetchTasks({DateTime? since}) async {
    final queryParams = <String, String>{
      'order': 'updated_at.asc',
      if (since != null) 'updated_at': 'gt.${since.toUtc().toIso8601String()}',
    };
    final uri = _buildRestUri(tableName, queryParams);

    final response = await _sendRequest(
      (headers) => _client.get(uri, headers: headers),
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return _parseRowList(response);
    }

    await _throwMappedError(response);
  }

  @override
  Future<DeltaSyncPage> fetchDelta({
    required String collection,
    String? cursor,
    int limit = 50,
  }) async {
    final targetTable = _resolveTable(collection);
    final queryParams = <String, String>{
      'order': 'updated_at.asc',
      'limit': (limit + 1).toString(),
      if (cursor != null && cursor.isNotEmpty) 'updated_at': 'gt.$cursor',
    };
    final uri = _buildRestUri(targetTable, queryParams);

    final response = await _sendRequest(
      (headers) => _client.get(uri, headers: headers),
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      final rows = _parseRowList(response);
      final hasMore = rows.length > limit;
      final pageItems = hasMore ? rows.sublist(0, limit) : rows;
      final nextCursor = pageItems.isNotEmpty
          ? pageItems.last.updatedAt.toUtc().toIso8601String()
          : cursor;

      return DeltaSyncPage(
        collection: collection,
        items: pageItems,
        nextCursor: nextCursor,
        hasMore: hasMore,
        serverTimestamp: DateTime.now().toUtc(),
      );
    }

    await _throwMappedError(response);
  }

  @override
  Future<BatchSyncResponse> syncBatch(BatchSyncRequest request) async {
    if (request.operations.isEmpty) {
      return BatchSyncResponse(
        batchId: request.batchId,
        results: const <BatchItemResult>[],
        processedAt: DateTime.now().toUtc(),
      );
    }

    final resultsByOpId = <String, BatchItemResult>{};

    final creates = <BatchOperationItem>[];
    final updates = <BatchOperationItem>[];
    final unversionedDeletes = <BatchOperationItem>[];
    final versionedDeletes = <BatchOperationItem>[];

    for (final op in request.operations) {
      switch (op.operationType) {
        case SyncOperationType.create:
          creates.add(op);
        case SyncOperationType.update:
          updates.add(op);
        case SyncOperationType.delete:
          if (op.revision != null) {
            versionedDeletes.add(op);
          } else {
            unversionedDeletes.add(op);
          }
      }
    }

    // 1. Bulk upsert creates in a single PostgREST POST request.
    if (creates.isNotEmpty) {
      await _processBulkCreates(
        creates,
        batchId: request.batchId,
        resultsByOpId: resultsByOpId,
      );
    }

    // 2. Process updates individually with conditional revision checks so
    //    conflicts are isolated to the affected items.
    for (final op in updates) {
      try {
        final dto = TaskDto.fromJson(op.payload);
        final ack = await updateTask(dto, idempotencyKey: op.idempotencyKey);
        resultsByOpId[op.id] = BatchItemResult(
          operationId: op.id,
          entityId: op.entityId,
          isSuccess: true,
          serverRevision: ack.revision,
          data: ack.toJson(),
        );
      } on ConflictFailure catch (e) {
        resultsByOpId[op.id] = BatchItemResult(
          operationId: op.id,
          entityId: op.entityId,
          isSuccess: false,
          isConflict: true,
          serverRevision: e.serverVersion,
          conflictData: e.remoteData,
          error: e.message,
        );
      } on AppFailure catch (e) {
        resultsByOpId[op.id] = BatchItemResult(
          operationId: op.id,
          entityId: op.entityId,
          isSuccess: false,
          error: e.message,
        );
      }
    }

    // 3. Bulk delete unversioned deletions in a single PostgREST DELETE request.
    if (unversionedDeletes.isNotEmpty) {
      await _processBulkDeletes(
        unversionedDeletes,
        batchId: request.batchId,
        resultsByOpId: resultsByOpId,
      );
    }

    // 4. Process version-checked deletions individually for conflict isolation.
    for (final op in versionedDeletes) {
      try {
        await deleteTask(
          op.entityId,
          expectedRevision: op.revision,
          idempotencyKey: op.idempotencyKey,
        );
        resultsByOpId[op.id] = BatchItemResult(
          operationId: op.id,
          entityId: op.entityId,
          isSuccess: true,
        );
      } on ConflictFailure catch (e) {
        resultsByOpId[op.id] = BatchItemResult(
          operationId: op.id,
          entityId: op.entityId,
          isSuccess: false,
          isConflict: true,
          serverRevision: e.serverVersion,
          conflictData: e.remoteData,
          error: e.message,
        );
      } on AppFailure catch (e) {
        resultsByOpId[op.id] = BatchItemResult(
          operationId: op.id,
          entityId: op.entityId,
          isSuccess: false,
          error: e.message,
        );
      }
    }

    final orderedResults = request.operations
        .map(
          (op) =>
              resultsByOpId[op.id] ??
              BatchItemResult(
                operationId: op.id,
                entityId: op.entityId,
                isSuccess: false,
                error: 'Operation result missing from batch response.',
              ),
        )
        .toList();

    return BatchSyncResponse(
      batchId: request.batchId,
      results: orderedResults,
      processedAt: DateTime.now().toUtc(),
    );
  }

  Future<void> _processBulkCreates(
    List<BatchOperationItem> creates, {
    required String batchId,
    required Map<String, BatchItemResult> resultsByOpId,
  }) async {
    final uri = _buildRestUri(tableName);
    final payloadList = creates
        .map(
          (op) => TaskDto.fromJson(op.payload).copyWith(revision: 1).toJson(),
        )
        .toList();

    try {
      final response = await _sendRequest(
        (headers) =>
            _client.post(uri, headers: headers, body: jsonEncode(payloadList)),
        prefer: 'resolution=merge-duplicates,return=representation',
        idempotencyKey: batchId,
        isWrite: true,
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final rows = _parseRowList(response);
        final rowsById = <String, TaskDto>{for (final row in rows) row.id: row};
        for (final op in creates) {
          final ack = rowsById[op.entityId];
          resultsByOpId[op.id] = BatchItemResult(
            operationId: op.id,
            entityId: op.entityId,
            isSuccess: true,
            serverRevision: ack?.revision ?? 1,
            data: ack?.toJson(),
          );
        }
        return;
      }

      await _throwMappedError(response);
    } on AppFailure catch (e) {
      for (final op in creates) {
        resultsByOpId[op.id] = BatchItemResult(
          operationId: op.id,
          entityId: op.entityId,
          isSuccess: false,
          error: e.message,
        );
      }
    }
  }

  Future<void> _processBulkDeletes(
    List<BatchOperationItem> deletes, {
    required String batchId,
    required Map<String, BatchItemResult> resultsByOpId,
  }) async {
    final idList = deletes.map((op) => op.entityId).join(',');
    final uri = _buildRestUri(tableName, <String, String>{
      'id': 'in.($idList)',
    });

    try {
      final response = await _sendRequest(
        (headers) => _client.delete(uri, headers: headers),
        idempotencyKey: batchId,
        isWrite: true,
      );

      if ((response.statusCode >= 200 && response.statusCode < 300) ||
          response.statusCode == 404) {
        for (final op in deletes) {
          resultsByOpId[op.id] = BatchItemResult(
            operationId: op.id,
            entityId: op.entityId,
            isSuccess: true,
          );
        }
        return;
      }

      await _throwMappedError(response);
    } on AppFailure catch (e) {
      for (final op in deletes) {
        resultsByOpId[op.id] = BatchItemResult(
          operationId: op.id,
          entityId: op.entityId,
          isSuccess: false,
          error: e.message,
        );
      }
    }
  }

  Future<http.Response> _sendRequest(
    Future<http.Response> Function(Map<String, String> headers) action, {
    String? prefer,
    String? idempotencyKey,
    int? expectedRevision,
    bool isWrite = false,
  }) async {
    try {
      var headers = await _buildHeaders(
        prefer: prefer,
        idempotencyKey: idempotencyKey,
        expectedRevision: expectedRevision,
        isWrite: isWrite,
      );
      var response = await action(headers).timeout(timeout);
      if (response.statusCode == 401 && tokenManager != null) {
        logger?.info(
          'SupabaseSyncAdapter: Received 401; attempting token refresh...',
        );
        await tokenManager!.refreshToken();
        headers = await _buildHeaders(
          prefer: prefer,
          idempotencyKey: idempotencyKey,
          expectedRevision: expectedRevision,
          isWrite: isWrite,
        );
        response = await action(headers).timeout(timeout);
      }
      return response;
    } on TimeoutException {
      throw NetworkFailure(
        'Request to Supabase PostgREST API timed out after ${timeout.inSeconds}s.',
        isRetryable: true,
      );
    } on http.ClientException catch (e) {
      throw NetworkFailure(
        'Supabase HTTP transport error: ${e.message}',
        isRetryable: true,
      );
    } on AppFailure {
      rethrow;
    } catch (e) {
      throw NetworkFailure(
        'Unexpected Supabase transport failure: $e',
        isRetryable: true,
      );
    }
  }

  List<TaskDto> _parseRowList(http.Response response) {
    try {
      final dynamic decoded = jsonDecode(response.body);
      if (decoded is List<dynamic>) {
        return decoded
            .map((dynamic row) => TaskDto.fromJson(row as Map<String, dynamic>))
            .toList();
      }
      if (decoded is Map<String, dynamic>) {
        return <TaskDto>[TaskDto.fromJson(decoded)];
      }
      return const <TaskDto>[];
    } catch (e) {
      throw NetworkFailure(
        'Failed to parse Supabase PostgREST response: $e',
        statusCode: response.statusCode,
        isRetryable: false,
      );
    }
  }

  TaskDto _parseSingleRowResponse(
    http.Response response, {
    required String entityId,
  }) {
    final rows = _parseRowList(response);
    if (rows.isEmpty) {
      throw NotFoundFailure(
        'Task $entityId was not found on Supabase table "$tableName".',
      );
    }
    return rows.first;
  }

  Future<TaskDto?> _tryFetchCurrentRow(String entityId) async {
    try {
      final uri = _buildRestUri(tableName, <String, String>{
        'id': 'eq.$entityId',
        'limit': '1',
      });
      final response = await _sendRequest(
        (headers) => _client.get(uri, headers: headers),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final rows = _parseRowList(response);
        return rows.isNotEmpty ? rows.first : null;
      }
    } catch (_) {
      // Best-effort lookup to enrich ConflictFailure with latest server state.
    }
    return null;
  }

  Future<Never> _throwMappedError(
    http.Response response, {
    String? entityId,
  }) async {
    final statusCode = response.statusCode;
    Map<String, dynamic>? decodedBody;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        decodedBody = decoded;
      }
    } catch (_) {
      // Non-JSON error body
    }

    final message =
        decodedBody?['message'] as String? ??
        decodedBody?['details'] as String? ??
        decodedBody?['error'] as String? ??
        'Supabase HTTP $statusCode ${response.reasonPhrase ?? ''}'.trim();

    if (statusCode == 409 || statusCode == 412) {
      var serverVersion =
          decodedBody?['revision'] as int? ??
          decodedBody?['version'] as int? ??
          decodedBody?['server_revision'] as int?;
      Map<String, dynamic>? remoteData =
          decodedBody?['current_state'] as Map<String, dynamic>? ??
          decodedBody?['data'] as Map<String, dynamic>?;

      if (remoteData == null &&
          decodedBody != null &&
          decodedBody.containsKey('title')) {
        remoteData = decodedBody;
      }

      if (remoteData == null && entityId != null) {
        final existing = await _tryFetchCurrentRow(entityId);
        if (existing != null) {
          remoteData = existing.toJson();
          serverVersion ??= existing.revision;
        }
      }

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
        'Supabase validation error ($statusCode): $message',
      );
    }

    if (statusCode == 401 || statusCode == 403) {
      throw NetworkFailure(
        'Supabase authentication/authorization error ($statusCode): $message',
        statusCode: statusCode,
        isRetryable: false,
      );
    }

    final isRetryable =
        statusCode == 429 || (statusCode >= 500 && statusCode < 600);
    throw NetworkFailure(
      'Supabase server error ($statusCode): $message',
      statusCode: statusCode,
      isRetryable: isRetryable,
    );
  }
}
