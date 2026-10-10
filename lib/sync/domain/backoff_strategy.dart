import 'dart:math';

/// Algorithm for computing retry backoff delays with jitter.
abstract class BackoffStrategy {
  const BackoffStrategy();

  /// Calculates the duration to wait before attempt [retryCount] (1-indexed).
  Duration calculateDelay(int retryCount);
}

/// Exponential backoff with optional decorrelated jitter.
class ExponentialBackoffStrategy implements BackoffStrategy {
  const ExponentialBackoffStrategy({
    this.initialDelay = const Duration(seconds: 2),
    this.factor = 2.0,
    this.maxDelay = const Duration(minutes: 5),
    this.enableJitter = true,
    this.random,
  });

  final Duration initialDelay;
  final double factor;
  final Duration maxDelay;
  final bool enableJitter;
  final Random? random;

  @override
  Duration calculateDelay(int retryCount) {
    if (retryCount <= 0) return Duration.zero;

    // Exponential curve: initialDelay * factor^(retryCount - 1)
    final multiplier = pow(factor, retryCount - 1).toDouble();
    final calculatedMs = initialDelay.inMilliseconds * multiplier;
    final cappedMs = min(calculatedMs, maxDelay.inMilliseconds.toDouble());

    if (!enableJitter) {
      return Duration(milliseconds: cappedMs.round());
    }

    // Full jitter between [initialDelay / 2, cappedMs]
    final rng = random ?? Random();
    final minMs = initialDelay.inMilliseconds ~/ 2;
    final jitterRange = max(1, (cappedMs - minMs).round());
    final jitteredMs = minMs + rng.nextInt(jitterRange);

    return Duration(milliseconds: jitteredMs);
  }
}

/// Zero-delay backoff strategy for fast deterministic testing.
class ImmediateBackoffStrategy implements BackoffStrategy {
  const ImmediateBackoffStrategy();

  @override
  Duration calculateDelay(int retryCount) => Duration.zero;
}
