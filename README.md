# FieldSync & `offline_sync_queue` Monorepo

An offline-first **Field Inspection & Delivery Operations** Flutter monorepo backed by a crash-resilient, `sqflite` **Transactional Outbox & Mutation Sync Engine**, Feature-First Clean Architecture, custom Kotlin/Swift Platform Channels, and `Isolate.run()` bulk JSON processing.

---

## Monorepo Layout

```text
fieldsync-monorepo/
├── .github/workflows/ci.yml          # Format, analyze, coverage gate (85%+), APK build
├── packages/
│   └── offline_sync_queue/           # Standalone transactional outbox & sync engine package
└── apps/
    └── fieldsync/                    # Offline-first Flutter demo application
```

---

## Architecture Overview

```mermaid
flowchart LR
    UI["InspectionListPage / FormPage"] --> BLoC["InspectionBloc (flutter_bloc)"]
    BLoC --> UC["UseCases (Get / Save / Sync)"]
    UC --> Repo["InspectionRepositoryImpl (fpdart Either)"]
    Repo -->|Single SQLite Transaction| LocalDB[("SQLite: inspections + sync_mutations")]
    Repo --> Engine["SyncEngine (Single-Flight Lock)"]
    Engine --> DAO["MutationDao"]
    DAO --> LocalDB
    Engine --> Resolver["ConflictResolver (LWW)"]
    Engine --> Transport["DioSyncTransport (Idempotency-Key)"]
    Telemetry["DeviceTelemetryChannel (EventChannel)"] --> BLoC
    BLoC --> BgSync["BackgroundSyncChannel (WorkManager)"]
```

### Transactional Outbox & Crash Recovery Flow

```mermaid
sequenceDiagram
    participant User
    participant Repo as InspectionRepositoryImpl
    participant DB as SQLite (inspections + sync_mutations)
    participant Engine as SyncEngine
    participant API as Remote API

    User->>Repo: saveInspection(inspection)
    Repo->>DB: BEGIN TRANSACTION
    Repo->>DB: UPSERT inspections (sync_state = 'pending_sync')
    Repo->>DB: INSERT sync_mutations (status = 'pending', id = UUIDv4)
    Repo->>DB: COMMIT
    Repo-->>User: Right(savedInspection) (Optimistic UI)

    Note over Engine,DB: On app boot - recoverStuckSyncing() resets 'syncing' to 'pending'
    Engine->>DB: claimNextBatch(limit, now) -> 'syncing'
    Engine->>API: POST/PUT/DELETE (Idempotency-Key: mutation.id)
    alt 2xx Success
        Engine->>DB: markSynced() & update inspections.sync_state = 'synced'
    else 5xx / Timeout / Socket Error
        Engine->>DB: markFailed(nextRetryAt = full-jitter exponential backoff)
    else 409 Conflict
        Engine->>Engine: ConflictResolver.resolve() (Last-Write-Wins)
    else Permanent 4xx or retry_count >= maxRetries
        Engine->>DB: markDeadLetter() (isolated, never blocks queue)
    end
```

---

## Core Engineering Highlights

### 1. `packages/offline_sync_queue`
- **Crash Recovery:** `SyncEngine.initialize()` atomically resets rows left in `'syncing'` back to `'pending'` after mid-flight process termination.
- **Idempotency:** Every mutation carries its client-generated UUID v4 (`SyncMutation.id`) as the `Idempotency-Key` header.
- **Retry Policy:** Overflow-safe capped exponential backoff with full jitter:
  $$\text{delay} = \text{random}\left(0,\ \min(\text{maxDelay},\ \text{baseDelay} \times 2^{\text{retryCount}})\right)$$
- **Poison Pill Isolation:** Permanent `4xx` errors (`400`, `403`, `422`) or mutations exceeding `maxRetries` transition to `'dead_letter'` and can be manually requeued from the UI.
- **Single-Flight Lock:** Concurrent `SyncEngine.flush()` invocations coalesce onto the active flush cycle.

### 2. Custom Native Platform Channels (Zero Wrapper Plugins)
No `connectivity_plus`, `battery_plus`, or `workmanager` dependencies from `pub.dev`:
- **`EventChannel` (`com.fieldsync/device_telemetry`)**:
  - **Android (Kotlin):** `ConnectivityManager.NetworkCallback` + `BatteryManager` `BroadcastReceiver`.
  - **iOS (Swift):** `NWPathMonitor` + `UIDevice` battery level/state notifications.
  - **Policy:** Auto-sync executes only when `isConnected && !isLowBattery` (with optional `"Wi-Fi Only"` unmetered enforcement).
- **`MethodChannel` (`com.fieldsync/background_sync`)**:
  - **Android (Kotlin):** Enqueues a `WorkManager` `OneTimeWorkRequest` with `NetworkType.CONNECTED` and `ExistingWorkPolicy.KEEP` under tag `fieldsync_outbox_flush`.

### 3. Off-Main-Thread Bulk Parsing (`Isolate.run()`) & DevTools Benchmarks
`IsolateInspectionParser` in `apps/fieldsync/lib/core/utils/isolate_parser.dart` generates 10,000 mock inspection JSON records and parses them off the UI thread via `Isolate.run()`, keeping UI frame times under the 16 ms / 60 FPS budget.

Run the benchmark unit tests:
```powershell
cd apps\fieldsync
flutter test test\core\utils\isolate_parser_test.dart
```

#### DevTools Profiling Screenshots
Capture and add your local Flutter DevTools screenshots here after profiling `IsolateInspectionParser.benchmarkBulkSeed()` on a physical device or profile build:
- `docs/devtools_cpu_profiler.png` — *CPU Profiler flame chart confirming JSON decoding & hydration off the UI thread*
- `docs/devtools_frame_rendering.png` — *Flutter Performance / Frame Rendering chart (< 16 ms per frame)*

---

## Local Verification & Testing

```powershell
# 1. Verify offline_sync_queue package
cd packages\offline_sync_queue
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze --fatal-infos
flutter test --coverage

# 2. Verify fieldsync app
cd ..\..\apps\fieldsync
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze --fatal-infos
flutter test --coverage

# 3. Run end-to-end integration test (with an Android emulator / iOS simulator attached)
flutter test integration_test/offline_sync_flow_test.dart
```
