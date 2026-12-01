## 0.1.0

- Initial release of `offline_sync_queue`:
  - `SyncMutation`, `SyncConfig`, `SyncStatus`, `MutationOperation`, and sealed `SyncTransportResult`.
  - `RetryPolicy` with overflow-safe capped exponential backoff and full jitter.
  - `SyncDatabase` and `MutationDao` with composite status/retry index, FIFO atomic batch claiming, startup crash recovery, and dead-letter requeue.
  - `ConflictResolver` with default `LastWriteWinsConflictResolver`.
  - Single-flight `SyncEngine` with reactive `statusStream` and transition hooks.
