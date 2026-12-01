import 'dart:math';

import '../models/sync_config.dart';

/// Computes retry delays using capped exponential backoff with full jitter.
///
/// Formula: `delay = random(0, min(maxDelay, baseDelay * 2^retryCount))`.
class RetryPolicy {
  RetryPolicy({required SyncConfig config, Random? random})
    : _config = config,
      _random = random ?? Random.secure();

  final SyncConfig _config;
  final Random _random;

  /// Returns a jittered backoff delay in `[0, cap]` for [retryCount].
  Duration computeDelay(int retryCount) {
    if (retryCount < 0) {
      throw ArgumentError.value(
        retryCount,
        'retryCount',
        'Must be non-negative',
      );
    }

    final baseMs = _config.baseDelay.inMilliseconds;
    final maxMs = _config.maxDelay.inMilliseconds;
    if (baseMs <= 0 || maxMs <= 0) {
      return Duration.zero;
    }

    final cappedMs = _computeCappedDelayMs(
      baseMs: baseMs,
      maxMs: maxMs,
      retryCount: retryCount,
    );
    if (cappedMs <= 0) {
      return Duration.zero;
    }

    final jitteredMs = _random.nextInt(cappedMs + 1);
    return Duration(milliseconds: jitteredMs);
  }

  /// Computes the next eligible retry UTC timestamp for [retryCount].
  DateTime computeNextRetryAt({required int retryCount, DateTime? now}) {
    final anchor = (now ?? DateTime.now()).toUtc();
    return anchor.add(computeDelay(retryCount));
  }

  /// Returns `true` when [nextRetryCount] has reached or exceeded `maxRetries`.
  bool shouldMoveToDeadLetter(int nextRetryCount) {
    if (nextRetryCount < 0) {
      throw ArgumentError.value(
        nextRetryCount,
        'nextRetryCount',
        'Must be non-negative',
      );
    }
    return nextRetryCount >= _config.maxRetries;
  }

  int _computeCappedDelayMs({
    required int baseMs,
    required int maxMs,
    required int retryCount,
  }) {
    var current = baseMs;
    for (var i = 0; i < retryCount; i++) {
      if (current >= maxMs) {
        return maxMs;
      }
      // Guard against overflow before doubling `current`.
      if (current > maxMs ~/ 2) {
        return maxMs;
      }
      current *= 2;
    }
    return current > maxMs ? maxMs : current;
  }
}
