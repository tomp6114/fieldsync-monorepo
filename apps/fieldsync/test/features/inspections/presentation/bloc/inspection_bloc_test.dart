import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:fieldsync/core/error/failures.dart';
import 'package:fieldsync/core/platform/background_sync_channel.dart';
import 'package:fieldsync/core/platform/device_telemetry_channel.dart';
import 'package:fieldsync/features/inspections/domain/entities/inspection.dart';
import 'package:fieldsync/features/inspections/domain/repositories/inspection_repository.dart';
import 'package:fieldsync/features/inspections/domain/usecases/get_inspections.dart';
import 'package:fieldsync/features/inspections/domain/usecases/save_inspection.dart';
import 'package:fieldsync/features/inspections/domain/usecases/sync_pending_inspections.dart';
import 'package:fieldsync/features/inspections/presentation/bloc/inspection_bloc.dart';
import 'package:fieldsync/features/inspections/presentation/bloc/inspection_event.dart';
import 'package:fieldsync/features/inspections/presentation/bloc/inspection_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

class _MockGetInspections extends Mock implements GetInspections {}

class _MockSaveInspection extends Mock implements SaveInspection {}

class _MockSyncPendingInspections extends Mock
    implements SyncPendingInspections {}

class _MockInspectionRepository extends Mock implements InspectionRepository {}

class _MockDeviceTelemetryChannel extends Mock
    implements DeviceTelemetryChannel {}

class _MockBackgroundSyncChannel extends Mock
    implements BackgroundSyncChannel {}

void main() {
  late _MockGetInspections getInspections;
  late _MockSaveInspection saveInspection;
  late _MockSyncPendingInspections syncPendingInspections;
  late _MockInspectionRepository repository;
  late _MockDeviceTelemetryChannel telemetryChannel;
  late _MockBackgroundSyncChannel backgroundSyncChannel;
  late StreamController<SyncEngineStatus> syncStatusController;
  late StreamController<DeviceTelemetrySnapshot> telemetryController;

  final baseTime = DateTime.utc(2026, 12, 1, 10);

  Inspection makeInspection({
    String id = 'insp-1',
    InspectionSyncState syncState = InspectionSyncState.pendingSync,
  }) {
    return Inspection(
      id: id,
      title: 'Turbine Check',
      siteCode: 'TURB-01',
      notes: 'Nominal',
      status: InspectionStatus.draft,
      syncState: syncState,
      version: 1,
      updatedAt: baseTime,
    );
  }

  SyncMutation makeDeadLetter({String id = 'mut-dl-1'}) {
    return SyncMutation(
      id: id,
      entityType: 'inspection',
      entityId: 'insp-1',
      operation: MutationOperation.create,
      payload: const <String, Object?>{'title': 'Turbine Check'},
      clientVersion: 1,
      status: SyncStatus.deadLetter,
      retryCount: 5,
      lastError: '422 Unprocessable',
      createdAt: baseTime,
      updatedAt: baseTime,
    );
  }

  const wifiTelemetry = DeviceTelemetrySnapshot(
    isConnected: true,
    networkType: NetworkType.wifi,
    isMetered: false,
    batteryLevel: 85,
    isLowBattery: false,
  );

  const offlineTelemetry = DeviceTelemetrySnapshot(
    isConnected: false,
    networkType: NetworkType.none,
    isMetered: false,
    batteryLevel: 85,
    isLowBattery: false,
  );

  const cellularTelemetry = DeviceTelemetrySnapshot(
    isConnected: true,
    networkType: NetworkType.cellular,
    isMetered: true,
    batteryLevel: 85,
    isLowBattery: false,
  );

  const okFlushResult = SyncFlushResult(
    processed: 1,
    succeeded: 1,
    retried: 0,
    conflicted: 0,
    deadLettered: 0,
    hasMore: false,
  );

  setUpAll(() {
    registerFallbackValue(makeInspection());
  });

  setUp(() {
    getInspections = _MockGetInspections();
    saveInspection = _MockSaveInspection();
    syncPendingInspections = _MockSyncPendingInspections();
    repository = _MockInspectionRepository();
    telemetryChannel = _MockDeviceTelemetryChannel();
    backgroundSyncChannel = _MockBackgroundSyncChannel();
    syncStatusController = StreamController<SyncEngineStatus>.broadcast();
    telemetryController = StreamController<DeviceTelemetrySnapshot>.broadcast();

    when(
      () => repository.watchSyncStatus(),
    ).thenAnswer((_) => syncStatusController.stream);
    when(
      () => telemetryChannel.telemetryStream,
    ).thenAnswer((_) => telemetryController.stream);
    when(() => repository.getDeadLetterMutations()).thenAnswer(
      (_) async => const Right<Failure, List<SyncMutation>>(<SyncMutation>[]),
    );
    when(
      () => backgroundSyncChannel.scheduleOneTimeSync(
        delaySeconds: any(named: 'delaySeconds'),
      ),
    ).thenAnswer((_) async {});
  });

  tearDown(() async {
    await syncStatusController.close();
    await telemetryController.close();
  });

  InspectionBloc buildBloc() {
    return InspectionBloc(
      getInspections: getInspections,
      saveInspection: saveInspection,
      syncPendingInspections: syncPendingInspections,
      repository: repository,
      telemetryChannel: telemetryChannel,
      backgroundSyncChannel: backgroundSyncChannel,
    );
  }

  group('InspectionBloc', () {
    blocTest<InspectionBloc, InspectionState>(
      'InspectionsStarted loads inspections and dead letters into ready state',
      setUp: () {
        when(() => getInspections()).thenAnswer(
          (_) async =>
              Right<Failure, List<Inspection>>(<Inspection>[makeInspection()]),
        );
        when(() => repository.getDeadLetterMutations()).thenAnswer(
          (_) async => Right<Failure, List<SyncMutation>>(<SyncMutation>[
            makeDeadLetter(),
          ]),
        );
      },
      build: buildBloc,
      act: (bloc) => bloc.add(const InspectionsStarted()),
      expect: () => <InspectionState>[
        const InspectionState(viewStatus: InspectionViewStatus.loading),
        InspectionState(
          viewStatus: InspectionViewStatus.ready,
          inspections: <Inspection>[makeInspection()],
          deadLetters: <SyncMutation>[makeDeadLetter()],
        ),
      ],
    );

    blocTest<InspectionBloc, InspectionState>(
      'InspectionsStarted emits failure when getInspections fails',
      setUp: () {
        when(() => getInspections()).thenAnswer(
          (_) async => const Left<Failure, List<Inspection>>(
            DatabaseFailure('SQLite read failed'),
          ),
        );
      },
      build: buildBloc,
      act: (bloc) => bloc.add(const InspectionsStarted()),
      expect: () => const <InspectionState>[
        InspectionState(viewStatus: InspectionViewStatus.loading),
        InspectionState(
          viewStatus: InspectionViewStatus.failure,
          errorMessage: 'SQLite read failed',
        ),
      ],
    );

    blocTest<InspectionBloc, InspectionState>(
      'InspectionSaved triggers immediate sync when connected on healthy Wi-Fi',
      setUp: () {
        final saved = makeInspection();
        when(
          () => saveInspection(any()),
        ).thenAnswer((_) async => Right<Failure, Inspection>(saved));
        when(() => syncPendingInspections()).thenAnswer(
          (_) async => const Right<Failure, SyncFlushResult>(okFlushResult),
        );
        when(() => getInspections()).thenAnswer(
          (_) async => Right<Failure, List<Inspection>>(<Inspection>[
            makeInspection(syncState: InspectionSyncState.synced),
          ]),
        );
      },
      build: buildBloc,
      seed: () => const InspectionState(
        viewStatus: InspectionViewStatus.ready,
        telemetry: wifiTelemetry,
      ),
      act: (bloc) => bloc.add(InspectionSaved(makeInspection())),
      verify: (_) {
        verify(() => saveInspection(any())).called(1);
        verify(() => syncPendingInspections()).called(1);
        verifyNever(
          () => backgroundSyncChannel.scheduleOneTimeSync(
            delaySeconds: any(named: 'delaySeconds'),
          ),
        );
      },
    );

    blocTest<InspectionBloc, InspectionState>(
      'InspectionSaved schedules WorkManager sync when offline',
      setUp: () {
        final saved = makeInspection();
        when(
          () => saveInspection(any()),
        ).thenAnswer((_) async => Right<Failure, Inspection>(saved));
      },
      build: buildBloc,
      seed: () => const InspectionState(
        viewStatus: InspectionViewStatus.ready,
        telemetry: offlineTelemetry,
      ),
      act: (bloc) => bloc.add(InspectionSaved(makeInspection())),
      verify: (_) {
        verifyNever(() => syncPendingInspections());
        verify(
          () => backgroundSyncChannel.scheduleOneTimeSync(delaySeconds: 15),
        ).called(1);
      },
    );

    blocTest<InspectionBloc, InspectionState>(
      'TelemetryObserved skips sync on metered cellular when wifiOnlySync is enabled',
      build: buildBloc,
      seed: () => InspectionState(
        viewStatus: InspectionViewStatus.ready,
        wifiOnlySync: true,
        syncStatus: SyncEngineStatus(
          phase: SyncEnginePhase.idle,
          counts: const <SyncStatus, int>{SyncStatus.pending: 2},
          updatedAt: baseTime,
        ),
      ),
      act: (bloc) => bloc.add(const TelemetryObserved(cellularTelemetry)),
      verify: (_) {
        verifyNever(() => syncPendingInspections());
      },
    );

    blocTest<InspectionBloc, InspectionState>(
      'TelemetryObserved auto-syncs pending queue upon Wi-Fi reconnection',
      setUp: () {
        when(() => syncPendingInspections()).thenAnswer(
          (_) async => const Right<Failure, SyncFlushResult>(okFlushResult),
        );
        when(() => getInspections()).thenAnswer(
          (_) async => const Right<Failure, List<Inspection>>(<Inspection>[]),
        );
      },
      build: buildBloc,
      seed: () => InspectionState(
        viewStatus: InspectionViewStatus.ready,
        wifiOnlySync: true,
        syncStatus: SyncEngineStatus(
          phase: SyncEnginePhase.idle,
          counts: const <SyncStatus, int>{SyncStatus.pending: 1},
          updatedAt: baseTime,
        ),
      ),
      act: (bloc) => bloc.add(const TelemetryObserved(wifiTelemetry)),
      verify: (_) {
        verify(() => syncPendingInspections()).called(1);
      },
    );

    blocTest<InspectionBloc, InspectionState>(
      'DeadLetterRetried calls repository.retryDeadLetter and reloads state',
      setUp: () {
        when(
          () => repository.retryDeadLetter('mut-dl-1'),
        ).thenAnswer((_) async => const Right<Failure, Unit>(unit));
        when(() => getInspections()).thenAnswer(
          (_) async =>
              Right<Failure, List<Inspection>>(<Inspection>[makeInspection()]),
        );
      },
      build: buildBloc,
      seed: () => InspectionState(
        viewStatus: InspectionViewStatus.ready,
        inspections: <Inspection>[
          makeInspection(syncState: InspectionSyncState.deadLetter),
        ],
        deadLetters: <SyncMutation>[makeDeadLetter()],
        telemetry: offlineTelemetry,
      ),
      act: (bloc) => bloc.add(const DeadLetterRetried('mut-dl-1')),
      verify: (_) {
        verify(() => repository.retryDeadLetter('mut-dl-1')).called(1);
        verify(() => repository.getDeadLetterMutations()).called(1);
      },
    );
  });
}
