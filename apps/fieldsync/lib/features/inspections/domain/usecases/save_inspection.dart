import 'package:fpdart/fpdart.dart';

import '../../../../core/error/failures.dart';
import '../entities/inspection.dart';
import '../repositories/inspection_repository.dart';

/// Validates and optimistically saves an [Inspection] to the local cache and
/// transactional outbox.
class SaveInspection {
  const SaveInspection(this._repository);

  final InspectionRepository _repository;

  /// Validates [inspection] fields and delegates persistence to the repository.
  Future<Either<Failure, Inspection>> call(Inspection inspection) async {
    if (inspection.title.trim().isEmpty) {
      return const Left<Failure, Inspection>(
        ValidationFailure('Inspection title cannot be empty.'),
      );
    }
    if (inspection.siteCode.trim().isEmpty) {
      return const Left<Failure, Inspection>(
        ValidationFailure('Site code cannot be empty.'),
      );
    }
    return _repository.saveInspection(inspection);
  }
}
