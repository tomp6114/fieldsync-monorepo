import 'package:sqflite_common_ffi/sqflite_ffi.dart';

bool _isSqliteFfiInitialized = false;

/// Initializes `sqflite_common_ffi` once for desktop/CI test execution and
/// configures the global [databaseFactory] to use [databaseFactoryFfi].
void ensureSqliteFfiInitialized() {
  if (_isSqliteFfiInitialized) {
    return;
  }
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  _isSqliteFfiInitialized = true;
}

/// Opens an isolated, in-memory SQLite database via [databaseFactoryFfi].
///
/// Setting `singleInstance: false` guarantees each test receives a clean
/// `:memory:` instance that never leaks state across test cases.
Future<Database> openInMemorySyncTestDb({
  int version = 1,
  OnDatabaseConfigureFn? onConfigure,
  OnDatabaseCreateFn? onCreate,
  OnDatabaseVersionChangeFn? onUpgrade,
}) {
  ensureSqliteFfiInitialized();
  return databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: version,
      onConfigure: onConfigure,
      onCreate: onCreate,
      onUpgrade: onUpgrade,
      singleInstance: false,
    ),
  );
}
