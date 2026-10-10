import 'dart:math';

import 'package:flutter_offline_first_starter/sync/domain/backoff_strategy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BackoffStrategy', () {
    test('ImmediateBackoffStrategy always returns zero delay', () {
      const strategy = ImmediateBackoffStrategy();
      expect(strategy.calculateDelay(1), Duration.zero);
      expect(strategy.calculateDelay(5), Duration.zero);
      expect(strategy.calculateDelay(10), Duration.zero);
    });

    test('ExponentialBackoffStrategy calculates exponential progression without jitter', () {
      const strategy = ExponentialBackoffStrategy(
        initialDelay: Duration(seconds: 1),
        factor: 2.0,
        maxDelay: Duration(seconds: 30),
        enableJitter: false,
      );

      // Attempt 1: 1 * 2^0 = 1s
      expect(strategy.calculateDelay(1), const Duration(seconds: 1));
      // Attempt 2: 1 * 2^1 = 2s
      expect(strategy.calculateDelay(2), const Duration(seconds: 2));
      // Attempt 3: 1 * 2^2 = 4s
      expect(strategy.calculateDelay(3), const Duration(seconds: 4));
      // Attempt 4: 1 * 2^3 = 8s
      expect(strategy.calculateDelay(4), const Duration(seconds: 8));
    });

    test('ExponentialBackoffStrategy caps delays at maxDelay', () {
      const strategy = ExponentialBackoffStrategy(
        initialDelay: Duration(seconds: 1),
        factor: 2.0,
        maxDelay: Duration(seconds: 10),
        enableJitter: false,
      );

      // Attempt 10 would be 512s, but must cap at 10s
      expect(strategy.calculateDelay(10), const Duration(seconds: 10));
    });

    test(
      'ExponentialBackoffStrategy produces delays bounded by jitter range',
      () {
        final strategy = ExponentialBackoffStrategy(
          initialDelay: const Duration(seconds: 2),
          factor: 2.0,
          maxDelay: const Duration(seconds: 60),
          enableJitter: true,
          random: Random(42), // Seeded
        );

        final delay1 = strategy.calculateDelay(1);
        expect(delay1.inMilliseconds, greaterThanOrEqualTo(1000));
        expect(delay1.inMilliseconds, lessThanOrEqualTo(2000));

        final delay3 = strategy.calculateDelay(3);
        expect(delay3.inMilliseconds, greaterThanOrEqualTo(1000));
        expect(delay3.inMilliseconds, lessThanOrEqualTo(8000));
      },
    );

    test('returns zero duration for retryCount <= 0', () {
      const strategy = ExponentialBackoffStrategy(
        initialDelay: Duration(seconds: 1),
      );

      expect(strategy.calculateDelay(0), Duration.zero);
      expect(strategy.calculateDelay(-1), Duration.zero);
    });
  });
}
