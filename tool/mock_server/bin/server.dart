import 'dart:convert';
import 'dart:io';

/// In-memory task representation on the mock server.
class MockTask {
  MockTask({
    required this.id,
    required this.title,
    this.description,
    this.isCompleted = false,
    required this.createdAt,
    required this.updatedAt,
    this.isDeleted = false,
    required this.revision,
  });

  final String id;
  String title;
  String? description;
  bool isCompleted;
  final DateTime createdAt;
  DateTime updatedAt;
  bool isDeleted;
  int revision;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'description': description,
    'is_completed': isCompleted,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
    'is_deleted': isDeleted,
    'revision': revision,
  };
}

final Map<String, MockTask> _storage = {};

void main(List<String> args) async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '8080') ?? 8080;
  final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
  stdout.writeln('====================================================');
  stdout.writeln('🚀 Offline-First Mock API Server listening on :$port');
  stdout.writeln('   Endpoints: /tasks, /sync/batch, /sync/changes');
  stdout.writeln('====================================================');

  await for (final request in server) {
    try {
      await _handleRequest(request);
    } catch (e, st) {
      stderr.writeln(
        'Error handling ${request.method} ${request.uri.path}: $e\n$st',
      );
      request.response
        ..statusCode = HttpStatus.internalServerError
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': e.toString()}));
      await request.response.close();
    }
  }
}

Future<void> _handleRequest(HttpRequest request) async {
  // CORS & headers
  request.response.headers.add('Access-Control-Allow-Origin', '*');
  request.response.headers.add(
    'Access-Control-Allow-Methods',
    'GET, POST, PUT, DELETE, OPTIONS',
  );
  request.response.headers.add('Access-Control-Allow-Headers', '*');
  request.response.headers.contentType = ContentType.json;

  if (request.method == 'OPTIONS') {
    request.response.statusCode = HttpStatus.noContent;
    await request.response.close();
    return;
  }

  // Artificial latency simulation
  final latencyHeader = request.headers.value('x-latency-ms');
  if (latencyHeader != null) {
    final ms = int.tryParse(latencyHeader) ?? 0;
    if (ms > 0) await Future<void>.delayed(Duration(milliseconds: ms));
  }

  // Simulated 500 error injection
  if (request.headers.value('x-simulate-500') == 'true') {
    request.response
      ..statusCode = HttpStatus.internalServerError
      ..write(jsonEncode({'error': 'Simulated 500 Internal Server Error'}));
    await request.response.close();
    return;
  }

  final path = request.uri.path;
  final method = request.method;

  if (path == '/health') {
    request.response
      ..statusCode = HttpStatus.ok
      ..write(
        jsonEncode({
          'status': 'ok',
          'timestamp': DateTime.now().toIso8601String(),
        }),
      );
    await request.response.close();
    return;
  }

  // POST /sync/batch
  if (path == '/sync/batch' && method == 'POST') {
    final body = await utf8.decodeStream(request);
    final json = jsonDecode(body) as Map<String, dynamic>;
    final batchId = json['batch_id'] as String? ?? 'batch-1';
    final operations = json['operations'] as List<dynamic>? ?? [];

    final results = <Map<String, dynamic>>[];
    for (final rawOp in operations) {
      final op = rawOp as Map<String, dynamic>;
      final opId = op['id'] as String;
      final entityId = op['entity_id'] as String;
      final opType = op['operation_type'] as String;
      final payload = op['payload'] as Map<String, dynamic>? ?? {};

      if (opType == 'create') {
        final task = MockTask(
          id: entityId,
          title: payload['title'] as String? ?? 'Untitled',
          description: payload['description'] as String?,
          isCompleted: payload['is_completed'] as bool? ?? false,
          createdAt: DateTime.now().toUtc(),
          updatedAt: DateTime.now().toUtc(),
          revision: 1,
        );
        _storage[entityId] = task;
        results.add({
          'operation_id': opId,
          'entity_id': entityId,
          'is_success': true,
          'server_revision': 1,
          'data': task.toJson(),
        });
      } else if (opType == 'update') {
        final existing = _storage[entityId];
        final newRev = (existing?.revision ?? 1) + 1;
        if (existing != null) {
          existing.title = payload['title'] as String? ?? existing.title;
          existing.description =
              payload['description'] as String? ?? existing.description;
          existing.isCompleted =
              payload['is_completed'] as bool? ?? existing.isCompleted;
          existing.updatedAt = DateTime.now().toUtc();
          existing.revision = newRev;
        }
        results.add({
          'operation_id': opId,
          'entity_id': entityId,
          'is_success': true,
          'server_revision': newRev,
          'data': existing?.toJson(),
        });
      } else if (opType == 'delete') {
        _storage.remove(entityId);
        results.add({
          'operation_id': opId,
          'entity_id': entityId,
          'is_success': true,
        });
      }
    }

    request.response
      ..statusCode = HttpStatus.ok
      ..write(
        jsonEncode({
          'batch_id': batchId,
          'processed_at': DateTime.now().toUtc().toIso8601String(),
          'results': results,
        }),
      );
    await request.response.close();
    return;
  }

  // GET /sync/changes
  if (path == '/sync/changes' && method == 'GET') {
    final limit =
        int.tryParse(request.uri.queryParameters['limit'] ?? '50') ?? 50;
    final cursor =
        int.tryParse(request.uri.queryParameters['cursor'] ?? '0') ?? 0;

    final all = _storage.values.where((t) => !t.isDeleted).toList();
    final items = all.skip(cursor).take(limit).toList();
    final nextCursor = cursor + items.length;
    final hasMore = nextCursor < all.length;

    request.response
      ..statusCode = HttpStatus.ok
      ..write(
        jsonEncode({
          'collection': 'task',
          'items': items.map((t) => t.toJson()).toList(),
          if (hasMore) 'next_cursor': nextCursor.toString(),
          'has_more': hasMore,
          'server_timestamp': DateTime.now().toUtc().toIso8601String(),
        }),
      );
    await request.response.close();
    return;
  }

  // GET /tasks
  if (path == '/tasks' && method == 'GET') {
    final items = _storage.values
        .where((t) => !t.isDeleted)
        .map((t) => t.toJson())
        .toList();
    request.response
      ..statusCode = HttpStatus.ok
      ..write(jsonEncode(items));
    await request.response.close();
    return;
  }

  // POST /tasks
  if (path == '/tasks' && method == 'POST') {
    final body = await utf8.decodeStream(request);
    final json = jsonDecode(body) as Map<String, dynamic>;
    final id = json['id'] as String;

    final task = MockTask(
      id: id,
      title: json['title'] as String? ?? 'Untitled',
      description: json['description'] as String?,
      isCompleted: json['is_completed'] as bool? ?? false,
      createdAt: DateTime.now().toUtc(),
      updatedAt: DateTime.now().toUtc(),
      revision: 1,
    );
    _storage[id] = task;

    request.response
      ..statusCode = HttpStatus.created
      ..write(jsonEncode(task.toJson()));
    await request.response.close();
    return;
  }

  // /tasks/:id operations
  if (path.startsWith('/tasks/')) {
    final id = path.substring('/tasks/'.length);

    if (method == 'GET') {
      final task = _storage[id];
      if (task == null || task.isDeleted) {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write(jsonEncode({'error': 'Task not found'}));
      } else {
        request.response.statusCode = HttpStatus.ok;
        request.response.write(jsonEncode(task.toJson()));
      }
      await request.response.close();
      return;
    }

    if (method == 'PUT') {
      final body = await utf8.decodeStream(request);
      final json = jsonDecode(body) as Map<String, dynamic>;
      final task = _storage[id];

      if (task == null) {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write(jsonEncode({'error': 'Task not found'}));
      } else {
        task.title = json['title'] as String? ?? task.title;
        task.description = json['description'] as String? ?? task.description;
        task.isCompleted = json['is_completed'] as bool? ?? task.isCompleted;
        task.updatedAt = DateTime.now().toUtc();
        task.revision = task.revision + 1;

        request.response.statusCode = HttpStatus.ok;
        request.response.write(jsonEncode(task.toJson()));
      }
      await request.response.close();
      return;
    }

    if (method == 'DELETE') {
      _storage.remove(id);
      request.response.statusCode = HttpStatus.ok;
      request.response.write(jsonEncode({'message': 'Task deleted'}));
      await request.response.close();
      return;
    }
  }

  request.response.statusCode = HttpStatus.notFound;
  request.response.write(jsonEncode({'error': 'Not found'}));
  await request.response.close();
}
