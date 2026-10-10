import 'dart:developer' as developer;

/// Log levels supported by [AppLogger].
enum LogLevel { debug, info, warning, error }

/// An interface for application logging with automatic sensitive data redaction.
abstract class AppLogger {
  void debug(String message, [Object? error, StackTrace? stackTrace]);
  void info(String message, [Object? error, StackTrace? stackTrace]);
  void warning(String message, [Object? error, StackTrace? stackTrace]);
  void error(String message, [Object? error, StackTrace? stackTrace]);
}

/// A privacy-safe console logger that redacts credentials, tokens, and keys.
class SafeConsoleLogger implements AppLogger {
  const SafeConsoleLogger({this.name = 'OfflineFirstStarter'});

  final String name;

  static final RegExp _bearerTokenRegex = RegExp(
    r'(Bearer\s+)[A-Za-z0-9_\-\.]+',
    caseSensitive: false,
  );
  static final RegExp _apiKeyRegex = RegExp(
    r'''((?:api[_-]?key|password|secret|auth_token|access_token)["']?\s*[:=]\s*["']?)([^"'\s&]+)''',
    caseSensitive: false,
  );

  /// Sanitizes sensitive patterns from [input].
  static String sanitize(String input) {
    var sanitized = input.replaceAllMapped(_bearerTokenRegex, (match) {
      return '${match.group(1)}[REDACTED]';
    });
    sanitized = sanitized.replaceAllMapped(_apiKeyRegex, (match) {
      final prefix = match.group(1) ?? '';
      return '$prefix[REDACTED]';
    });
    return sanitized;
  }

  void _log(
    LogLevel level,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    final sanitizedMessage = sanitize(message);
    final sanitizedError = error != null ? sanitize(error.toString()) : null;

    final prefix = switch (level) {
      LogLevel.debug => '[DEBUG]',
      LogLevel.info => '[INFO]',
      LogLevel.warning => '[WARN]',
      LogLevel.error => '[ERROR]',
    };

    developer.log(
      '$prefix $sanitizedMessage${sanitizedError != null ? ' | Error: $sanitizedError' : ''}',
      name: name,
      level: switch (level) {
        LogLevel.debug => 500,
        LogLevel.info => 800,
        LogLevel.warning => 900,
        LogLevel.error => 1000,
      },
      error: sanitizedError,
      stackTrace: stackTrace,
    );
  }

  @override
  void debug(String message, [Object? error, StackTrace? stackTrace]) {
    _log(LogLevel.debug, message, error, stackTrace);
  }

  @override
  void info(String message, [Object? error, StackTrace? stackTrace]) {
    _log(LogLevel.info, message, error, stackTrace);
  }

  @override
  void warning(String message, [Object? error, StackTrace? stackTrace]) {
    _log(LogLevel.warning, message, error, stackTrace);
  }

  @override
  void error(String message, [Object? error, StackTrace? stackTrace]) {
    _log(LogLevel.error, message, error, stackTrace);
  }
}

/// A quiet in-memory logger useful for automated tests.
class MemoryAppLogger implements AppLogger {
  final List<String> logs = [];

  @override
  void debug(String message, [Object? error, StackTrace? stackTrace]) {
    logs.add('DEBUG: ${SafeConsoleLogger.sanitize(message)}');
  }

  @override
  void info(String message, [Object? error, StackTrace? stackTrace]) {
    logs.add('INFO: ${SafeConsoleLogger.sanitize(message)}');
  }

  @override
  void warning(String message, [Object? error, StackTrace? stackTrace]) {
    logs.add('WARN: ${SafeConsoleLogger.sanitize(message)}');
  }

  @override
  void error(String message, [Object? error, StackTrace? stackTrace]) {
    logs.add('ERROR: ${SafeConsoleLogger.sanitize(message)}');
  }

  void clear() => logs.clear();
}
