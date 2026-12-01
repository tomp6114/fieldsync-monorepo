import 'package:sqflite_common_ffi/sqflite_ffi.dart';

bool _isSqliteFfiInitialized = false;

/// Initializes `sqflite_common_ffi` once for desktop/CI test execution.
void ensureSqliteFfiInitialized() {
  if (_isSqliteFfiInitialized) {
    return;
  }
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  _isSqliteFfiInitialized = true;
}

/// Opens an isolated, in-memory SQLite database via [databaseFactoryFfi].
Future<Database> openInMemoryAppTestDb({
  int version = 1,
  OnDatabaseCreateFn? onCreate,
}) {
  ensureSqliteFfiInitialized();
  return databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: version,
      onCreate: onCreate,
      singleInstance: false,
    ),
  );
}
