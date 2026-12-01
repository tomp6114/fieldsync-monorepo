import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../models/sync_config.dart';
import '../models/sync_mutation.dart';
import '../models/sync_result.dart';
import '../models/sync_status.dart';
import '../storage/mutation_dao.dart';
import '../transport/sync_transport.dart';
import 'conflict_resolver.dart';
import 'retry_policy.dart';

/// Execution phase of [SyncEngine].
enum SyncEnginePhase { idle, syncing }

/// Reactive snapshot emitted on [SyncEngine.statusStream].
@immutable
class SyncEngineStatus {
  const SyncEngineStatus({
    required this.phase,
    required this.counts,
    required this.updatedAt,
    this.lastFlushResult,
  });

  final SyncEnginePhase phase;
  final Map<SyncStatus, int> counts;
  final SyncFlushResult? lastFlushResult;
  final DateTime updatedAt;

  /// Whether a flush cycle is currently active.
  bool get isSyncing => phase == SyncEnginePhase.syncing;

  /// Number of mutations waiting in `'pending'`.
  int get pendingCount => counts[SyncStatus.pending] ?? 0;

  /// Number of mutations currently `'failed'` awaiting backoff.
  int get failedCount => counts[SyncStatus.failed] ?? 0;

  /// Number of mutations isolated in `'dead_letter'`.
  int get deadLetterCount => counts[SyncStatus.deadLetter] ?? 0;

  /// Number of mutations recorded as `'synced'`.
  int get syncedCount => counts[SyncStatus.synced] ?? 0;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is SyncEngineStatus &&
        other.phase == phase &&
        mapEquals(other.counts, counts) &&
        other.lastFlushResult == lastFlushResult &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    phase,
    Object.hashAllUnordered(
      counts.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    lastFlushResult,
    updatedAt,
  );
}

/// Callback invoked whenever a mutation settles or transitions terminal state.
typedef MutationTransitionCallback =
    Future<void> Function(
      SyncMutation mutation,
      SyncStatus newStatus,
      SyncTransportResult? result,
    );

/// Crash-resilient, single-flight outbox processor backed by [MutationDao].
class SyncEngine {
  SyncEngine({
    required MutationDao dao,
    required SyncTransport transport,
    SyncConfig? config,
    RetryPolicy? retryPolicy,
    ConflictResolver? conflictResolver,
    DateTime Function()? clock,
    MutationTransitionCallback? onMutationTransition,
  }) : _dao = dao,
       _transport = transport,
       _config = config ?? SyncConfig(),
       _conflictResolver =
           conflictResolver ?? const LastWriteWinsConflictResolver(),
       _clock = clock ?? _defaultUtcClock,
       _onMutationTransition = onMutationTransition {
    _retryPolicy = retryPolicy ?? RetryPolicy(config: _config);
    _currentStatus = SyncEngineStatus(
      phase: SyncEnginePhase.idle,
      counts: const <SyncStatus, int>{},
      updatedAt: _clock().toUtc(),
    );
  }

  final MutationDao _dao;
  final SyncTransport _transport;
  final SyncConfig _config;
  late final RetryPolicy _retryPolicy;
  final ConflictResolver _conflictResolver;
  final DateTime Function() _clock;
  final MutationTransitionCallback? _onMutationTransition;

  final StreamController<SyncEngineStatus> _statusController =
      StreamController<SyncEngineStatus>.broadcast();

  late SyncEngineStatus _currentStatus;
  Future<SyncFlushResult>? _inFlightFlush;

  /// Broadcast stream of queue phase and status counts.
  Stream<SyncEngineStatus> get statusStream => _statusController.stream;

  /// Most recently computed [SyncEngineStatus].
  SyncEngineStatus get currentStatus => _currentStatus;

  /// Recovers any mutations left in `'syncing'` after an unclean termination
  /// and emits the initial [SyncEngineStatus].
  Future<SyncEngineStatus> initialize() async {
    await _dao.recoverStuckSyncing(now: _clock());
    return _refreshAndEmitStatus(SyncEnginePhase.idle);
  }

  /// Recomputes queue counts from storage and emits the latest status.
  Future<SyncEngineStatus> refreshStatus() {
    return _refreshAndEmitStatus(
      _inFlightFlush != null ? SyncEnginePhase.syncing : SyncEnginePhase.idle,
    );
  }

  /// Enqueues [mutation] (optionally inside a caller-owned [executor]
  /// transaction) and emits updated queue counts.
  Future<void> enqueue(
    SyncMutation mutation, {
    DatabaseExecutor? executor,
  }) async {
    await _dao.enqueue(mutation, executor: executor);
    await _refreshAndEmitStatus(
      _inFlightFlush != null ? SyncEnginePhase.syncing : SyncEnginePhase.idle,
    );
  }

  /// Resets a `'dead_letter'` mutation back to `'pending'` and emits updated
  /// queue counts.
  Future<void> requeueDeadLetter(String id) async {
    await _dao.requeueDeadLetter(id: id, now: _clock());
    await _refreshAndEmitStatus(
      _inFlightFlush != null ? SyncEnginePhase.syncing : SyncEnginePhase.idle,
    );
  }

  /// Processes up to `config.batchSize` eligible mutations FIFO.
  ///
  /// Concurrent calls coalesce onto the active in-flight flush cycle.
  Future<SyncFlushResult> flush() {
    final active = _inFlightFlush;
    if (active != null) {
      return active;
    }

    final future = _runFlush();
    _inFlightFlush = future;
    return future;
  }

  /// Releases stream resources.
  Future<void> dispose() => _statusController.close();

  Future<SyncFlushResult> _runFlush() async {
    SyncFlushResult? lastResult;
    try {
      await _refreshAndEmitStatus(SyncEnginePhase.syncing);

      final batch = await _dao.claimNextBatch(
        limit: _config.batchSize,
        now: _clock(),
      );

      var succeeded = 0;
      var retried = 0;
      var conflicted = 0;
      var deadLettered = 0;

      for (final mutation in batch) {
        final outcome = await _processMutation(mutation);
        switch (outcome) {
          case _MutationOutcome.succeeded:
            succeeded++;
          case _MutationOutcome.retried:
            retried++;
          case _MutationOutcome.conflicted:
            conflicted++;
          case _MutationOutcome.deadLettered:
            deadLettered++;
        }
      }

      final hasMore = await _dao.hasEligiblePending(now: _clock());
      lastResult = SyncFlushResult(
        processed: batch.length,
        succeeded: succeeded,
        retried: retried,
        conflicted: conflicted,
        deadLettered: deadLettered,
        hasMore: hasMore,
      );
      return lastResult;
    } finally {
      _inFlightFlush = null;
      await _refreshAndEmitStatus(
        SyncEnginePhase.idle,
        lastFlushResult: lastResult,
      );
    }
  }

  Future<_MutationOutcome> _processMutation(SyncMutation mutation) async {
    final SyncTransportResult result;
    try {
      result = await _transport.execute(mutation);
    } on Object catch (error) {
      return _handleRetryableFailure(
        mutation: mutation,
        errorMessage: error.toString(),
      );
    }

    switch (result) {
      case SyncTransportSuccess():
        await _dao.markSynced(id: mutation.id, now: _clock());
        await _notifyTransition(mutation, SyncStatus.synced, result);
        return _MutationOutcome.succeeded;

      case SyncTransportRetryableFailure(:final message):
        return _handleRetryableFailure(
          mutation: mutation,
          errorMessage: message,
          transportResult: result,
        );

      case SyncTransportPermanentFailure(:final message):
        await _dao.markDeadLetter(
          id: mutation.id,
          retryCount: mutation.retryCount,
          error: message,
          now: _clock(),
        );
        await _notifyTransition(mutation, SyncStatus.deadLetter, result);
        return _MutationOutcome.deadLettered;

      case SyncTransportConflict():
        return _handleConflict(mutation: mutation, conflict: result);
    }
  }

  Future<_MutationOutcome> _handleRetryableFailure({
    required SyncMutation mutation,
    required String errorMessage,
    SyncTransportResult? transportResult,
  }) async {
    final nextRetryCount = mutation.retryCount + 1;
    final now = _clock();

    if (_retryPolicy.shouldMoveToDeadLetter(nextRetryCount)) {
      await _dao.markDeadLetter(
        id: mutation.id,
        retryCount: nextRetryCount,
        error: errorMessage,
        now: now,
      );
      await _notifyTransition(mutation, SyncStatus.deadLetter, transportResult);
      return _MutationOutcome.deadLettered;
    }

    final nextRetryAt = _retryPolicy.computeNextRetryAt(
      retryCount: mutation.retryCount,
      now: now,
    );
    await _dao.markFailed(
      id: mutation.id,
      retryCount: nextRetryCount,
      nextRetryAt: nextRetryAt,
      error: errorMessage,
      now: now,
    );
    await _notifyTransition(mutation, SyncStatus.failed, transportResult);
    return _MutationOutcome.retried;
  }

  Future<_MutationOutcome> _handleConflict({
    required SyncMutation mutation,
    required SyncTransportConflict conflict,
  }) async {
    final resolution = await _conflictResolver.resolve(
      localMutation: mutation,
      conflict: conflict,
    );
    final now = _clock();

    switch (resolution) {
      case AcceptServerResolution():
        await _dao.markSynced(id: mutation.id, now: now);
        await _notifyTransition(mutation, SyncStatus.synced, conflict);
        return _MutationOutcome.conflicted;

      case RetryWithClientResolution(:final resolvedMutation):
        final updated = resolvedMutation.copyWith(
          status: SyncStatus.pending,
          clearNextRetryAt: true,
          clearLastError: true,
          updatedAt: now,
        );
        await _dao.updateResolvedMutation(updated);
        await _notifyTransition(updated, SyncStatus.pending, conflict);
        return _MutationOutcome.conflicted;

      case KeepDeadLetterResolution(:final reason):
        await _dao.markDeadLetter(
          id: mutation.id,
          retryCount: mutation.retryCount,
          error: reason,
          now: now,
        );
        await _notifyTransition(mutation, SyncStatus.deadLetter, conflict);
        return _MutationOutcome.deadLettered;
    }
  }

  Future<void> _notifyTransition(
    SyncMutation mutation,
    SyncStatus newStatus,
    SyncTransportResult? result,
  ) async {
    final callback = _onMutationTransition;
    if (callback != null) {
      await callback(mutation, newStatus, result);
    }
  }

  Future<SyncEngineStatus> _refreshAndEmitStatus(
    SyncEnginePhase phase, {
    SyncFlushResult? lastFlushResult,
  }) async {
    final counts = await _dao.countByStatus();
    final status = SyncEngineStatus(
      phase: phase,
      counts: Map<SyncStatus, int>.unmodifiable(counts),
      lastFlushResult: lastFlushResult ?? _currentStatus.lastFlushResult,
      updatedAt: _clock().toUtc(),
    );
    _currentStatus = status;
    if (!_statusController.isClosed) {
      _statusController.add(status);
    }
    return status;
  }

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();
}

enum _MutationOutcome { succeeded, retried, conflicted, deadLettered }
