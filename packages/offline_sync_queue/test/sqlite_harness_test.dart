import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/sqlite_test_harness.dart';

void main() {
  group('SQLite FFI Test Harness', () {
    test('ensureSqliteFfiInitialized is idempotent', () {
      ensureSqliteFfiInitialized();
      ensureSqliteFfiInitialized();

      expect(databaseFactory, equals(databaseFactoryFfi));
    });

    test(
      'openInMemorySyncTestDb executes onCreate DDL and supports queries',
      () async {
        final db = await openInMemorySyncTestDb(
          onCreate: (Database database, int version) async {
            await database.execute(
              'CREATE TABLE items (id TEXT PRIMARY KEY, name TEXT NOT NULL)',
            );
          },
        );
        addTearDown(() async {
          if (db.isOpen) {
            await db.close();
          }
        });

        expect(db.isOpen, isTrue);

        await db.insert('items', <String, Object?>{'id': '1', 'name': 'alpha'});

        final rows = await db.query('items');
        expect(rows, hasLength(1));
        expect(rows.first['name'], equals('alpha'));
      },
    );

    test(
      'openInMemorySyncTestDb creates isolated database instances',
      () async {
        Future<void> createTable(Database database, int version) async {
          await database.execute('CREATE TABLE items (id TEXT PRIMARY KEY)');
        }

        final dbA = await openInMemorySyncTestDb(onCreate: createTable);
        final dbB = await openInMemorySyncTestDb(onCreate: createTable);
        addTearDown(() async {
          if (dbA.isOpen) {
            await dbA.close();
          }
          if (dbB.isOpen) {
            await dbB.close();
          }
        });

        await dbA.insert('items', <String, Object?>{'id': 'only-in-a'});

        final rowsA = await dbA.query('items');
        final rowsB = await dbB.query('items');

        expect(rowsA, hasLength(1));
        expect(rowsB, isEmpty);
      },
    );

    test('closing opened database marks isOpen false', () async {
      final db = await openInMemorySyncTestDb();
      expect(db.isOpen, isTrue);

      await db.close();
      expect(db.isOpen, isFalse);
    });
  });
}
