/// Lifecycle states of a queued [SyncMutation] in the local SQLite outbox.
enum SyncStatus {
  /// Queued locally and eligible for the next sync flush.
  pending('pending'),

  /// Claimed by an active sync flush cycle.
  syncing('syncing'),

  /// Last attempt failed with a retryable error; awaiting `nextRetryAt`.
  failed('failed'),

  /// Exhausted retries or hit a permanent error; isolated from active queue.
  deadLetter('dead_letter'),

  /// Successfully acknowledged by the remote transport.
  synced('synced');

  const SyncStatus(this.dbValue);

  /// Persisted SQLite string representation.
  final String dbValue;

  /// Parses a SQLite status string into its corresponding [SyncStatus].
  static SyncStatus fromDbValue(String value) {
    for (final status in SyncStatus.values) {
      if (status.dbValue == value) {
        return status;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown SyncStatus');
  }
}
