import 'package:fieldsync/features/inspections/data/datasources/inspection_local_ds.dart';
import 'package:fieldsync/features/inspections/data/repositories/inspection_repository_impl.dart';
import 'package:fieldsync/features/inspections/domain/entities/inspection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../helpers/sqlite_test_harness.dart';

class _MockSyncTransport extends Mock implements SyncTransport {}

void main() {
  setUpAll(() {
    final fallbackTime = DateTime.utc(2026, 12);
    registerFallbackValue(
      SyncMutation(
        id: 'fallback',
        entityType: 'inspection',
        entityId: 'insp-fallback',
        operation: MutationOperation.create,
        payload: const <String, Object?>{},
        clientVersion: 1,
        status: SyncStatus.pending,
        createdAt: fallbackTime,
        updatedAt: fallbackTime,
      ),
    );
  });

  group('InspectionRepositoryImpl', () {
    late Database db;
    late InspectionLocalDataSource localDs;
    late MutationDao mutationDao;
    late _MockSyncTransport transport;
    late SyncEngine syncEngine;
    late InspectionRepositoryImpl repository;
    late DateTime now;

    Inspection makeInspection({
      String id = 'insp-1',
      String title = 'Boiler Room Check',
      InspectionStatus status = InspectionStatus.draft,
      int version = 1,
    }) {
      return Inspection(
        id: id,
        title: title,
        siteCode: 'BLR-09',
        notes: 'Initial inspection',
        status: status,
        syncState: InspectionSyncState.synced,
        version: version,
        updatedAt: now,
      );
    }

    setUp(() async {
      now = DateTime.utc(2026, 12, 1, 15);
      db = await openInMemoryAppTestDb(
        onCreate: (Database database, int version) async {
          await InspectionLocalDatabase.createSchema(database);
        },
      );
      localDs = InspectionLocalDataSource(db);
      mutationDao = MutationDao(db);
      transport = _MockSyncTransport();

      syncEngine = SyncEngine(
        dao: mutationDao,
        transport: transport,
        clock: () => now,
        onMutationTransition: (mutation, newStatus, result) {
          return repository.handleMutationTransition(
            mutation,
            newStatus,
            result,
          );
        },
      );

      repository = InspectionRepositoryImpl(
        localDataSource: localDs,
        mutationDao: mutationDao,
        syncEngine: syncEngine,
        clock: () => now,
      );
    });

    tearDown(() async {
      await syncEngine.dispose();
      if (db.isOpen) {
        await db.close();
      }
    });

    test(
      'saveInspection writes optimistically as pending_sync and enqueues CREATE then UPDATE',
      () async {
        final firstResult = await repository.saveInspection(makeInspection());
        expect(firstResult.isRight(), isTrue);

        final saved = firstResult.getOrElse((l) => throw StateError('$l'));
        expect(saved.syncState, equals(InspectionSyncState.pendingSync));
        expect(saved.version, equals(1));

        final pendingAfterCreate = await mutationDao.getByStatus(
          SyncStatus.pending,
        );
        expect(pendingAfterCreate, hasLength(1));
        expect(
          pendingAfterCreate.first.operation,
          equals(MutationOperation.create),
        );
        expect(pendingAfterCreate.first.entityId, equals('insp-1'));

        now = now.add(const Duration(minutes: 2));
        final secondResult = await repository.saveInspection(
          saved.copyWith(title: 'Boiler Room Check (Updated)'),
        );
        expect(secondResult.isRight(), isTrue);

        final updated = secondResult.getOrElse((l) => throw StateError('$l'));
        expect(updated.version, equals(2));
        expect(updated.syncState, equals(InspectionSyncState.pendingSync));

        final pendingAfterUpdate = await mutationDao.getByStatus(
          SyncStatus.pending,
        );
        expect(pendingAfterUpdate, hasLength(2));
        expect(
          pendingAfterUpdate[1].operation,
          equals(MutationOperation.update),
        );
        expect(pendingAfterUpdate[1].clientVersion, equals(2));
      },
    );

    test(
      'deleteInspection deletes local record and enqueues DELETE mutation',
      () async {
        await repository.saveInspection(makeInspection());

        final deleted = await repository.deleteInspection('insp-1');
        expect(deleted.isRight(), isTrue);
        expect(await localDs.getById('insp-1'), isNull);

        final pending = await mutationDao.getByStatus(SyncStatus.pending);
        expect(pending.last.operation, equals(MutationOperation.delete));
      },
    );

    test(
      'syncPendingInspections reconciles inspection syncState on 2xx and 422',
      () async {
        await repository.saveInspection(makeInspection(id: 'ok-1'));
        await repository.saveInspection(makeInspection(id: 'bad-2'));

        when(() => transport.execute(any())).thenAnswer((invocation) async {
          final mutation = invocation.positionalArguments.first as SyncMutation;
          if (mutation.entityId == 'bad-2') {
            return const SyncTransportPermanentFailure(
              message: '422 Invalid site code',
              statusCode: 422,
            );
          }
          return const SyncTransportSuccess(serverVersion: 2);
        });

        final flushEither = await repository.syncPendingInspections();
        expect(flushEither.isRight(), isTrue);

        final okRecord = await localDs.getById('ok-1');
        expect(okRecord?.syncState, equals(InspectionSyncState.synced));
        expect(okRecord?.version, equals(2));

        final badRecord = await localDs.getById('bad-2');
        expect(badRecord?.syncState, equals(InspectionSyncState.deadLetter));
      },
    );

    test(
      'retryDeadLetter requeues mutation and restores inspection syncState to pending_sync',
      () async {
        await repository.saveInspection(makeInspection(id: 'dl-1'));

        when(() => transport.execute(any())).thenAnswer(
          (_) async => const SyncTransportPermanentFailure(
            message: '422 Validation error',
            statusCode: 422,
          ),
        );
        await repository.syncPendingInspections();

        final deadLettersEither = await repository.getDeadLetterMutations();
        final deadLetters = deadLettersEither.getOrElse(
          (l) => throw StateError('$l'),
        );
        expect(deadLetters, hasLength(1));

        final retryEither = await repository.retryDeadLetter(
          deadLetters.first.id,
        );
        expect(retryEither.isRight(), isTrue);

        final restored = await localDs.getById('dl-1');
        expect(restored?.syncState, equals(InspectionSyncState.pendingSync));
        expect(await mutationDao.getByStatus(SyncStatus.pending), hasLength(1));
      },
    );
  });
}
