import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/sync_mutation.dart';
import '../models/sync_result.dart';
import '../models/sync_status.dart';

/// Exhaustive decision produced by a [ConflictResolver] for a 409 conflict.
@immutable
sealed class ConflictResolution {
  const ConflictResolution();
}

/// Server state wins; local mutation is marked synced and server data may be
/// applied to the local cache.
@immutable
final class AcceptServerResolution extends ConflictResolution {
  const AcceptServerResolution({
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
    return other is AcceptServerResolution &&
        other.serverVersion == serverVersion &&
        other.serverUpdatedAt == serverUpdatedAt &&
        mapEquals(other.serverPayload, serverPayload);
  }

  @override
  int get hashCode =>
      Object.hash(serverVersion, serverUpdatedAt, _mapHash(serverPayload));
}

/// Client (or merged) state wins; re-queues [resolvedMutation] for retry.
@immutable
final class RetryWithClientResolution extends ConflictResolution {
  const RetryWithClientResolution({required this.resolvedMutation});

  final SyncMutation resolvedMutation;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is RetryWithClientResolution &&
        other.resolvedMutation == resolvedMutation;
  }

  @override
  int get hashCode => resolvedMutation.hashCode;
}

/// Unresolvable conflict; isolates the mutation into `'dead_letter'`.
@immutable
final class KeepDeadLetterResolution extends ConflictResolution {
  const KeepDeadLetterResolution({required this.reason});

  final String reason;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is KeepDeadLetterResolution && other.reason == reason;
  }

  @override
  int get hashCode => reason.hashCode;
}

/// Strategy contract for resolving HTTP 409 optimistic concurrency conflicts.
abstract interface class ConflictResolver {
  /// Decides how to reconcile [localMutation] with [conflict].
  Future<ConflictResolution> resolve({
    required SyncMutation localMutation,
    required SyncTransportConflict conflict,
  });
}

/// Default Last-Write-Wins strategy comparing `updatedAt` and `clientVersion`.
class LastWriteWinsConflictResolver implements ConflictResolver {
  const LastWriteWinsConflictResolver();

  @override
  Future<ConflictResolution> resolve({
    required SyncMutation localMutation,
    required SyncTransportConflict conflict,
  }) async {
    final localUpdatedAt = localMutation.updatedAt.toUtc();
    final serverUpdatedAt = conflict.serverUpdatedAt?.toUtc();

    final bool clientWins;
    if (serverUpdatedAt != null) {
      if (localUpdatedAt.isAfter(serverUpdatedAt)) {
        clientWins = true;
      } else if (serverUpdatedAt.isAfter(localUpdatedAt)) {
        clientWins = false;
      } else {
        clientWins = _localVersionExceedsServer(
          localVersion: localMutation.clientVersion,
          serverVersion: conflict.serverVersion,
        );
      }
    } else {
      clientWins = _localVersionExceedsServer(
        localVersion: localMutation.clientVersion,
        serverVersion: conflict.serverVersion,
      );
    }

    if (clientWins) {
      final nextVersion =
          math.max(localMutation.clientVersion, conflict.serverVersion ?? 0) +
          1;
      return RetryWithClientResolution(
        resolvedMutation: localMutation.copyWith(
          clientVersion: nextVersion,
          status: SyncStatus.pending,
          clearNextRetryAt: true,
          clearLastError: true,
        ),
      );
    }

    return AcceptServerResolution(
      serverVersion: conflict.serverVersion,
      serverUpdatedAt: conflict.serverUpdatedAt,
      serverPayload: conflict.serverPayload,
    );
  }

  bool _localVersionExceedsServer({
    required int localVersion,
    required int? serverVersion,
  }) {
    if (serverVersion == null) {
      return false;
    }
    return localVersion > serverVersion;
  }
}

int _mapHash(Map<String, Object?>? map) {
  if (map == null) {
    return null.hashCode;
  }
  return Object.hashAllUnordered(
    map.entries.map((entry) => Object.hash(entry.key, entry.value)),
  );
}
