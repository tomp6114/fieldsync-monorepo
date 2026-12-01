import 'package:flutter/foundation.dart';

/// Exhaustive outcome returned by a transport execution for one mutation.
@immutable
sealed class SyncTransportResult {
  const SyncTransportResult();
}

/// Remote endpoint accepted and applied the mutation.
@immutable
final class SyncTransportSuccess extends SyncTransportResult {
  const SyncTransportSuccess({
    this.serverVersion,
    this.serverUpdatedAt,
    this.serverPayload,
  });

  final int? serverVersion;
  final DateTime? serverUpdatedAt;
  final Map<String, Object?>? serverPayload;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is SyncTransportSuccess &&
        other.serverVersion == serverVersion &&
        other.serverUpdatedAt == serverUpdatedAt &&
        mapEquals(other.serverPayload, serverPayload);
  }

  @override
  int get hashCode =>
      Object.hash(serverVersion, serverUpdatedAt, _mapHash(serverPayload));
}

/// Transient failure (5xx, timeout, socket error) eligible for retry.
@immutable
final class SyncTransportRetryableFailure extends SyncTransportResult {
  const SyncTransportRetryableFailure({required this.message, this.statusCode});

  final String message;
  final int? statusCode;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is SyncTransportRetryableFailure &&
        other.message == message &&
        other.statusCode == statusCode;
  }

  @override
  int get hashCode => Object.hash(message, statusCode);
}

/// HTTP 409 conflict carrying optional server state for conflict resolution.
@immutable
final class SyncTransportConflict extends SyncTransportResult {
  const SyncTransportConflict({
    required this.message,
    this.serverVersion,
    this.serverUpdatedAt,
    this.serverPayload,
  });

  final String message;
  final int? serverVersion;
  final DateTime? serverUpdatedAt;
  final Map<String, Object?>? serverPayload;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is SyncTransportConflict &&
        other.message == message &&
        other.serverVersion == serverVersion &&
        other.serverUpdatedAt == serverUpdatedAt &&
        mapEquals(other.serverPayload, serverPayload);
  }

  @override
  int get hashCode => Object.hash(
    message,
    serverVersion,
    serverUpdatedAt,
    _mapHash(serverPayload),
  );
}

int _mapHash(Map<String, Object?>? map) {
  if (map == null) {
    return null.hashCode;
  }
  return Object.hashAllUnordered(
    map.entries.map((entry) => Object.hash(entry.key, entry.value)),
  );
}

/// Permanent 4xx failure (for example 400, 403, 422) that must dead-letter.
@immutable
final class SyncTransportPermanentFailure extends SyncTransportResult {
  const SyncTransportPermanentFailure({required this.message, this.statusCode});

  final String message;
  final int? statusCode;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is SyncTransportPermanentFailure &&
        other.message == message &&
        other.statusCode == statusCode;
  }

  @override
  int get hashCode => Object.hash(message, statusCode);
}

/// Aggregated summary emitted for a single `SyncEngine.flush()` run.
@immutable
class SyncFlushResult {
  const SyncFlushResult({
    required this.processed,
    required this.succeeded,
    required this.retried,
    required this.conflicted,
    required this.deadLettered,
    required this.hasMore,
  });

  final int processed;
  final int succeeded;
  final int retried;
  final int conflicted;
  final int deadLettered;
  final bool hasMore;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is SyncFlushResult &&
        other.processed == processed &&
        other.succeeded == succeeded &&
        other.retried == retried &&
        other.conflicted == conflicted &&
        other.deadLettered == deadLettered &&
        other.hasMore == hasMore;
  }

  @override
  int get hashCode => Object.hash(
    processed,
    succeeded,
    retried,
    conflicted,
    deadLettered,
    hasMore,
  );

  @override
  String toString() {
    return 'SyncFlushResult(processed: $processed, succeeded: $succeeded, '
        'retried: $retried, conflicted: $conflicted, '
        'deadLettered: $deadLettered, hasMore: $hasMore)';
  }
}
