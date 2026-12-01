import 'package:offline_sync_queue/offline_sync_queue.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../domain/entities/inspection.dart';
import '../models/inspection_model.dart';

/// Manages the shared FieldSync SQLite database containing both the
/// `inspections` cache and `sync_mutations` transactional outbox tables.
class InspectionLocalDatabase {
  InspectionLocalDatabase(this._database);

  static const String inspectionsTable = 'inspections';
  static const int schemaVersion = 1;
  static const String defaultDatabaseName = 'fieldsync.db';

  final Database _database;

  /// Underlying SQLite [Database] instance.
  Database get database => _database;

  /// Creates the `inspections` table and delegates outbox schema creation to
  /// `SyncDatabase.createSchema`.
  static Future<void> createSchema(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $inspectionsTable (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        site_code TEXT NOT NULL,
        notes TEXT NOT NULL,
        status TEXT NOT NULL,
        sync_state TEXT NOT NULL,
        version INTEGER NOT NULL DEFAULT 1,
        updated_at INTEGER NOT NULL
      )
    ''');

    await SyncDatabase.createSchema(db);
  }

  /// Opens the shared FieldSync database.
  static Future<InspectionLocalDatabase> open({
    String? dbPath,
    DatabaseFactory? factory,
  }) async {
    final effectiveFactory = factory ?? databaseFactory;
    final resolvedPath =
        dbPath ??
        p.join(await effectiveFactory.getDatabasesPath(), defaultDatabaseName);

    final db = await effectiveFactory.openDatabase(
      resolvedPath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onCreate: (Database database, int version) async {
          await createSchema(database);
        },
      ),
    );
    return InspectionLocalDatabase(db);
  }

  /// Closes the database connection.
  Future<void> close() => _database.close();
}

/// Local SQLite datasource for cached inspections.
class InspectionLocalDataSource {
  InspectionLocalDataSource(this._db);

  final Database _db;

  /// Returns all cached inspections ordered by `updated_at DESC`.
  Future<List<InspectionModel>> getAll({DatabaseExecutor? executor}) async {
    final target = executor ?? _db;
    final rows = await target.query(
      InspectionLocalDatabase.inspectionsTable,
      orderBy: 'updated_at DESC',
    );
    return rows.map(InspectionModel.fromDbMap).toList(growable: false);
  }

  /// Returns the cached inspection matching [id], or `null` if absent.
  Future<InspectionModel?> getById(
    String id, {
    DatabaseExecutor? executor,
  }) async {
    final target = executor ?? _db;
    final rows = await target.query(
      InspectionLocalDatabase.inspectionsTable,
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }
    return InspectionModel.fromDbMap(rows.first);
  }

  /// Inserts or replaces an [InspectionModel] row.
  Future<void> upsert(
    InspectionModel model, {
    DatabaseExecutor? executor,
  }) async {
    final target = executor ?? _db;
    await target.insert(
      InspectionLocalDatabase.inspectionsTable,
      model.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Batch-inserts or replaces multiple [InspectionModel] rows efficiently.
  Future<void> upsertAll(
    List<InspectionModel> models, {
    DatabaseExecutor? executor,
  }) async {
    final target = executor ?? _db;
    final batch = target.batch();
    for (final model in models) {
      batch.insert(
        InspectionLocalDatabase.inspectionsTable,
        model.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// Updates the `sync_state` (and optionally `version` / `updated_at`) for
  /// inspection [id].
  Future<void> updateSyncState({
    required String id,
    required InspectionSyncState syncState,
    int? version,
    DateTime? updatedAt,
    DatabaseExecutor? executor,
  }) async {
    final target = executor ?? _db;
    final values = <String, Object?>{'sync_state': syncState.dbValue};
    if (version != null) {
      values['version'] = version;
    }
    if (updatedAt != null) {
      values['updated_at'] = updatedAt.toUtc().millisecondsSinceEpoch;
    }
    await target.update(
      InspectionLocalDatabase.inspectionsTable,
      values,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// Deletes the inspection matching [id] from local cache.
  Future<void> deleteById(String id, {DatabaseExecutor? executor}) async {
    final target = executor ?? _db;
    await target.delete(
      InspectionLocalDatabase.inspectionsTable,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// Executes [action] inside an atomic SQLite transaction.
  Future<T> runInTransaction<T>(Future<T> Function(Transaction txn) action) {
    return _db.transaction(action);
  }
}
