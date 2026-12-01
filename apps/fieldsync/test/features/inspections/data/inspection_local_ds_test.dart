import 'package:fieldsync/features/inspections/data/datasources/inspection_local_ds.dart';
import 'package:fieldsync/features/inspections/data/models/inspection_model.dart';
import 'package:fieldsync/features/inspections/domain/entities/inspection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../helpers/sqlite_test_harness.dart';

void main() {
  group('InspectionLocalDataSource', () {
    late Database db;
    late InspectionLocalDataSource dataSource;
    final timestamp = DateTime.utc(2026, 12, 1, 14);

    InspectionModel buildModel({
      required String id,
      int version = 1,
      InspectionSyncState syncState = InspectionSyncState.pendingSync,
      DateTime? updatedAt,
    }) {
      return InspectionModel(
        id: id,
        title: 'Inspection $id',
        siteCode: 'SITE-$id',
        notes: 'Notes for $id',
        status: InspectionStatus.draft,
        syncState: syncState,
        version: version,
        updatedAt: updatedAt ?? timestamp,
      );
    }

    setUp(() async {
      db = await openInMemoryAppTestDb(
        onCreate: (Database database, int version) async {
          await InspectionLocalDatabase.createSchema(database);
        },
      );
      dataSource = InspectionLocalDataSource(db);
    });

    tearDown(() async {
      if (db.isOpen) {
        await db.close();
      }
    });

    test('creates both inspections and sync_mutations tables', () async {
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name IN ('inspections', 'sync_mutations')",
      );
      expect(tables, hasLength(2));
    });

    test(
      'upsert, getById, getAll, updateSyncState, and deleteById work cleanly',
      () async {
        final m1 = buildModel(id: '1');
        final m2 = buildModel(
          id: '2',
          updatedAt: timestamp.add(const Duration(minutes: 5)),
        );

        await dataSource.upsert(m1);
        await dataSource.upsert(m2);

        expect(await dataSource.getById('1'), equals(m1));

        final all = await dataSource.getAll();
        expect(all.map((e) => e.id), equals(<String>['2', '1']));

        await dataSource.updateSyncState(
          id: '1',
          syncState: InspectionSyncState.synced,
          version: 2,
          updatedAt: timestamp.add(const Duration(minutes: 10)),
        );

        final updated = await dataSource.getById('1');
        expect(updated?.syncState, equals(InspectionSyncState.synced));
        expect(updated?.version, equals(2));

        await dataSource.deleteById('2');
        expect(await dataSource.getById('2'), isNull);
      },
    );

    test(
      'runInTransaction rolls back inspection and outbox writes together on error',
      () async {
        final dao = MutationDao(db);
        final model = buildModel(id: 'tx-1');
        final mutation = SyncMutation(
          id: 'mut-tx-1',
          entityType: 'inspection',
          entityId: model.id,
          operation: MutationOperation.create,
          payload: model.toMutationPayload(),
          clientVersion: model.version,
          status: SyncStatus.pending,
          createdAt: timestamp,
          updatedAt: timestamp,
        );

        await expectLater(
          dataSource.runInTransaction((Transaction txn) async {
            await dataSource.upsert(model, executor: txn);
            await dao.enqueue(mutation, executor: txn);
            throw StateError('Simulated failure');
          }),
          throwsStateError,
        );

        expect(await dataSource.getById('tx-1'), isNull);
        expect(await dao.getById('mut-tx-1'), isNull);
      },
    );
  });
}
