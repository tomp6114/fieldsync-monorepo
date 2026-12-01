import 'package:fpdart/fpdart.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

import '../../../../core/error/failures.dart';
import '../repositories/inspection_repository.dart';

/// Triggers an outbox flush for pending inspection mutations.
class SyncPendingInspections {
  const SyncPendingInspections(this._repository);

  final InspectionRepository _repository;

  /// Executes the sync flush cycle.
  Future<Either<Failure, SyncFlushResult>> call() {
    return _repository.syncPendingInspections();
  }
}
