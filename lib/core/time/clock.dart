import 'dart:async';

/// An abstraction over system time and delay operations.
///
/// Injecting a [Clock] allows automated tests to simulate elapsed time
/// and backoff delays instantly and deterministically without real `sleep` calls.
abstract class Clock {
  const Clock();

  /// Returns the current timestamp.
  DateTime now();

  /// Delays execution for the specified [duration].
  Future<void> delay(Duration duration);
}

/// The default [Clock] implementation using real system time.
class SystemClock implements Clock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now().toUtc();

  @override
  Future<void> delay(Duration duration) => Future<void>.delayed(duration);
}

/// A deterministic [Clock] for testing that does not wait for real time.
class TestClock implements Clock {
  TestClock({DateTime? initialTime})
    : _currentTime = initialTime ?? DateTime.utc(2026, 1, 1, 12, 0, 0);

  DateTime _currentTime;
  final List<Duration> requestedDelays = [];

  @override
  DateTime now() => _currentTime;

  /// Advances the simulated clock by [duration].
  void advance(Duration duration) {
    _currentTime = _currentTime.add(duration);
  }

  /// Sets the simulated clock to a specific [time].
  void setTime(DateTime time) {
    _currentTime = time;
  }

  @override
  Future<void> delay(Duration duration) {
    requestedDelays.add(duration);
    _currentTime = _currentTime.add(duration);
    return Future<void>.value();
  }
}
