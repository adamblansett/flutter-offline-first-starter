import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

/// Contract for monitoring network interface connectivity.
///
/// Note: Connectivity changes represent local interface status only,
/// NOT absolute proof that a remote backend is reachable or operational.
abstract class ConnectivityMonitor {
  /// Stream emitting connectivity availability boolean.
  Stream<bool> get onConnectivityChanged;

  /// Current snapshot of network interface availability.
  Future<bool> get isConnected;

  /// Disposes resources and stream subscriptions.
  void dispose();
}

/// Implementation of [ConnectivityMonitor] backed by the `connectivity_plus` plugin.
class SystemConnectivityMonitor implements ConnectivityMonitor {
  SystemConnectivityMonitor({Connectivity? connectivity})
    : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  final _controller = StreamController<bool>.broadcast();

  bool _initialized = false;

  void _init() {
    if (_initialized) return;
    _initialized = true;

    _subscription = _connectivity.onConnectivityChanged.listen((results) {
      final connected = results.any((r) => r != ConnectivityResult.none);
      _controller.add(connected);
    });
  }

  @override
  Stream<bool> get onConnectivityChanged {
    _init();
    return _controller.stream;
  }

  @override
  Future<bool> get isConnected async {
    final results = await _connectivity.checkConnectivity();
    return results.any((r) => r != ConnectivityResult.none);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _controller.close();
  }
}

/// Controllable, deterministic [ConnectivityMonitor] for testing and UI demo simulation.
class FakeConnectivityMonitor implements ConnectivityMonitor {
  FakeConnectivityMonitor({bool initialConnected = true})
    : _isConnected = initialConnected;

  bool _isConnected;
  final _controller = StreamController<bool>.broadcast();

  @override
  Stream<bool> get onConnectivityChanged => _controller.stream;

  @override
  Future<bool> get isConnected => Future.value(_isConnected);

  /// Sets connectivity status and emits the change event.
  void setConnected(bool connected) {
    if (_isConnected != connected) {
      _isConnected = connected;
      _controller.add(connected);
    }
  }

  @override
  void dispose() {
    _controller.close();
  }
}
