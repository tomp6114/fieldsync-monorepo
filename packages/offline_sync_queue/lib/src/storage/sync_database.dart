import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Manages the SQLite schema and lifecycle for the transactional outbox table.
class SyncDatabase {
  SyncDatabase(this._database);

  /// Outbox table name.
  static const String tableName = 'sync_mutations';

  /// Composite index covering status, retry schedule, and FIFO order.
  static const String statusRetryIndexName = 'idx_sync_status_next_retry';

  /// Current outbox schema version.
  static const int schemaVersion = 1;

  /// Default filename when opening a standalone outbox database.
  static const String defaultDatabaseName = 'offline_sync_queue.db';

  final Database _database;

  /// Underlying opened SQLite [Database].
  Database get database => _database;

  /// Creates the `sync_mutations` table and composite index idempotently.
  ///
  /// Applications embedding the outbox inside their own SQLite database should
  /// call this inside their `onCreate` callback so local entity writes and
  /// outbox inserts can share the same transaction.
  static Future<void> createSchema(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableName (
        id TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload TEXT NOT NULL,
        client_version INTEGER NOT NULL,
        status TEXT NOT NULL,
        retry_count INTEGER NOT NULL DEFAULT 0,
        next_retry_at INTEGER,
        last_error TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS $statusRetryIndexName
        ON $tableName (status, next_retry_at, created_at)
    ''');
  }

  /// Runs outbox schema migrations from [oldVersion] to [newVersion].
  static Future<void> migrate(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 1 && newVersion >= 1) {
      await createSchema(db);
    }
  }

  /// Opens a standalone outbox database at [dbPath] (or default app DB path).
  static Future<SyncDatabase> open({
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
        onUpgrade: migrate,
      ),
    );
    return SyncDatabase(db);
  }

  /// Closes the underlying SQLite database connection.
  Future<void> close() => _database.close();
}
