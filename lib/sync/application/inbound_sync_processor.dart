import 'dart:async';

import 'package:flutter_offline_first_starter/core/logging/app_logger.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/repositories/task_repository.dart';
import 'package:flutter_offline_first_starter/features/tasks/infrastructure/dto/task_dto.dart';
import 'package:meta/meta.dart';

/// Structured change notification delivered via real-time transport (WebSocket, SSE, or push notification).
@immutable
class InboundChangeEvent {
  const InboundChangeEvent({
    required this.collection,
    required this.items,
    required this.timestamp,
    this.source,
  });

  final String collection;
  final List<TaskDto> items;
  final DateTime timestamp;
  final String? source;
}

/// Headless processor that ingests real-time inbound change events and reconciles them with local SQLite storage.
class InboundSyncProcessor {
  InboundSyncProcessor({required this._repository, this._logger});

  final TaskRepository _repository;
  final AppLogger? _logger;

  StreamSubscription<InboundChangeEvent>? _subscription;
  int _totalProcessed = 0;

  int get totalProcessedEvents => _totalProcessed;

  /// Begins listening to an incoming stream of real-time server push events.
  void startListening(Stream<InboundChangeEvent> eventStream) {
    _subscription?.cancel();
    _subscription = eventStream.listen(
      processEvent,
      onError: (Object error, StackTrace st) {
        _logger?.error('InboundSyncProcessor: Stream error', error, st);
      },
    );
  }

  /// Processes an individual inbound change event.
  Future<int> processEvent(InboundChangeEvent event) async {
    _logger?.info(
      'InboundSyncProcessor: Processing ${event.items.length} inbound items for "${event.collection}"',
    );
    final count = await _repository.applyInboundRemoteChanges(event.items);
    _totalProcessed += count;
    return count;
  }

  /// Disposes active stream subscriptions.
  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }
}
