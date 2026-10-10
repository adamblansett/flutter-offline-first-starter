import 'package:meta/meta.dart';

/// Sealed base class for all application failures.
@immutable
sealed class AppFailure {
  const AppFailure(this.message);

  /// User-safe failure message.
  final String message;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppFailure &&
          runtimeType == other.runtimeType &&
          message == other.message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => '$runtimeType: $message';
}

/// Failure representing a database operation error.
final class DatabaseFailure extends AppFailure {
  const DatabaseFailure(super.message, {this.cause});
  final Object? cause;
}

/// Failure representing a network or HTTP communication error.
final class NetworkFailure extends AppFailure {
  const NetworkFailure(
    super.message, {
    this.statusCode,
    this.isRetryable = true,
  });

  final int? statusCode;
  final bool isRetryable;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NetworkFailure &&
          runtimeType == other.runtimeType &&
          message == other.message &&
          statusCode == other.statusCode &&
          isRetryable == other.isRetryable;

  @override
  int get hashCode => Object.hash(message, statusCode, isRetryable);
}

/// Failure representing a data conflict between local and remote revisions.
final class ConflictFailure extends AppFailure {
  const ConflictFailure(
    super.message, {
    required this.entityId,
    this.serverVersion,
    this.remoteData,
  });

  final String entityId;
  final int? serverVersion;
  final Map<String, dynamic>? remoteData;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ConflictFailure &&
          runtimeType == other.runtimeType &&
          message == other.message &&
          entityId == other.entityId &&
          serverVersion == other.serverVersion;

  @override
  int get hashCode => Object.hash(message, entityId, serverVersion);
}

/// Failure representing an invalid domain or input parameter.
final class ValidationFailure extends AppFailure {
  const ValidationFailure(super.message);
}

/// Failure when an entity cannot be found.
final class NotFoundFailure extends AppFailure {
  const NotFoundFailure(super.message);
}

/// Failure for non-recoverable synchronization errors (e.g. 400 Bad Request, max retries reached).
final class PermanentSyncFailure extends AppFailure {
  const PermanentSyncFailure(super.message);
}
