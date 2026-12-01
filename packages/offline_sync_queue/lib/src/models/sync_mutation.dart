import 'package:flutter/foundation.dart';

import 'sync_status.dart';

/// Mutation verb stored in the transactional outbox.
enum MutationOperation {
  create('CREATE'),
  update('UPDATE'),
  delete('DELETE');

  const MutationOperation(this.dbValue);

  /// Persisted SQLite string representation.
  final String dbValue;

  /// Parses a SQLite operation string into its [MutationOperation].
  static MutationOperation fromDbValue(String value) {
    for (final op in MutationOperation.values) {
      if (op.dbValue == value) {
        return op;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown MutationOperation');
  }
}

/// Immutable representation of a local write queued for remote synchronization.
@immutable
class SyncMutation {
  SyncMutation({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required Map<String, Object?> payload,
    required this.clientVersion,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.retryCount = 0,
    this.nextRetryAt,
    this.lastError,
  }) : assert(retryCount >= 0, 'retryCount must be non-negative'),
       assert(clientVersion >= 0, 'clientVersion must be non-negative'),
       payload = _freezeMap(payload);

  /// Client-generated UUID v4 also sent as the `Idempotency-Key` header.
  final String id;

  /// Logical entity name (for example, `'inspection'`).
  final String entityType;

  /// Identifier of the mutated local/remote entity.
  final String entityId;

  /// Outbox mutation operation.
  final MutationOperation operation;

  /// Immutable JSON-serializable mutation body.
  final Map<String, Object?> payload;

  /// Optimistic concurrency version at mutation time.
  final int clientVersion;

  /// Current outbox lifecycle status.
  final SyncStatus status;

  /// Number of failed sync attempts recorded so far.
  final int retryCount;

  /// Earliest UTC timestamp when this mutation may be retried.
  final DateTime? nextRetryAt;

  /// Diagnostic error message from the most recent failed attempt.
  final String? lastError;

  /// UTC creation timestamp (used for FIFO ordering).
  final DateTime createdAt;

  /// UTC timestamp of the latest local state change.
  final DateTime updatedAt;

  /// Returns a copy of this mutation with the given fields replaced.
  SyncMutation copyWith({
    String? id,
    String? entityType,
    String? entityId,
    MutationOperation? operation,
    Map<String, Object?>? payload,
    int? clientVersion,
    SyncStatus? status,
    int? retryCount,
    DateTime? nextRetryAt,
    bool clearNextRetryAt = false,
    String? lastError,
    bool clearLastError = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return SyncMutation(
      id: id ?? this.id,
      entityType: entityType ?? this.entityType,
      entityId: entityId ?? this.entityId,
      operation: operation ?? this.operation,
      payload: payload ?? this.payload,
      clientVersion: clientVersion ?? this.clientVersion,
      status: status ?? this.status,
      retryCount: retryCount ?? this.retryCount,
      nextRetryAt: clearNextRetryAt ? null : (nextRetryAt ?? this.nextRetryAt),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is SyncMutation &&
        other.id == id &&
        other.entityType == entityType &&
        other.entityId == entityId &&
        other.operation == operation &&
        _deepEquals(other.payload, payload) &&
        other.clientVersion == clientVersion &&
        other.status == status &&
        other.retryCount == retryCount &&
        other.nextRetryAt == nextRetryAt &&
        other.lastError == lastError &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    entityType,
    entityId,
    operation,
    _deepHash(payload),
    clientVersion,
    status,
    retryCount,
    nextRetryAt,
    lastError,
    createdAt,
    updatedAt,
  );

  @override
  String toString() {
    return 'SyncMutation(id: $id, entityType: $entityType, '
        'entityId: $entityId, operation: ${operation.dbValue}, '
        'clientVersion: $clientVersion, status: ${status.dbValue}, '
        'retryCount: $retryCount)';
  }
}

Map<String, Object?> _freezeMap(Map<String, Object?> source) {
  return Map<String, Object?>.unmodifiable(
    source.map<String, Object?>(
      (key, value) => MapEntry<String, Object?>(key, _freezeValue(value)),
    ),
  );
}

Object? _freezeValue(Object? value) {
  if (value is Map<String, Object?>) {
    return _freezeMap(value);
  }
  if (value is Map<Object?, Object?>) {
    return Map<Object?, Object?>.unmodifiable(
      value.map<Object?, Object?>(
        (key, nestedValue) =>
            MapEntry<Object?, Object?>(key, _freezeValue(nestedValue)),
      ),
    );
  }
  if (value is List<Object?>) {
    return List<Object?>.unmodifiable(value.map(_freezeValue));
  }
  return value;
}

bool _deepEquals(Object? a, Object? b) {
  if (identical(a, b)) {
    return true;
  }
  if (a is Map<Object?, Object?> && b is Map<Object?, Object?>) {
    if (a.length != b.length) {
      return false;
    }
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) ||
          !_deepEquals(entry.value, b[entry.key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List<Object?> && b is List<Object?>) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}

int _deepHash(Object? value) {
  if (value is Map<Object?, Object?>) {
    return Object.hashAllUnordered(
      value.entries.map(
        (entry) => Object.hash(entry.key, _deepHash(entry.value)),
      ),
    );
  }
  if (value is List<Object?>) {
    return Object.hashAll(value.map(_deepHash));
  }
  return value.hashCode;
}
