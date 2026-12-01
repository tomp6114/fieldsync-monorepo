# offline_sync_queue

A crash-resilient, `sqflite`-backed **Transactional Outbox & Mutation Sync Engine** for offline-first Flutter applications.

## Features

- **Transactional Outbox (`MutationDao`):** Enqueue outbox mutations inside your own `sqflite` `Transaction` (`executor: txn`) so domain writes and sync intents commit or roll back atomically.
- **Crash Recovery:** `SyncEngine.initialize()` resets rows stranded in `'syncing'` after an unclean app kill back to `'pending'`.
- **Full-Jitter Exponential Backoff (`RetryPolicy`):** Overflow-safe delay calculation `random(0, min(maxDelay, baseDelay * 2^retryCount))`.
- **Conflict Resolution (`ConflictResolver`):** Built-in `LastWriteWinsConflictResolver` comparing UTC `updatedAt` and `clientVersion`, plus custom resolver interface.
- **Dead-Letter Isolation:** Permanent `4xx` responses or retries reaching `maxRetries` move to `'dead_letter'` without blocking healthy queued mutations, and support manual `requeueDeadLetter(id)`.
- **Single-Flight Concurrency Lock:** Concurrent `flush()` calls coalesce onto the active cycle while emitting live `SyncEngineStatus` updates on `statusStream`.

## Quick Start

```dart
final syncDb = await SyncDatabase.open();
final dao = MutationDao(syncDb.database);

final engine = SyncEngine(
  dao: dao,
  transport: myHttpSyncTransport,
  config: SyncConfig(maxRetries: 5, batchSize: 20),
);

await engine.initialize();
await engine.flush();
```
