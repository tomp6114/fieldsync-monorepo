import 'package:equatable/equatable.dart';

/// Base failure type returned across domain and repository boundaries via
/// `Either<Failure, T>`.
sealed class Failure extends Equatable {
  const Failure(this.message);

  /// Human-readable diagnostic description.
  final String message;

  @override
  List<Object?> get props => <Object?>[message];
}

/// Local SQLite persistence failure.
final class DatabaseFailure extends Failure {
  const DatabaseFailure(super.message);
}

/// Remote transport or HTTP communication failure.
final class NetworkFailure extends Failure {
  const NetworkFailure(super.message, {this.statusCode});

  final int? statusCode;

  @override
  List<Object?> get props => <Object?>[message, statusCode];
}

/// Domain input validation failure.
final class ValidationFailure extends Failure {
  const ValidationFailure(super.message);
}

/// Outbox synchronization failure.
final class SyncFailure extends Failure {
  const SyncFailure(super.message);
}

/// Requested entity does not exist locally.
final class NotFoundFailure extends Failure {
  const NotFoundFailure(super.message);
}

/// Fallback for unexpected errors.
final class UnexpectedFailure extends Failure {
  const UnexpectedFailure(super.message);
}
