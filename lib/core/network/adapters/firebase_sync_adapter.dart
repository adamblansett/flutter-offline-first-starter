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

/// Cloud Firestore REST API v1 implementation of [RemoteApiClient].
///
/// Communicates directly with Firestore's REST v1 endpoints using the project's
/// lightweight `package:http` transport—requiring zero native Firebase SDK
/// plugins and remaining 100% testable in headless Linux CI environments.
///
/// Key capabilities:
/// - Typed Firestore document encoding/decoding (`stringValue`, `booleanValue`,
///   `integerValue`, `timestampValue`, `nullValue`).
/// - Optimistic concurrency control using `If-Match` / `revision` checks with
///   HTTP `409`/`412` mapping into [ConflictFailure] containing server state.
/// - Cursor-based delta synchronization via Firestore `runQuery` on
///   `updated_at` with `limit + 1` lookahead pagination.
/// - Atomic batch commits via Firestore `:commit` with conflict isolation
///   fallback so partial conflicts surface as per-item [BatchItemResult]s.
/// - Firebase Auth Bearer tokens (`authTokenProvider` / [OAuth2TokenManager])
///   and optional `x-goog-api-key` headers.
/// - Strict HTTPS enforcement with local emulator exemptions (`localhost`,
///   `127.0.0.1`, `10.0.2.2`, `10.0.3.2`).
class FirebaseSyncAdapter implements RemoteApiClient {
  /// Creates a [FirebaseSyncAdapter] targeting the given Firebase [projectId].
  ///
  /// For local development with the Firebase Emulator Suite, pass
  /// `baseUrl: 'http://localhost:8080/v1'` (or `http://10.0.2.2:8080/v1` on
  /// Android emulators).
  FirebaseSyncAdapter({
    required this.projectId,
    this.databaseId = '(default)',
    this.collectionPath = 'tasks',
    this.baseUrl = defaultBaseUrl,
    this.apiKey,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
    this.logger,
    this.authTokenProvider,
    this.tokenManager,
  }) : _client = client ?? http.Client() {
    if (projectId.trim().isEmpty) {
      throw ArgumentError.value(
        projectId,
        'projectId',
        'Firebase projectId must not be empty.',
      );
    }
    if (collectionPath.trim().isEmpty) {
      throw ArgumentError.value(
        collectionPath,
        'collectionPath',
        'Firestore collectionPath must not be empty.',
      );
    }
    _validateBaseUrl(baseUrl);
  }

  /// Default production base URL for Cloud Firestore REST API v1.
  static const String defaultBaseUrl = 'https://firestore.googleapis.com/v1';

  /// Firebase / Google Cloud project identifier.
  final String projectId;

  /// Firestore database identifier (defaults to `'(default)'`).
  final String databaseId;

  /// Default Firestore collection name for task documents.
  final String collectionPath;

  /// Base URL for Firestore REST API v1 (HTTPS required for remote hosts).
  final String baseUrl;

  /// Optional Firebase Web API key transmitted via the `x-goog-api-key` header.
  final String? apiKey;

  /// Request timeout applied to each HTTP round-trip.
  final Duration timeout;

  /// Optional privacy-safe logger.
  final AppLogger? logger;

  /// Optional callback supplying a Firebase Auth ID token for Bearer auth.
  final Future<String?> Function()? authTokenProvider;

  /// Optional OAuth2 / Firebase token manager supporting automatic 401 refresh.
  final OAuth2TokenManager? tokenManager;

  final http.Client _client;

  String get _documentsBasePath =>
      'projects/$projectId/databases/$databaseId/documents';

  String _documentName(String id, {String? collection}) {
    final target = collection ?? collectionPath;
    return '$_documentsBasePath/$target/$id';
  }

  String _resolveCollection(String collection) {
    if (collection.isEmpty || collection == 'task') {
      return collectionPath;
    }
    return collection;
  }

  /// Security invariant: enforces HTTPS unless targeting a local emulator host.
  static void _validateBaseUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      throw ArgumentError('Invalid Firestore base URL: $url');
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

  /// Encodes a [TaskDto] into a Cloud Firestore REST API v1 document body.
  static Map<String, dynamic> encodeDocument(
    TaskDto dto, {
    int? revision,
    String? idempotencyKey,
  }) {
    final effectiveRevision = revision ?? dto.revision;
    final fields = <String, dynamic>{
      'id': <String, dynamic>{'stringValue': dto.id},
      'title': <String, dynamic>{'stringValue': dto.title},
      'description': dto.description != null
          ? <String, dynamic>{'stringValue': dto.description}
          : <String, dynamic>{'nullValue': null},
      'is_completed': <String, dynamic>{'booleanValue': dto.isCompleted},
      'created_at': <String, dynamic>{
        'timestampValue': dto.createdAt.toUtc().toIso8601String(),
      },
      'updated_at': <String, dynamic>{
        'timestampValue': dto.updatedAt.toUtc().toIso8601String(),
      },
      'is_deleted': <String, dynamic>{'booleanValue': dto.isDeleted},
      'revision': <String, dynamic>{
        'integerValue': effectiveRevision.toString(),
      },
    };

    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      fields['idempotency_key'] = <String, dynamic>{
        'stringValue': idempotencyKey,
      };
    }

    return <String, dynamic>{'fields': fields};
  }

  /// Decodes a Cloud Firestore REST API v1 document JSON map into a [TaskDto].
  ///
  /// Throws [FormatException] if required fields (`id`, `title`, timestamps)
  /// are missing or malformed.
  static TaskDto decodeDocument(Map<String, dynamic> document) {
    final fields =
        document['fields'] as Map<String, dynamic>? ??
        const <String, dynamic>{};

    final rawName = document['name'] as String?;
    final idFromName = rawName != null && rawName.contains('/')
        ? rawName.split('/').last
        : null;
    final id = _readString(fields['id']) ?? idFromName;
    if (id == null || id.trim().isEmpty) {
      throw const FormatException(
        'Missing or invalid document "id" in Firestore payload.',
      );
    }

    final title = _readString(fields['title']);
    if (title == null) {
      throw const FormatException(
        'Missing or invalid "title" field in Firestore payload.',
      );
    }

    final description = _readString(fields['description']);
    final isCompleted = _readBool(fields['is_completed']) ?? false;
    final isDeleted = _readBool(fields['is_deleted']) ?? false;
    final revision = _readInt(fields['revision']) ?? 1;

    final createdAt =
        _readDateTime(fields['created_at']) ??
        _parseOptionalTimestamp(document['createTime']) ??
        _parseOptionalTimestamp(document['updateTime']);
    if (createdAt == null) {
      throw const FormatException(
        'Missing or invalid "created_at" timestamp in Firestore payload.',
      );
    }

    final updatedAt =
        _readDateTime(fields['updated_at']) ??
        _parseOptionalTimestamp(document['updateTime']) ??
        createdAt;

    return TaskDto(
      id: id,
      title: title,
      description: description,
      isCompleted: isCompleted,
      createdAt: createdAt,
      updatedAt: updatedAt,
      isDeleted: isDeleted,
      revision: revision,
    );
  }

  static String? _readString(dynamic value) {
    if (value is! Map<String, dynamic>) return null;
    if (value.containsKey('nullValue')) return null;
    final raw = value['stringValue'];
    return raw is String ? raw : null;
  }

  static bool? _readBool(dynamic value) {
    if (value is! Map<String, dynamic>) return null;
    final raw = value['booleanValue'];
    return raw is bool ? raw : null;
  }

  static int? _readInt(dynamic value) {
    if (value is! Map<String, dynamic>) return null;
    final raw = value['integerValue'];
    if (raw is int) return raw;
    if (raw is String) return int.tryParse(raw);
    final dbl = value['doubleValue'];
    if (dbl is num) return dbl.toInt();
    return null;
  }

  static DateTime? _readDateTime(dynamic value) {
    if (value is! Map<String, dynamic>) return null;
    final raw = value['timestampValue'] ?? value['stringValue'];
    if (raw is String) {
      return DateTime.tryParse(raw)?.toUtc();
    }
    final intVal = _readInt(value);
    if (intVal != null) {
      return DateTime.fromMillisecondsSinceEpoch(intVal, isUtc: true);
    }
    return null;
  }

  static DateTime? _parseOptionalTimestamp(dynamic raw) {
    if (raw is String) {
      return DateTime.tryParse(raw)?.toUtc();
    }
    return null;
  }

  Uri _buildUri(String path, [Map<String, dynamic>? queryParams]) {
    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$cleanBase$cleanPath');
    if (queryParams != null && queryParams.isNotEmpty) {
      return uri.replace(queryParameters: queryParams);
    }
    return uri;
  }

  Future<Map<String, String>> _buildHeaders({
    String? idempotencyKey,
    int? expectedRevision,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json; charset=UTF-8',
      'Accept': 'application/json',
    };

    if (apiKey != null && apiKey!.isNotEmpty) {
      headers['x-goog-api-key'] = apiKey!;
    }

    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      headers['Idempotency-Key'] = idempotencyKey;
    }

    if (expectedRevision != null) {
      headers['If-Match'] = '"$expectedRevision"';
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

  @override
  Future<TaskDto> createTask(TaskDto dto, {String? idempotencyKey}) async {
    final uri = _buildUri(
      '/$_documentsBasePath/$collectionPath',
      <String, String>{'documentId': dto.id},
    );
    final body = jsonEncode(
      encodeDocument(dto, revision: 1, idempotencyKey: idempotencyKey),
    );

    logger?.debug('Firestore POST $uri (idempotencyKey: $idempotencyKey)');

    final response = await _sendRequest(
      (headers) => _client.post(uri, headers: headers, body: body),
      idempotencyKey: idempotencyKey,
    );

    return _handleDocumentResponse(response, entityId: dto.id);
  }

  @override
  Future<TaskDto> updateTask(TaskDto dto, {String? idempotencyKey}) async {
    final nextRevision = dto.revision + 1;
    final fieldPaths = <String>[
      'id',
      'title',
      'description',
      'is_completed',
      'created_at',
      'updated_at',
      'is_deleted',
      'revision',
      if (idempotencyKey != null && idempotencyKey.isNotEmpty)
        'idempotency_key',
    ];

    final uri = _buildUri('/${_documentName(dto.id)}', <String, dynamic>{
      'currentDocument.exists': 'true',
      'updateMask.fieldPaths': fieldPaths,
    });
    final body = jsonEncode(
      encodeDocument(
        dto,
        revision: nextRevision,
        idempotencyKey: idempotencyKey,
      ),
    );

    logger?.debug(
      'Firestore PATCH $uri (expectedRevision: ${dto.revision}, idempotencyKey: $idempotencyKey)',
    );

    final response = await _sendRequest(
      (headers) => _client.patch(uri, headers: headers, body: body),
      idempotencyKey: idempotencyKey,
      expectedRevision: dto.revision,
    );

    return _handleDocumentResponse(response, entityId: dto.id);
  }

  @override
  Future<void> deleteTask(
    String id, {
    int? expectedRevision,
    String? idempotencyKey,
  }) async {
    final uri = _buildUri('/${_documentName(id)}');

    logger?.debug(
      'Firestore DELETE $uri (expectedRevision: $expectedRevision, idempotencyKey: $idempotencyKey)',
    );

    final response = await _sendRequest(
      (headers) => _client.delete(uri, headers: headers),
      idempotencyKey: idempotencyKey,
      expectedRevision: expectedRevision,
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return;
    }

    if (response.statusCode == 404) {
      logger?.info(
        'FirebaseSyncAdapter: DELETE $uri returned 404; treating as idempotently deleted.',
      );
      return;
    }

    await _throwMappedError(response, entityId: id);
  }

  @override
  Future<TaskDto> getTask(String id) async {
    final uri = _buildUri('/${_documentName(id)}');

    final response = await _sendRequest(
      (headers) => _client.get(uri, headers: headers),
    );

    return _handleDocumentResponse(response, entityId: id);
  }

  @override
  Future<List<TaskDto>> fetchTasks({DateTime? since}) async {
    if (since != null) {
      final page = await fetchDelta(
        collection: collectionPath,
        cursor: since.toUtc().toIso8601String(),
        limit: 500,
      );
      return page.items;
    }

    final uri = _buildUri('/$_documentsBasePath/$collectionPath');
    final response = await _sendRequest(
      (headers) => _client.get(uri, headers: headers),
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      try {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final rawDocs = decoded['documents'] as List<dynamic>? ?? const [];
        return rawDocs
            .map((dynamic d) => decodeDocument(d as Map<String, dynamic>))
            .toList();
      } catch (e) {
        throw NetworkFailure(
          'Failed to parse Firestore documents response: $e',
          statusCode: response.statusCode,
          isRetryable: false,
        );
      }
    }

    await _throwMappedError(response);
  }

  @override
  Future<DeltaSyncPage> fetchDelta({
    required String collection,
    String? cursor,
    int limit = 50,
  }) async {
    final targetCollection = _resolveCollection(collection);
    final uri = _buildUri('/$_documentsBasePath:runQuery');

    final structuredQuery = <String, dynamic>{
      'from': <Map<String, dynamic>>[
        <String, dynamic>{'collectionId': targetCollection},
      ],
      'orderBy': <Map<String, dynamic>>[
        <String, dynamic>{
          'field': <String, dynamic>{'fieldPath': 'updated_at'},
          'direction': 'ASCENDING',
        },
      ],
      'limit': limit + 1,
    };

    if (cursor != null && cursor.isNotEmpty) {
      structuredQuery['where'] = <String, dynamic>{
        'fieldFilter': <String, dynamic>{
          'field': <String, dynamic>{'fieldPath': 'updated_at'},
          'op': 'GREATER_THAN',
          'value': <String, dynamic>{'timestampValue': cursor},
        },
      };
    }

    final body = jsonEncode(<String, dynamic>{
      'structuredQuery': structuredQuery,
    });

    final response = await _sendRequest(
      (headers) => _client.post(uri, headers: headers, body: body),
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      try {
        final decoded = jsonDecode(response.body);
        final rows = decoded is List<dynamic> ? decoded : const <dynamic>[];
        final items = <TaskDto>[];
        DateTime? readTime;

        for (final dynamic row in rows) {
          if (row is! Map<String, dynamic>) continue;
          readTime ??= _parseOptionalTimestamp(row['readTime']);
          final doc = row['document'];
          if (doc is Map<String, dynamic>) {
            items.add(decodeDocument(doc));
          }
        }

        final hasMore = items.length > limit;
        final pageItems = hasMore ? items.sublist(0, limit) : items;
        final nextCursor = pageItems.isNotEmpty
            ? pageItems.last.updatedAt.toUtc().toIso8601String()
            : cursor;

        return DeltaSyncPage(
          collection: collection,
          items: pageItems,
          nextCursor: nextCursor,
          hasMore: hasMore,
          serverTimestamp: readTime ?? DateTime.now().toUtc(),
        );
      } catch (e) {
        throw NetworkFailure(
          'Failed to parse Firestore runQuery response: $e',
          statusCode: response.statusCode,
          isRetryable: false,
        );
      }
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

    final uri = _buildUri('/$_documentsBasePath:commit');
    final writes = <Map<String, dynamic>>[];
    final expectedRevisions = <int?>[];

    for (final op in request.operations) {
      final docName = _documentName(op.entityId);
      switch (op.operationType) {
        case SyncOperationType.create:
          final dto = TaskDto.fromJson(op.payload);
          final encoded = encodeDocument(
            dto,
            revision: 1,
            idempotencyKey: op.idempotencyKey,
          );
          writes.add(<String, dynamic>{
            'update': <String, dynamic>{
              'name': docName,
              'fields': encoded['fields'],
            },
            'currentDocument': <String, dynamic>{'exists': false},
          });
          expectedRevisions.add(1);

        case SyncOperationType.update:
          final dto = TaskDto.fromJson(op.payload);
          final nextRev = (op.revision ?? dto.revision) + 1;
          final encoded = encodeDocument(
            dto,
            revision: nextRev,
            idempotencyKey: op.idempotencyKey,
          );
          writes.add(<String, dynamic>{
            'update': <String, dynamic>{
              'name': docName,
              'fields': encoded['fields'],
            },
            'currentDocument': <String, dynamic>{'exists': true},
          });
          expectedRevisions.add(nextRev);

        case SyncOperationType.delete:
          writes.add(<String, dynamic>{'delete': docName});
          expectedRevisions.add(null);
      }
    }

    final body = jsonEncode(<String, dynamic>{'writes': writes});

    logger?.debug(
      'Firestore POST $uri (batchId: ${request.batchId}, writes: ${writes.length})',
    );

    final response = await _sendRequest(
      (headers) => _client.post(uri, headers: headers, body: body),
      idempotencyKey: request.batchId,
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      try {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final commitTime = _parseOptionalTimestamp(decoded['commitTime']);
        final results = <BatchItemResult>[];

        for (var i = 0; i < request.operations.length; i++) {
          final op = request.operations[i];
          results.add(
            BatchItemResult(
              operationId: op.id,
              entityId: op.entityId,
              isSuccess: true,
              serverRevision: expectedRevisions[i],
            ),
          );
        }

        return BatchSyncResponse(
          batchId: request.batchId,
          results: results,
          processedAt: commitTime ?? DateTime.now().toUtc(),
        );
      } catch (e) {
        throw NetworkFailure(
          'Failed to parse Firestore commit response: $e',
          statusCode: response.statusCode,
          isRetryable: false,
        );
      }
    }

    // Firestore :commit is atomic: if a precondition/conflict aborts the commit,
    // isolate per-operation outcomes so non-conflicting operations can still sync.
    if (response.statusCode == 409 || response.statusCode == 412) {
      return _executeOperationsIndividually(request);
    }

    await _throwMappedError(response);
  }

  Future<BatchSyncResponse> _executeOperationsIndividually(
    BatchSyncRequest request,
  ) async {
    final results = <BatchItemResult>[];

    for (final op in request.operations) {
      try {
        switch (op.operationType) {
          case SyncOperationType.create:
            final dto = TaskDto.fromJson(op.payload);
            final ack = await createTask(
              dto,
              idempotencyKey: op.idempotencyKey,
            );
            results.add(
              BatchItemResult(
                operationId: op.id,
                entityId: op.entityId,
                isSuccess: true,
                serverRevision: ack.revision,
                data: ack.toJson(),
              ),
            );
          case SyncOperationType.update:
            final dto = TaskDto.fromJson(op.payload);
            final ack = await updateTask(
              dto,
              idempotencyKey: op.idempotencyKey,
            );
            results.add(
              BatchItemResult(
                operationId: op.id,
                entityId: op.entityId,
                isSuccess: true,
                serverRevision: ack.revision,
                data: ack.toJson(),
              ),
            );
          case SyncOperationType.delete:
            await deleteTask(
              op.entityId,
              expectedRevision: op.revision,
              idempotencyKey: op.idempotencyKey,
            );
            results.add(
              BatchItemResult(
                operationId: op.id,
                entityId: op.entityId,
                isSuccess: true,
              ),
            );
        }
      } on ConflictFailure catch (e) {
        results.add(
          BatchItemResult(
            operationId: op.id,
            entityId: op.entityId,
            isSuccess: false,
            isConflict: true,
            serverRevision: e.serverVersion,
            conflictData: e.remoteData,
            error: e.message,
          ),
        );
      } on AppFailure catch (e) {
        results.add(
          BatchItemResult(
            operationId: op.id,
            entityId: op.entityId,
            isSuccess: false,
            error: e.message,
          ),
        );
      }
    }

    return BatchSyncResponse(
      batchId: request.batchId,
      results: results,
      processedAt: DateTime.now().toUtc(),
    );
  }

  Future<http.Response> _sendRequest(
    Future<http.Response> Function(Map<String, String> headers) action, {
    String? idempotencyKey,
    int? expectedRevision,
  }) async {
    try {
      var headers = await _buildHeaders(
        idempotencyKey: idempotencyKey,
        expectedRevision: expectedRevision,
      );
      var response = await action(headers).timeout(timeout);
      if (response.statusCode == 401 && tokenManager != null) {
        logger?.info(
          'FirebaseSyncAdapter: Received 401; attempting token refresh...',
        );
        await tokenManager!.refreshToken();
        headers = await _buildHeaders(
          idempotencyKey: idempotencyKey,
          expectedRevision: expectedRevision,
        );
        response = await action(headers).timeout(timeout);
      }
      return response;
    } on TimeoutException {
      throw NetworkFailure(
        'Request to Firestore API timed out after ${timeout.inSeconds}s.',
        isRetryable: true,
      );
    } on http.ClientException catch (e) {
      throw NetworkFailure(
        'Firestore HTTP transport error: ${e.message}',
        isRetryable: true,
      );
    } on AppFailure {
      rethrow;
    } catch (e) {
      throw NetworkFailure(
        'Unexpected Firestore transport failure: $e',
        isRetryable: true,
      );
    }
  }

  Future<TaskDto> _handleDocumentResponse(
    http.Response response, {
    required String entityId,
  }) async {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      try {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        return decodeDocument(decoded);
      } catch (e) {
        throw NetworkFailure(
          'Failed to parse Firestore document response: $e',
          statusCode: response.statusCode,
          isRetryable: false,
        );
      }
    }

    await _throwMappedError(response, entityId: entityId);
  }

  Future<TaskDto?> _tryFetchCurrentDocument(String entityId) async {
    try {
      final uri = _buildUri('/${_documentName(entityId)}');
      final response = await _sendRequest(
        (headers) => _client.get(uri, headers: headers),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        return decodeDocument(decoded);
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

    final errorObj = decodedBody?['error'] is Map<String, dynamic>
        ? decodedBody!['error'] as Map<String, dynamic>
        : decodedBody;

    final message =
        errorObj?['message'] as String? ??
        decodedBody?['message'] as String? ??
        'Firestore HTTP $statusCode ${response.reasonPhrase ?? ''}'.trim();

    if (statusCode == 409 || statusCode == 412) {
      var serverVersion =
          decodedBody?['revision'] as int? ??
          decodedBody?['version'] as int? ??
          errorObj?['revision'] as int?;
      Map<String, dynamic>? remoteData =
          decodedBody?['current_state'] as Map<String, dynamic>? ??
          decodedBody?['data'] as Map<String, dynamic>?;

      if (remoteData == null &&
          decodedBody?['document'] is Map<String, dynamic>) {
        try {
          final parsed = decodeDocument(
            decodedBody!['document'] as Map<String, dynamic>,
          );
          remoteData = parsed.toJson();
          serverVersion ??= parsed.revision;
        } catch (_) {
          // Fall through to best-effort GET
        }
      }

      if (remoteData == null && entityId != null) {
        final fetched = await _tryFetchCurrentDocument(entityId);
        if (fetched != null) {
          remoteData = fetched.toJson();
          serverVersion ??= fetched.revision;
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
        'Firestore validation error ($statusCode): $message',
      );
    }

    if (statusCode == 401 || statusCode == 403) {
      throw NetworkFailure(
        'Firestore authentication/authorization error ($statusCode): $message',
        statusCode: statusCode,
        isRetryable: false,
      );
    }

    final isRetryable =
        statusCode == 429 || (statusCode >= 500 && statusCode < 600);
    throw NetworkFailure(
      'Firestore server error ($statusCode): $message',
      statusCode: statusCode,
      isRetryable: isRetryable,
    );
  }
}
