import 'package:flutter_test/flutter_test.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/sqlite_test_harness.dart';

void main() {
  group('SyncDatabase & MutationDao', () {
    late Database db;
    late MutationDao dao;

    final baseTime = DateTime.utc(2026, 12, 1, 12);

    SyncMutation makeMutation({
      required String id,
      DateTime? createdAt,
      DateTime? updatedAt,
      SyncStatus status = SyncStatus.pending,
      MutationOperation operation = MutationOperation.create,
      int clientVersion = 1,
      int retryCount = 0,
      DateTime? nextRetryAt,
      String? lastError,
      Map<String, Object?>? payload,
    }) {
      return SyncMutation(
        id: id,
        entityType: 'inspection',
        entityId: 'insp-$id',
        operation: operation,
        payload:
            payload ??
            <String, Object?>{
              'title': 'Inspection $id',
              'nested': <String, Object?>{'count': 3},
            },
        clientVersion: clientVersion,
        status: status,
        retryCount: retryCount,
        nextRetryAt: nextRetryAt,
        lastError: lastError,
        createdAt: createdAt ?? baseTime,
        updatedAt: updatedAt ?? baseTime,
      );
    }

    setUp(() async {
      db = await openInMemorySyncTestDb(
        onCreate: (Database database, int version) async {
          await SyncDatabase.createSchema(database);
        },
      );
      dao = MutationDao(db);
    });

    tearDown(() async {
      if (db.isOpen) {
        await db.close();
      }
    });

    test(
      'createSchema creates sync_mutations table and composite index',
      () async {
        final tables = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
          <Object?>[SyncDatabase.tableName],
        );
        final indexes = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'index' AND name = ?",
          <Object?>[SyncDatabase.statusRetryIndexName],
        );

        expect(tables, hasLength(1));
        expect(indexes, hasLength(1));
      },
    );

    test('enqueue and getById round-trip all fields cleanly', () async {
      final mutation = makeMutation(
        id: 'mut-roundtrip',
        operation: MutationOperation.update,
        clientVersion: 4,
        status: SyncStatus.failed,
        retryCount: 2,
        nextRetryAt: baseTime.add(const Duration(seconds: 30)),
        lastError: '503 Unavailable',
        createdAt: baseTime,
        updatedAt: baseTime.add(const Duration(seconds: 5)),
      );

      await dao.enqueue(mutation);
      final loaded = await dao.getById('mut-roundtrip');

      expect(loaded, equals(mutation));
      expect(await dao.getById('missing'), isNull);
    });

    test('enqueue respects external transaction rollback and commit', () async {
      await db.execute('CREATE TABLE local_records (id TEXT PRIMARY KEY)');

      final rolledBack = makeMutation(id: 'mut-rollback');
      await expectLater(
        db.transaction((Transaction txn) async {
          await txn.insert('local_records', <String, Object?>{'id': 'rec-1'});
          await dao.enqueue(rolledBack, executor: txn);
          throw StateError('Simulated mid-transaction crash');
        }),
        throwsStateError,
      );

      expect(await db.query('local_records'), isEmpty);
      expect(await dao.getById('mut-rollback'), isNull);

      final committed = makeMutation(id: 'mut-commit');
      await db.transaction((Transaction txn) async {
        await txn.insert('local_records', <String, Object?>{'id': 'rec-2'});
        await dao.enqueue(committed, executor: txn);
      });

      expect(await db.query('local_records'), hasLength(1));
      expect(await dao.getById('mut-commit'), equals(committed));
    });

    test(
      'claimNextBatch claims pending rows FIFO, respects limit, and marks syncing',
      () async {
        await dao.enqueue(
          makeMutation(
            id: 'mut-3',
            createdAt: baseTime.add(const Duration(seconds: 3)),
          ),
        );
        await dao.enqueue(
          makeMutation(
            id: 'mut-1',
            createdAt: baseTime.add(const Duration(seconds: 1)),
          ),
        );
        await dao.enqueue(
          makeMutation(
            id: 'mut-2',
            createdAt: baseTime.add(const Duration(seconds: 2)),
          ),
        );

        final claimTime = baseTime.add(const Duration(seconds: 10));
        final batch1 = await dao.claimNextBatch(limit: 2, now: claimTime);

        expect(batch1.map((m) => m.id), equals(<String>['mut-1', 'mut-2']));
        expect(batch1.every((m) => m.status == SyncStatus.syncing), isTrue);
        expect(batch1.every((m) => m.updatedAt == claimTime), isTrue);

        final batch2 = await dao.claimNextBatch(limit: 2, now: claimTime);
        expect(batch2.map((m) => m.id), equals(<String>['mut-3']));

        final batch3 = await dao.claimNextBatch(limit: 2, now: claimTime);
        expect(batch3, isEmpty);
      },
    );

    test(
      'claimNextBatch includes due failed rows and skips future/deadLetter/synced rows',
      () async {
        final now = baseTime.add(const Duration(minutes: 1));

        await dao.enqueue(
          makeMutation(
            id: 'failed-due',
            status: SyncStatus.failed,
            retryCount: 1,
            nextRetryAt: now,
            createdAt: baseTime.add(const Duration(seconds: 1)),
          ),
        );
        await dao.enqueue(
          makeMutation(
            id: 'failed-future',
            status: SyncStatus.failed,
            retryCount: 1,
            nextRetryAt: now.add(const Duration(seconds: 1)),
            createdAt: baseTime.add(const Duration(seconds: 2)),
          ),
        );
        await dao.enqueue(
          makeMutation(
            id: 'dead',
            status: SyncStatus.deadLetter,
            retryCount: 5,
            createdAt: baseTime.add(const Duration(seconds: 3)),
          ),
        );
        await dao.enqueue(
          makeMutation(
            id: 'done',
            status: SyncStatus.synced,
            createdAt: baseTime.add(const Duration(seconds: 4)),
          ),
        );

        final claimed = await dao.claimNextBatch(limit: 10, now: now);
        expect(claimed.map((m) => m.id), equals(<String>['failed-due']));
      },
    );

    test(
      'recoverStuckSyncing resets only syncing rows to pending on startup',
      () async {
        await dao.enqueue(makeMutation(id: 's1', status: SyncStatus.syncing));
        await dao.enqueue(makeMutation(id: 's2', status: SyncStatus.syncing));
        await dao.enqueue(makeMutation(id: 'f1', status: SyncStatus.failed));
        await dao.enqueue(
          makeMutation(id: 'd1', status: SyncStatus.deadLetter),
        );
        await dao.enqueue(makeMutation(id: 'ok', status: SyncStatus.synced));

        final recoveryTime = baseTime.add(const Duration(minutes: 5));
        final recoveredCount = await dao.recoverStuckSyncing(now: recoveryTime);

        expect(recoveredCount, equals(2));
        expect((await dao.getById('s1'))?.status, equals(SyncStatus.pending));
        expect((await dao.getById('s1'))?.updatedAt, equals(recoveryTime));
        expect((await dao.getById('s2'))?.status, equals(SyncStatus.pending));
        expect((await dao.getById('f1'))?.status, equals(SyncStatus.failed));
        expect(
          (await dao.getById('d1'))?.status,
          equals(SyncStatus.deadLetter),
        );
        expect((await dao.getById('ok'))?.status, equals(SyncStatus.synced));
      },
    );

    test(
      'markSynced, markFailed, markDeadLetter, and requeueDeadLetter update state',
      () async {
        await dao.enqueue(makeMutation(id: 'm1', status: SyncStatus.syncing));
        await dao.enqueue(makeMutation(id: 'm2', status: SyncStatus.syncing));
        await dao.enqueue(makeMutation(id: 'm3', status: SyncStatus.syncing));

        final t1 = baseTime.add(const Duration(seconds: 10));
        final retryAt = baseTime.add(const Duration(seconds: 25));

        await dao.markSynced(id: 'm1', now: t1);
        await dao.markFailed(
          id: 'm2',
          retryCount: 1,
          nextRetryAt: retryAt,
          error: 'Timeout',
          now: t1,
        );
        await dao.markDeadLetter(
          id: 'm3',
          retryCount: 5,
          error: '422 Unprocessable',
          now: t1,
        );

        final m1 = await dao.getById('m1');
        expect(m1?.status, equals(SyncStatus.synced));
        expect(m1?.nextRetryAt, isNull);
        expect(m1?.lastError, isNull);

        final m2 = await dao.getById('m2');
        expect(m2?.status, equals(SyncStatus.failed));
        expect(m2?.retryCount, equals(1));
        expect(m2?.nextRetryAt, equals(retryAt));
        expect(m2?.lastError, equals('Timeout'));

        final m3 = await dao.getById('m3');
        expect(m3?.status, equals(SyncStatus.deadLetter));
        expect(m3?.retryCount, equals(5));
        expect(m3?.nextRetryAt, isNull);
        expect(m3?.lastError, equals('422 Unprocessable'));

        final t2 = baseTime.add(const Duration(seconds: 40));
        await dao.requeueDeadLetter(id: 'm3', now: t2);

        final requeued = await dao.getById('m3');
        expect(requeued?.status, equals(SyncStatus.pending));
        expect(requeued?.retryCount, equals(0));
        expect(requeued?.nextRetryAt, isNull);
        expect(requeued?.lastError, isNull);
        expect(requeued?.updatedAt, equals(t2));
      },
    );

    test(
      'getByStatus, countByStatus, and hasEligiblePending report queue metrics',
      () async {
        final now = baseTime.add(const Duration(minutes: 2));

        await dao.enqueue(makeMutation(id: 'p1'));
        await dao.enqueue(
          makeMutation(
            id: 'f1',
            status: SyncStatus.failed,
            nextRetryAt: now.add(const Duration(minutes: 1)),
          ),
        );
        await dao.enqueue(
          makeMutation(id: 'dl1', status: SyncStatus.deadLetter),
        );

        final counts = await dao.countByStatus();
        expect(counts[SyncStatus.pending], equals(1));
        expect(counts[SyncStatus.syncing], equals(0));
        expect(counts[SyncStatus.failed], equals(1));
        expect(counts[SyncStatus.deadLetter], equals(1));
        expect(counts[SyncStatus.synced], equals(0));

        final deadLetters = await dao.getByStatus(SyncStatus.deadLetter);
        expect(deadLetters.map((m) => m.id), equals(<String>['dl1']));

        expect(await dao.hasEligiblePending(now: now), isTrue);

        await dao.claimNextBatch(limit: 1, now: now);
        expect(await dao.hasEligiblePending(now: now), isFalse);
        expect(
          await dao.hasEligiblePending(
            now: now.add(const Duration(minutes: 1)),
          ),
          isTrue,
        );
      },
    );
  });
}
