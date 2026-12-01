import 'package:fpdart/fpdart.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

import '../../../../core/error/failures.dart';
import '../entities/inspection.dart';

/// Domain contract for offline-first inspection persistence and sync.
abstract interface class InspectionRepository {
  /// Returns all locally cached inspections ordered by most recently updated.
  Future<Either<Failure, List<Inspection>>> getInspections();

  /// Optimistically saves [inspection] locally and enqueues an outbox mutation
  /// within the same SQLite transaction.
  Future<Either<Failure, Inspection>> saveInspection(Inspection inspection);

  /// Deletes the inspection [id] locally and enqueues a `DELETE` mutation.
  Future<Either<Failure, Unit>> deleteInspection(String id);

  /// Flushes pending outbox mutations via `SyncEngine`.
  Future<Either<Failure, SyncFlushResult>> syncPendingInspections();

  /// Requeues a dead-lettered mutation so it can be retried on the next flush.
  Future<Either<Failure, Unit>> retryDeadLetter(String mutationId);

  /// Lists all mutations currently isolated in `'dead_letter'`.
  Future<Either<Failure, List<SyncMutation>>> getDeadLetterMutations();

  /// Reactive stream of outbox synchronization status and counts.
  Stream<SyncEngineStatus> watchSyncStatus();
}
