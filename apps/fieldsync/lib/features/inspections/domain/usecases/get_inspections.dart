import 'package:fpdart/fpdart.dart';

import '../../../../core/error/failures.dart';
import '../entities/inspection.dart';
import '../repositories/inspection_repository.dart';

/// Retrieves locally cached inspections (offline-first).
class GetInspections {
  const GetInspections(this._repository);

  final InspectionRepository _repository;

  /// Executes the use case.
  Future<Either<Failure, List<Inspection>>> call() {
    return _repository.getInspections();
  }
}
