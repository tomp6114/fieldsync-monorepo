import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

class _MockRandom extends Mock implements Random {}

void main() {
  group('RetryPolicy', () {
    final config = SyncConfig(
      maxRetries: 4,
      maxDelay: const Duration(seconds: 30),
    );

    test('throws ArgumentError when retryCount is negative', () {
      final policy = RetryPolicy(config: config);

      expect(() => policy.computeDelay(-1), throwsArgumentError);
      expect(
        () => policy.computeNextRetryAt(retryCount: -1),
        throwsArgumentError,
      );
    });

    test('computes exponential backoff cap with full jitter bounds', () {
      final mockRandom = _MockRandom();
      final policy = RetryPolicy(config: config, random: mockRandom);

      // retryCount = 0 -> cap = min(30s, 2s * 1) = 2000ms -> nextInt(2001)
      when(() => mockRandom.nextInt(2001)).thenReturn(0);
      expect(policy.computeDelay(0), equals(Duration.zero));

      when(() => mockRandom.nextInt(2001)).thenReturn(2000);
      expect(
        policy.computeDelay(0),
        equals(const Duration(milliseconds: 2000)),
      );

      // retryCount = 1 -> cap = min(30s, 2s * 2) = 4000ms -> nextInt(4001)
      when(() => mockRandom.nextInt(4001)).thenReturn(1750);
      expect(
        policy.computeDelay(1),
        equals(const Duration(milliseconds: 1750)),
      );

      // retryCount = 3 -> cap = min(30s, 2s * 8) = 16000ms -> nextInt(16001)
      when(() => mockRandom.nextInt(16001)).thenReturn(12345);
      expect(
        policy.computeDelay(3),
        equals(const Duration(milliseconds: 12345)),
      );

      // retryCount = 4 -> cap = min(30s, 2s * 16 = 32s) = 30000ms -> nextInt(30001)
      when(() => mockRandom.nextInt(30001)).thenReturn(30000);
      expect(policy.computeDelay(4), equals(const Duration(seconds: 30)));
    });

    test('clamps huge retryCount without integer overflow', () {
      final mockRandom = _MockRandom();
      final policy = RetryPolicy(config: config, random: mockRandom);

      when(() => mockRandom.nextInt(30001)).thenReturn(15000);

      expect(
        policy.computeDelay(100),
        equals(const Duration(milliseconds: 15000)),
      );
      expect(
        policy.computeDelay(1000),
        equals(const Duration(milliseconds: 15000)),
      );
    });

    test('returns Duration.zero when baseDelay is Duration.zero', () {
      final policy = RetryPolicy(
        config: SyncConfig(
          baseDelay: Duration.zero,
          maxDelay: const Duration(seconds: 10),
        ),
      );

      expect(policy.computeDelay(5), equals(Duration.zero));
    });

    test('computeNextRetryAt adds jittered delay to provided timestamp', () {
      final mockRandom = _MockRandom();
      when(() => mockRandom.nextInt(4001)).thenReturn(2500);

      final policy = RetryPolicy(config: config, random: mockRandom);
      final now = DateTime.utc(2026, 12, 1, 12);

      final nextRetry = policy.computeNextRetryAt(retryCount: 1, now: now);

      expect(nextRetry, equals(DateTime.utc(2026, 12, 1, 12, 0, 2, 500)));
    });

    test('shouldMoveToDeadLetter enforces retryCount >= maxRetries', () {
      final policy = RetryPolicy(config: config);

      expect(policy.shouldMoveToDeadLetter(0), isFalse);
      expect(policy.shouldMoveToDeadLetter(3), isFalse);
      expect(policy.shouldMoveToDeadLetter(4), isTrue);
      expect(policy.shouldMoveToDeadLetter(5), isTrue);
    });

    test(
      'shouldMoveToDeadLetter returns true immediately when maxRetries is 0',
      () {
        final policy = RetryPolicy(config: SyncConfig(maxRetries: 0));

        expect(policy.shouldMoveToDeadLetter(0), isTrue);
        expect(policy.shouldMoveToDeadLetter(1), isTrue);
      },
    );
  });
}
