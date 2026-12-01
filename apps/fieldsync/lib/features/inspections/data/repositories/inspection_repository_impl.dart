import 'package:fpdart/fpdart.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/error/failures.dart';
import '../../domain/entities/inspection.dart';
import '../../domain/repositories/inspection_repository.dart';
import '../datasources/inspection_local_ds.dart';
import '../models/inspection_model.dart';

/// Offline-first [InspectionRepository] coordinating the local `inspections`
/// cache with the `offline_sync_queue` transactional outbox.
class InspectionRepositoryImpl implements InspectionRepository {
  InspectionRepositoryImpl({
    required InspectionLocalDataSource localDataSource,
    required MutationDao mutationDao,
    required SyncEngine syncEngine,
    Uuid? uuid,
    DateTime Function()? clock,
  }) : _localDataSource = localDataSource,
       _mutationDao = mutationDao,
       _syncEngine = syncEngine,
       _uuid = uuid ?? const Uuid(),
       _clock = clock ?? _defaultUtcClock;

  static const String entityType = 'inspection';

  final InspectionLocalDataSource _localDataSource;
  final MutationDao _mutationDao;
  final SyncEngine _syncEngine;
  final Uuid _uuid;
  final DateTime Function() _clock;

  @override
  Future<Either<Failure, List<Inspection>>> getInspections() async {
    try {
      final models = await _localDataSource.getAll();
      return Right<Failure, List<Inspection>>(models);
    } on Object catch (error) {
      return Left<Failure, List<Inspection>>(
        DatabaseFailure('Failed to load inspections: $error'),
      );
    }
  }

  @override
  Future<Either<Failure, Inspection>> saveInspection(
    Inspection inspection,
  ) async {
    try {
      final now = _clock().toUtc();
      final saved = await _localDataSource.runInTransaction((
        Transaction txn,
      ) async {
        final existing = await _localDataSource.getById(
          inspection.id,
          executor: txn,
        );
        final operation = existing == null
            ? MutationOperation.create
            : MutationOperation.update;
        final nextVersion = existing == null
            ? inspection.version
            : existing.version + 1;

        final model = InspectionModel(
          id: inspection.id,
          title: inspection.title.trim(),
          siteCode: inspection.siteCode.trim(),
          notes: inspection.notes.trim(),
          status: inspection.status,
          syncState: InspectionSyncState.pendingSync,
          version: nextVersion,
          updatedAt: now,
        );

        await _localDataSource.upsert(model, executor: txn);

        final mutation = SyncMutation(
          id: _uuid.v4(),
          entityType: entityType,
          entityId: model.id,
          operation: operation,
          payload: model.toMutationPayload(),
          clientVersion: model.version,
          status: SyncStatus.pending,
          createdAt: now,
          updatedAt: now,
        );
        await _mutationDao.enqueue(mutation, executor: txn);

        return model;
      });

      await _syncEngine.refreshStatus();
      return Right<Failure, Inspection>(saved);
    } on Object catch (error) {
      return Left<Failure, Inspection>(
        DatabaseFailure('Failed to save inspection: $error'),
      );
    }
  }

  @override
  Future<Either<Failure, Unit>> deleteInspection(String id) async {
    try {
      final now = _clock().toUtc();
      final deleted = await _localDataSource.runInTransaction((
        Transaction txn,
      ) async {
        final existing = await _localDataSource.getById(id, executor: txn);
        if (existing == null) {
          return false;
        }
        await _localDataSource.deleteById(id, executor: txn);

        final mutation = SyncMutation(
          id: _uuid.v4(),
          entityType: entityType,
          entityId: id,
          operation: MutationOperation.delete,
          payload: <String, Object?>{'id': id},
          clientVersion: existing.version,
          status: SyncStatus.pending,
          createdAt: now,
          updatedAt: now,
        );
        await _mutationDao.enqueue(mutation, executor: txn);
        return true;
      });

      if (!deleted) {
        return Left<Failure, Unit>(NotFoundFailure('Inspection $id not found'));
      }

      await _syncEngine.refreshStatus();
      return const Right<Failure, Unit>(unit);
    } on Object catch (error) {
      return Left<Failure, Unit>(
        DatabaseFailure('Failed to delete inspection: $error'),
      );
    }
  }

  @override
  Future<Either<Failure, SyncFlushResult>> syncPendingInspections() async {
    try {
      final result = await _syncEngine.flush();
      return Right<Failure, SyncFlushResult>(result);
    } on Object catch (error) {
      return Left<Failure, SyncFlushResult>(
        SyncFailure('Sync flush failed: $error'),
      );
    }
  }

  @override
  Future<Either<Failure, Unit>> retryDeadLetter(String mutationId) async {
    try {
      final mutation = await _mutationDao.getById(mutationId);
      if (mutation == null) {
        return Left<Failure, Unit>(
          NotFoundFailure('Dead-letter mutation $mutationId not found'),
        );
      }

      await _syncEngine.requeueDeadLetter(mutationId);

      final local = await _localDataSource.getById(mutation.entityId);
      if (local != null) {
        await _localDataSource.updateSyncState(
          id: local.id,
          syncState: InspectionSyncState.pendingSync,
        );
      }

      return const Right<Failure, Unit>(unit);
    } on Object catch (error) {
      return Left<Failure, Unit>(
        SyncFailure('Failed to requeue dead-letter mutation: $error'),
      );
    }
  }

  @override
  Future<Either<Failure, List<SyncMutation>>> getDeadLetterMutations() async {
    try {
      final items = await _mutationDao.getByStatus(SyncStatus.deadLetter);
      return Right<Failure, List<SyncMutation>>(items);
    } on Object catch (error) {
      return Left<Failure, List<SyncMutation>>(
        DatabaseFailure('Failed to load dead-letter mutations: $error'),
      );
    }
  }

  @override
  Stream<SyncEngineStatus> watchSyncStatus() => _syncEngine.statusStream;

  /// Reconciles local `inspections.sync_state` when [SyncEngine] settles or
  /// transitions an outbox mutation.
  Future<void> handleMutationTransition(
    SyncMutation mutation,
    SyncStatus newStatus,
    SyncTransportResult? result,
  ) async {
    if (mutation.entityType != entityType) {
      return;
    }
    if (mutation.operation == MutationOperation.delete &&
        newStatus == SyncStatus.synced) {
      return;
    }

    final existing = await _localDataSource.getById(mutation.entityId);
    if (existing == null) {
      return;
    }

    switch (newStatus) {
      case SyncStatus.synced:
        final serverVersion = switch (result) {
          SyncTransportSuccess(:final serverVersion) => serverVersion,
          SyncTransportConflict(:final serverVersion) => serverVersion,
          _ => null,
        };
        final serverUpdatedAt = switch (result) {
          SyncTransportSuccess(:final serverUpdatedAt) => serverUpdatedAt,
          SyncTransportConflict(:final serverUpdatedAt) => serverUpdatedAt,
          _ => null,
        };
        final serverPayload = switch (result) {
          SyncTransportSuccess(:final serverPayload) => serverPayload,
          SyncTransportConflict(:final serverPayload) => serverPayload,
          _ => null,
        };

        if (result is SyncTransportConflict && serverPayload != null) {
          final merged = existing.copyWith(
            title: (serverPayload['title'] as String?) ?? existing.title,
            siteCode:
                (serverPayload['site_code'] as String?) ?? existing.siteCode,
            notes: (serverPayload['notes'] as String?) ?? existing.notes,
            syncState: InspectionSyncState.synced,
            version: serverVersion ?? existing.version,
            updatedAt: serverUpdatedAt ?? existing.updatedAt,
          );
          await _localDataSource.upsert(InspectionModel.fromEntity(merged));
        } else {
          await _localDataSource.updateSyncState(
            id: existing.id,
            syncState: InspectionSyncState.synced,
            version: serverVersion,
            updatedAt: serverUpdatedAt,
          );
        }

      case SyncStatus.deadLetter:
        await _localDataSource.updateSyncState(
          id: existing.id,
          syncState: InspectionSyncState.deadLetter,
        );

      case SyncStatus.pending:
        await _localDataSource.updateSyncState(
          id: existing.id,
          syncState: InspectionSyncState.conflict,
          version: mutation.clientVersion,
        );

      case SyncStatus.failed:
      case SyncStatus.syncing:
        break;
    }
  }

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();
}
