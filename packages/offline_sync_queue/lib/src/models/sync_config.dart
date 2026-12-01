import 'package:flutter/foundation.dart';

/// Immutable configuration governing retry bounds and batch processing.
@immutable
class SyncConfig {
  factory SyncConfig({
    int maxRetries = 5,
    Duration baseDelay = const Duration(seconds: 2),
    Duration maxDelay = const Duration(minutes: 5),
    int batchSize = 20,
  }) {
    assert(maxRetries >= 0, 'maxRetries must be non-negative');
    assert(baseDelay >= Duration.zero, 'baseDelay must not be negative');
    assert(
      maxDelay >= baseDelay,
      'maxDelay must be greater than or equal to baseDelay',
    );
    assert(batchSize >= 1, 'batchSize must be at least 1');
    return SyncConfig._(
      maxRetries: maxRetries,
      baseDelay: baseDelay,
      maxDelay: maxDelay,
      batchSize: batchSize,
    );
  }

  const SyncConfig._({
    required this.maxRetries,
    required this.baseDelay,
    required this.maxDelay,
    required this.batchSize,
  });

  /// Maximum retry attempts before moving a mutation to `dead_letter`.
  final int maxRetries;

  /// Base backoff duration for exponential retry calculation.
  final Duration baseDelay;

  /// Upper bound on computed retry delay.
  final Duration maxDelay;

  /// Maximum number of mutations claimed in a single flush cycle.
  final int batchSize;

  /// Returns a copy of this configuration with the given fields updated.
  SyncConfig copyWith({
    int? maxRetries,
    Duration? baseDelay,
    Duration? maxDelay,
    int? batchSize,
  }) {
    return SyncConfig(
      maxRetries: maxRetries ?? this.maxRetries,
      baseDelay: baseDelay ?? this.baseDelay,
      maxDelay: maxDelay ?? this.maxDelay,
      batchSize: batchSize ?? this.batchSize,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is SyncConfig &&
        other.maxRetries == maxRetries &&
        other.baseDelay == baseDelay &&
        other.maxDelay == maxDelay &&
        other.batchSize == batchSize;
  }

  @override
  int get hashCode => Object.hash(maxRetries, baseDelay, maxDelay, batchSize);

  @override
  String toString() {
    return 'SyncConfig(maxRetries: $maxRetries, baseDelay: $baseDelay, '
        'maxDelay: $maxDelay, batchSize: $batchSize)';
  }
}
