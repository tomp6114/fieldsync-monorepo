import '../models/sync_mutation.dart';
import '../models/sync_result.dart';

/// HTTP/transport-agnostic executor for a single outbox [SyncMutation].
///
/// Implementations are responsible for attaching [SyncMutation.id] as the
/// `Idempotency-Key` header and classifying responses into
/// [SyncTransportResult] variants:
/// - 2xx → [SyncTransportSuccess]
/// - 5xx / timeout / socket error → [SyncTransportRetryableFailure]
/// - 409 Conflict → [SyncTransportConflict]
/// - Permanent 4xx (e.g., 400, 403, 422) → [SyncTransportPermanentFailure]
abstract interface class SyncTransport {
  /// Executes [mutation] against the remote backend.
  Future<SyncTransportResult> execute(SyncMutation mutation);
}
