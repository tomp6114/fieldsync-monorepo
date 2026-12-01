import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/sqlite_test_harness.dart';

class _MockSyncTransport extends Mock implements SyncTransport {}

class _MockConflictResolver extends Mock implements ConflictResolver {}

void main() {
  setUpAll(() {
    final fallbackTime = DateTime.utc(2026, 12);
    registerFallbackValue(
      SyncMutation(
        id: 'fallback',
        entityType: 'inspection',
        entityId: 'fallback-entity',
        operation: MutationOperation.create,
        payload: const <String, Object?>{},
        clientVersion: 1,
        status: SyncStatus.pending,
        createdAt: fallbackTime,
        updatedAt: fallbackTime,
      ),
    );
    registerFallbackValue(const SyncTransportConflict(message: 'fallback'));
  });

  group('SyncEngine', () {
    late Database db;
    late MutationDao dao;
    late _MockSyncTransport transport;
    late DateTime now;

    SyncMutation makeMutation({
      required String id,
      int secondsOffset = 0,
      SyncStatus status = SyncStatus.pending,
      int retryCount = 0,
      int clientVersion = 1,
    }) {
      final timestamp = now.add(Duration(seconds: secondsOffset));
      return SyncMutation(
        id: id,
        entityType: 'inspection',
        entityId: 'insp-$id',
        operation: MutationOperation.create,
        payload: <String, Object?>{'title': 'Item $id'},
        clientVersion: clientVersion,
        status: status,
        retryCount: retryCount,
        createdAt: timestamp,
        updatedAt: timestamp,
      );
    }

    SyncEngine createEngine({
      SyncConfig? config,
      ConflictResolver? conflictResolver,
      Future<void> Function(
        SyncMutation mutation,
        SyncStatus newStatus,
        SyncTransportResult? result,
      )?
      onMutationTransition,
    }) {
      return SyncEngine(
        dao: dao,
        transport: transport,
        config: config,
        conflictResolver: conflictResolver,
        clock: () => now,
        onMutationTransition: onMutationTransition,
      );
    }

    setUp(() async {
      now = DateTime.utc(2026, 12, 1, 12);
      db = await openInMemorySyncTestDb(
        onCreate: (Database database, int version) async {
          await SyncDatabase.createSchema(database);
        },
      );
      dao = MutationDao(db);
      transport = _MockSyncTransport();
    });

    tearDown(() async {
      if (db.isOpen) {
        await db.close();
      }
    });

    test(
      'initialize recovers stuck syncing rows and emits initial status',
      () async {
        await dao.enqueue(
          makeMutation(id: 'stuck-1', status: SyncStatus.syncing),
        );
        await dao.enqueue(makeMutation(id: 'pending-1'));

        final engine = createEngine();
        addTearDown(engine.dispose);

        final emitted = <SyncEngineStatus>[];
        final sub = engine.statusStream.listen(emitted.add);
        addTearDown(sub.cancel);

        final status = await engine.initialize();
        await pumpEventQueue();

        expect(status.phase, equals(SyncEnginePhase.idle));
        expect(status.pendingCount, equals(2));
        expect(status.counts[SyncStatus.syncing], equals(0));
        expect(emitted, contains(status));
      },
    );

    test('flush processes batch FIFO and marks 2xx mutations synced', () async {
      when(
        () => transport.execute(any()),
      ).thenAnswer((_) async => const SyncTransportSuccess(serverVersion: 2));

      final transitions = <(String, SyncStatus)>[];
      final hookedEngine = createEngine(
        onMutationTransition: (mutation, status, result) async {
          transitions.add((mutation.id, status));
        },
      );
      addTearDown(hookedEngine.dispose);

      await hookedEngine.enqueue(makeMutation(id: 'm1', secondsOffset: 1));
      await hookedEngine.enqueue(makeMutation(id: 'm2', secondsOffset: 2));

      final result = await hookedEngine.flush();

      expect(
        result,
        equals(
          const SyncFlushResult(
            processed: 2,
            succeeded: 2,
            retried: 0,
            conflicted: 0,
            deadLettered: 0,
            hasMore: false,
          ),
        ),
      );
      expect((await dao.getById('m1'))?.status, equals(SyncStatus.synced));
      expect((await dao.getById('m2'))?.status, equals(SyncStatus.synced));
      expect(
        transitions,
        equals(<(String, SyncStatus)>[
          ('m1', SyncStatus.synced),
          ('m2', SyncStatus.synced),
        ]),
      );
    });

    test(
      'retryable 5xx and thrown exceptions backoff and eventually dead-letter',
      () async {
        final engine = createEngine(
          config: SyncConfig(
            maxRetries: 2,
            baseDelay: Duration.zero,
            maxDelay: Duration.zero,
          ),
        );
        addTearDown(engine.dispose);

        await engine.enqueue(makeMutation(id: 'flaky'));

        when(() => transport.execute(any())).thenAnswer(
          (_) async => const SyncTransportRetryableFailure(
            message: '503 Service Unavailable',
            statusCode: 503,
          ),
        );

        final firstFlush = await engine.flush();
        expect(firstFlush.retried, equals(1));
        expect(firstFlush.deadLettered, equals(0));

        final afterFirst = await dao.getById('flaky');
        expect(afterFirst?.status, equals(SyncStatus.failed));
        expect(afterFirst?.retryCount, equals(1));
        expect(afterFirst?.lastError, equals('503 Service Unavailable'));

        when(
          () => transport.execute(any()),
        ).thenThrow(TimeoutException('Socket timed out'));

        final secondFlush = await engine.flush();
        expect(secondFlush.retried, equals(0));
        expect(secondFlush.deadLettered, equals(1));

        final afterSecond = await dao.getById('flaky');
        expect(afterSecond?.status, equals(SyncStatus.deadLetter));
        expect(afterSecond?.retryCount, equals(2));
      },
    );

    test(
      'permanent 4xx dead-letters immediately without blocking later items',
      () async {
        final engine = createEngine();
        addTearDown(engine.dispose);

        await engine.enqueue(makeMutation(id: 'poisoned', secondsOffset: 1));
        await engine.enqueue(makeMutation(id: 'healthy', secondsOffset: 2));

        when(() => transport.execute(any())).thenAnswer((invocation) async {
          final mutation = invocation.positionalArguments.first as SyncMutation;
          if (mutation.id == 'poisoned') {
            return const SyncTransportPermanentFailure(
              message: '422 Unprocessable Entity',
              statusCode: 422,
            );
          }
          return const SyncTransportSuccess();
        });

        final result = await engine.flush();

        expect(result.processed, equals(2));
        expect(result.deadLettered, equals(1));
        expect(result.succeeded, equals(1));
        expect(
          (await dao.getById('poisoned'))?.status,
          equals(SyncStatus.deadLetter),
        );
        expect(
          (await dao.getById('healthy'))?.status,
          equals(SyncStatus.synced),
        );
      },
    );

    test(
      '409 conflict delegates to ConflictResolver and handles all resolutions',
      () async {
        final mockResolver = _MockConflictResolver();
        final engine = createEngine(conflictResolver: mockResolver);
        addTearDown(engine.dispose);

        await engine.enqueue(makeMutation(id: 'c-server', secondsOffset: 1));
        await engine.enqueue(makeMutation(id: 'c-client', secondsOffset: 2));
        await engine.enqueue(makeMutation(id: 'c-dead', secondsOffset: 3));

        when(() => transport.execute(any())).thenAnswer(
          (_) async => const SyncTransportConflict(
            message: '409 Conflict',
            serverVersion: 5,
          ),
        );

        when(
          () => mockResolver.resolve(
            localMutation: any(named: 'localMutation'),
            conflict: any(named: 'conflict'),
          ),
        ).thenAnswer((invocation) async {
          final local =
              invocation.namedArguments[#localMutation] as SyncMutation;
          return switch (local.id) {
            'c-server' => const AcceptServerResolution(serverVersion: 5),
            'c-client' => RetryWithClientResolution(
              resolvedMutation: local.copyWith(
                clientVersion: 6,
                payload: const <String, Object?>{'title': 'Merged'},
                status: SyncStatus.pending,
              ),
            ),
            _ => const KeepDeadLetterResolution(
              reason: 'Manual review required',
            ),
          };
        });

        final result = await engine.flush();

        expect(result.processed, equals(3));
        expect(result.conflicted, equals(2));
        expect(result.deadLettered, equals(1));
        expect(result.hasMore, isTrue);

        expect(
          (await dao.getById('c-server'))?.status,
          equals(SyncStatus.synced),
        );

        final clientMerged = await dao.getById('c-client');
        expect(clientMerged?.status, equals(SyncStatus.pending));
        expect(clientMerged?.clientVersion, equals(6));
        expect(clientMerged?.payload['title'], equals('Merged'));

        final dead = await dao.getById('c-dead');
        expect(dead?.status, equals(SyncStatus.deadLetter));
        expect(dead?.lastError, equals('Manual review required'));
      },
    );

    test(
      'single-flight lock coalesces concurrent flush calls and emits stream states',
      () async {
        final engine = createEngine(config: SyncConfig(batchSize: 1));
        addTearDown(engine.dispose);

        await engine.enqueue(makeMutation(id: 'm1', secondsOffset: 1));
        await engine.enqueue(makeMutation(id: 'm2', secondsOffset: 2));

        final completer = Completer<SyncTransportResult>();
        when(
          () => transport.execute(any()),
        ).thenAnswer((_) => completer.future);

        final phases = <SyncEnginePhase>[];
        final sub = engine.statusStream.listen((s) => phases.add(s.phase));
        addTearDown(sub.cancel);

        final future1 = engine.flush();
        final future2 = engine.flush();

        await pumpEventQueue();
        expect(engine.currentStatus.isSyncing, isTrue);

        completer.complete(const SyncTransportSuccess());

        final results = await Future.wait(<Future<SyncFlushResult>>[
          future1,
          future2,
        ]);
        await pumpEventQueue();

        verify(() => transport.execute(any())).called(1);
        expect(results[0], equals(results[1]));
        expect(results[0].processed, equals(1));
        expect(results[0].hasMore, isTrue);
        expect(
          phases,
          equals(<SyncEnginePhase>[
            SyncEnginePhase.syncing,
            SyncEnginePhase.idle,
          ]),
        );
        expect(engine.currentStatus.isSyncing, isFalse);
      },
    );

    test(
      'requeueDeadLetter resets dead-letter item and emits updated counts',
      () async {
        final engine = createEngine();
        addTearDown(engine.dispose);

        await engine.enqueue(
          makeMutation(
            id: 'dl-1',
            status: SyncStatus.deadLetter,
            retryCount: 5,
          ),
        );

        await engine.requeueDeadLetter('dl-1');

        final reloaded = await dao.getById('dl-1');
        expect(reloaded?.status, equals(SyncStatus.pending));
        expect(reloaded?.retryCount, equals(0));
        expect(engine.currentStatus.pendingCount, equals(1));
        expect(engine.currentStatus.deadLetterCount, equals(0));
      },
    );
  });
}
