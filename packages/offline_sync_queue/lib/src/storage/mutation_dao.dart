import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../models/sync_mutation.dart';
import '../models/sync_status.dart';
import 'sync_database.dart';

/// Data Access Object for persisting and atomically transitioning outbox rows.
class MutationDao {
  MutationDao(this._db);

  final Database _db;

  /// Enqueues a [mutation] into `sync_mutations`.
  ///
  /// Pass an active [Transaction] via [executor] to commit local domain writes
  /// and outbox mutations atomically.
  Future<void> enqueue(
    SyncMutation mutation, {
    DatabaseExecutor? executor,
  }) async {
    final target = executor ?? _db;
    await target.insert(
      SyncDatabase.tableName,
      _toRow(mutation),
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
  }

  /// Fetches a single mutation by its UUID [id], or `null` if absent.
  Future<SyncMutation?> getById(String id) async {
    final rows = await _db.query(
      SyncDatabase.tableName,
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }
    return _fromRow(rows.first);
  }

  /// Returns all mutations currently in [status], ordered FIFO by `created_at`.
  Future<List<SyncMutation>> getByStatus(SyncStatus status) async {
    final rows = await _db.query(
      SyncDatabase.tableName,
      where: 'status = ?',
      whereArgs: <Object?>[status.dbValue],
      orderBy: 'created_at ASC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  /// Returns the row count for every [SyncStatus].
  Future<Map<SyncStatus, int>> countByStatus() async {
    final counts = <SyncStatus, int>{
      for (final status in SyncStatus.values) status: 0,
    };

    final rows = await _db.rawQuery(
      'SELECT status, COUNT(*) AS cnt FROM ${SyncDatabase.tableName} '
      'GROUP BY status',
    );

    for (final row in rows) {
      final rawStatus = _readString(row, 'status');
      final count = _readInt(row, 'cnt');
      counts[SyncStatus.fromDbValue(rawStatus)] = count;
    }
    return counts;
  }

  /// Returns `true` if at least one `pending` or due `failed` mutation exists.
  Future<bool> hasEligiblePending({DateTime? now}) async {
    final nowMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final rows = await _db.rawQuery(
      'SELECT 1 FROM ${SyncDatabase.tableName} '
      'WHERE (status = ?) OR '
      '(status = ? AND (next_retry_at IS NULL OR next_retry_at <= ?)) '
      'LIMIT 1',
      <Object?>[SyncStatus.pending.dbValue, SyncStatus.failed.dbValue, nowMs],
    );
    return rows.isNotEmpty;
  }

  /// Crash-recovery hook: resets any rows left in `'syncing'` back to `'pending'`.
  ///
  /// Returns the number of recovered rows.
  Future<int> recoverStuckSyncing({DateTime? now}) async {
    final nowMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    return _db.update(
      SyncDatabase.tableName,
      <String, Object?>{
        'status': SyncStatus.pending.dbValue,
        'updated_at': nowMs,
      },
      where: 'status = ?',
      whereArgs: <Object?>[SyncStatus.syncing.dbValue],
    );
  }

  /// Atomically claims up to [limit] eligible mutations in FIFO `created_at`
  /// order and transitions their status to `'syncing'`.
  Future<List<SyncMutation>> claimNextBatch({
    required int limit,
    DateTime? now,
  }) async {
    if (limit <= 0) {
      throw ArgumentError.value(limit, 'limit', 'Must be positive');
    }

    final claimTime = (now ?? DateTime.now()).toUtc();
    final nowMs = claimTime.millisecondsSinceEpoch;

    return _db.transaction((Transaction txn) async {
      final rows = await txn.query(
        SyncDatabase.tableName,
        where:
            '(status = ?) OR '
            '(status = ? AND (next_retry_at IS NULL OR next_retry_at <= ?))',
        whereArgs: <Object?>[
          SyncStatus.pending.dbValue,
          SyncStatus.failed.dbValue,
          nowMs,
        ],
        orderBy: 'created_at ASC',
        limit: limit,
      );

      if (rows.isEmpty) {
        return const <SyncMutation>[];
      }

      final claimed = rows.map(_fromRow).toList(growable: false);
      final ids = claimed.map((m) => m.id).toList(growable: false);
      final placeholders = List<String>.filled(ids.length, '?').join(', ');

      await txn.rawUpdate(
        'UPDATE ${SyncDatabase.tableName} '
        'SET status = ?, updated_at = ? '
        'WHERE id IN ($placeholders)',
        <Object?>[SyncStatus.syncing.dbValue, nowMs, ...ids],
      );

      return claimed
          .map(
            (m) => m.copyWith(status: SyncStatus.syncing, updatedAt: claimTime),
          )
          .toList(growable: false);
    });
  }

  /// Marks mutation [id] as successfully `'synced'`.
  Future<void> markSynced({required String id, DateTime? now}) async {
    final nowMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    await _db.update(
      SyncDatabase.tableName,
      <String, Object?>{
        'status': SyncStatus.synced.dbValue,
        'next_retry_at': null,
        'last_error': null,
        'updated_at': nowMs,
      },
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// Marks mutation [id] as `'failed'` with updated [retryCount] and backoff.
  Future<void> markFailed({
    required String id,
    required int retryCount,
    required DateTime nextRetryAt,
    required String error,
    DateTime? now,
  }) async {
    final nowMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    await _db.update(
      SyncDatabase.tableName,
      <String, Object?>{
        'status': SyncStatus.failed.dbValue,
        'retry_count': retryCount,
        'next_retry_at': nextRetryAt.toUtc().millisecondsSinceEpoch,
        'last_error': error,
        'updated_at': nowMs,
      },
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// Moves a poisoned or permanently failed mutation [id] to `'dead_letter'`.
  Future<void> markDeadLetter({
    required String id,
    required int retryCount,
    required String error,
    DateTime? now,
  }) async {
    final nowMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    await _db.update(
      SyncDatabase.tableName,
      <String, Object?>{
        'status': SyncStatus.deadLetter.dbValue,
        'retry_count': retryCount,
        'next_retry_at': null,
        'last_error': error,
        'updated_at': nowMs,
      },
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// Resets a `'dead_letter'` mutation [id] back to `'pending'` for manual retry.
  Future<void> requeueDeadLetter({required String id, DateTime? now}) async {
    final nowMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    await _db.update(
      SyncDatabase.tableName,
      <String, Object?>{
        'status': SyncStatus.pending.dbValue,
        'retry_count': 0,
        'next_retry_at': null,
        'last_error': null,
        'updated_at': nowMs,
      },
      where: 'id = ? AND status = ?',
      whereArgs: <Object?>[id, SyncStatus.deadLetter.dbValue],
    );
  }

  /// Persists conflict-resolved changes for [mutation] so it can be retried.
  Future<void> updateResolvedMutation(SyncMutation mutation) async {
    await _db.update(
      SyncDatabase.tableName,
      <String, Object?>{
        'payload': jsonEncode(mutation.payload),
        'client_version': mutation.clientVersion,
        'status': mutation.status.dbValue,
        'retry_count': mutation.retryCount,
        'next_retry_at': mutation.nextRetryAt?.toUtc().millisecondsSinceEpoch,
        'last_error': mutation.lastError,
        'updated_at': mutation.updatedAt.toUtc().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: <Object?>[mutation.id],
    );
  }

  Map<String, Object?> _toRow(SyncMutation mutation) {
    return <String, Object?>{
      'id': mutation.id,
      'entity_type': mutation.entityType,
      'entity_id': mutation.entityId,
      'operation': mutation.operation.dbValue,
      'payload': jsonEncode(mutation.payload),
      'client_version': mutation.clientVersion,
      'status': mutation.status.dbValue,
      'retry_count': mutation.retryCount,
      'next_retry_at': mutation.nextRetryAt?.toUtc().millisecondsSinceEpoch,
      'last_error': mutation.lastError,
      'created_at': mutation.createdAt.toUtc().millisecondsSinceEpoch,
      'updated_at': mutation.updatedAt.toUtc().millisecondsSinceEpoch,
    };
  }

  SyncMutation _fromRow(Map<String, Object?> row) {
    final nextRetryMs = _readNullableInt(row, 'next_retry_at');
    return SyncMutation(
      id: _readString(row, 'id'),
      entityType: _readString(row, 'entity_type'),
      entityId: _readString(row, 'entity_id'),
      operation: MutationOperation.fromDbValue(_readString(row, 'operation')),
      payload: _decodePayload(_readString(row, 'payload')),
      clientVersion: _readInt(row, 'client_version'),
      status: SyncStatus.fromDbValue(_readString(row, 'status')),
      retryCount: _readInt(row, 'retry_count'),
      nextRetryAt: nextRetryMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(nextRetryMs, isUtc: true),
      lastError: _readNullableString(row, 'last_error'),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        _readInt(row, 'created_at'),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        _readInt(row, 'updated_at'),
        isUtc: true,
      ),
    );
  }

  Map<String, Object?> _decodePayload(String rawJson) {
    final decoded = jsonDecode(rawJson) as Object?;
    if (decoded is! Map<Object?, Object?>) {
      throw FormatException(
        'Expected JSON object payload, got ${decoded.runtimeType}',
      );
    }
    return decoded.map<String, Object?>(
      (key, value) => MapEntry<String, Object?>(key.toString(), value),
    );
  }

  String _readString(Map<String, Object?> row, String column) {
    final value = row[column];
    if (value is String) {
      return value;
    }
    throw FormatException('Expected String for column "$column", got $value');
  }

  String? _readNullableString(Map<String, Object?> row, String column) {
    final value = row[column];
    if (value == null) {
      return null;
    }
    if (value is String) {
      return value;
    }
    throw FormatException('Expected String? for column "$column", got $value');
  }

  int _readInt(Map<String, Object?> row, String column) {
    final value = row[column];
    if (value is int) {
      return value;
    }
    throw FormatException('Expected int for column "$column", got $value');
  }

  int? _readNullableInt(Map<String, Object?> row, String column) {
    final value = row[column];
    if (value == null) {
      return null;
    }
    if (value is int) {
      return value;
    }
    throw FormatException('Expected int? for column "$column", got $value');
  }
}
