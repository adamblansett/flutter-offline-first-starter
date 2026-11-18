import 'dart:async';

import 'package:flutter_offline_first_starter/core/errors/failures.dart';
import 'package:flutter_offline_first_starter/core/logging/app_logger.dart';

/// Function signature for acquiring a fresh access token using a refresh token grant.
typedef TokenRefreshCallback = Future<String?> Function();

/// Thread-safe / mutex-guarded OAuth2 token manager and refresh coordinator.
///
/// Prevents multiple parallel requests from triggering duplicate token refresh flows
/// when an authentication token expires mid-session.
class OAuth2TokenManager {
  OAuth2TokenManager({
    required this._onRefreshToken,
    String? initialToken,
    this.logger,
  }) : _currentToken = initialToken;

  final TokenRefreshCallback _onRefreshToken;
  final AppLogger? logger;

  String? _currentToken;
  Completer<String?>? _refreshCompleter;

  /// Returns the current active token, or refreshes if null.
  Future<String?> getAccessToken() async {
    if (_currentToken != null) return _currentToken;
    return refreshToken();
  }

  /// Manually sets the active access token.
  void setAccessToken(String? token) {
    _currentToken = token;
  }

  /// Coordinates a mutex-locked token refresh across all active concurrent callers.
  Future<String?> refreshToken() async {
    // If a refresh is already underway, wait for the active one to complete
    if (_refreshCompleter != null) {
      logger?.debug('OAuth2TokenManager: Awaiting in-progress token refresh');
      return _refreshCompleter!.future;
    }

    final completer = Completer<String?>();
    _refreshCompleter = completer;

    try {
      logger?.info('OAuth2TokenManager: Triggering token refresh...');
      final newToken = await _onRefreshToken();
      _currentToken = newToken;
      completer.complete(newToken);
      logger?.info('OAuth2TokenManager: Token refresh completed successfully');
      return newToken;
    } catch (e, st) {
      logger?.error('OAuth2TokenManager: Token refresh failed', e, st);
      _currentToken = null;
      completer.completeError(
        NetworkFailure(
          'OAuth2 token refresh failed: $e',
          statusCode: 401,
          isRetryable: false,
        ),
      );
      rethrow;
    } finally {
      _refreshCompleter = null;
    }
  }

  /// Clears stored credentials upon logout or irreversible authorization revocation.
  void clearTokens() {
    _currentToken = null;
    _refreshCompleter = null;
  }
}
