import 'package:get_it/get_it.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';
import 'package:sqflite/sqflite.dart';

import '../../features/inspections/data/datasources/inspection_local_ds.dart';
import '../../features/inspections/data/datasources/inspection_remote_ds.dart';
import '../../features/inspections/data/repositories/inspection_repository_impl.dart';
import '../../features/inspections/domain/repositories/inspection_repository.dart';
import '../../features/inspections/domain/usecases/get_inspections.dart';
import '../../features/inspections/domain/usecases/save_inspection.dart';
import '../../features/inspections/domain/usecases/sync_pending_inspections.dart';
import '../../features/inspections/presentation/bloc/inspection_bloc.dart';
import '../network/dio_client.dart';
import '../platform/background_sync_channel.dart';
import '../platform/device_telemetry_channel.dart';

/// Global service locator instance.
final GetIt sl = GetIt.instance;

/// Initializes core infrastructure, `offline_sync_queue`, and feature
/// dependencies, including startup crash recovery for stuck `'syncing'` rows.
Future<void> configureDependencies({
  String apiBaseUrl = 'https://api.fieldsync.example',
  DatabaseFactory? databaseFactoryOverride,
  String? dbPath,
}) async {
  await sl.reset();

  final localDb = await InspectionLocalDatabase.open(
    dbPath: dbPath,
    factory: databaseFactoryOverride,
  );
  sl.registerSingleton<InspectionLocalDatabase>(localDb);
  sl.registerSingleton<Database>(localDb.database);

  sl.registerLazySingleton<InspectionLocalDataSource>(
    () => InspectionLocalDataSource(sl<Database>()),
  );
  sl.registerLazySingleton<MutationDao>(() => MutationDao(sl<Database>()));

  sl.registerLazySingleton<DioClient>(() => DioClient(baseUrl: apiBaseUrl));
  sl.registerLazySingleton<SyncTransport>(
    () => DioSyncTransport(dio: sl<DioClient>().dio),
  );
  sl.registerLazySingleton<InspectionRemoteDataSource>(
    () => DioInspectionRemoteDataSource(dio: sl<DioClient>().dio),
  );

  final syncEngine = SyncEngine(
    dao: sl<MutationDao>(),
    transport: sl<SyncTransport>(),
    onMutationTransition: (mutation, newStatus, result) {
      return sl<InspectionRepositoryImpl>().handleMutationTransition(
        mutation,
        newStatus,
        result,
      );
    },
  );
  sl.registerSingleton<SyncEngine>(syncEngine);

  final repositoryImpl = InspectionRepositoryImpl(
    localDataSource: sl<InspectionLocalDataSource>(),
    mutationDao: sl<MutationDao>(),
    syncEngine: syncEngine,
  );
  sl.registerSingleton<InspectionRepositoryImpl>(repositoryImpl);
  sl.registerSingleton<InspectionRepository>(repositoryImpl);

  // Recover any mutations interrupted mid-flight before UI subscriptions start.
  await syncEngine.initialize();

  sl.registerLazySingleton<GetInspections>(
    () => GetInspections(sl<InspectionRepository>()),
  );
  sl.registerLazySingleton<SaveInspection>(
    () => SaveInspection(sl<InspectionRepository>()),
  );
  sl.registerLazySingleton<SyncPendingInspections>(
    () => SyncPendingInspections(sl<InspectionRepository>()),
  );

  sl.registerLazySingleton<DeviceTelemetryChannel>(DeviceTelemetryChannel.new);
  sl.registerLazySingleton<BackgroundSyncChannel>(BackgroundSyncChannel.new);

  sl.registerFactory<InspectionBloc>(
    () => InspectionBloc(
      getInspections: sl<GetInspections>(),
      saveInspection: sl<SaveInspection>(),
      syncPendingInspections: sl<SyncPendingInspections>(),
      repository: sl<InspectionRepository>(),
      telemetryChannel: sl<DeviceTelemetryChannel>(),
      backgroundSyncChannel: sl<BackgroundSyncChannel>(),
    ),
  );
}
