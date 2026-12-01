import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

import '../../../../core/platform/background_sync_channel.dart';
import '../../../../core/platform/device_telemetry_channel.dart';
import '../../domain/entities/inspection.dart';
import '../../domain/repositories/inspection_repository.dart';
import '../../domain/usecases/get_inspections.dart';
import '../../domain/usecases/save_inspection.dart';
import '../../domain/usecases/sync_pending_inspections.dart';
import 'inspection_event.dart';
import 'inspection_state.dart';

/// Coordinates offline-first inspection operations, reactive outbox telemetry,
/// and native connectivity/battery-aware sync scheduling.
class InspectionBloc extends Bloc<InspectionEvent, InspectionState> {
  InspectionBloc({
    required GetInspections getInspections,
    required SaveInspection saveInspection,
    required SyncPendingInspections syncPendingInspections,
    required InspectionRepository repository,
    required DeviceTelemetryChannel telemetryChannel,
    required BackgroundSyncChannel backgroundSyncChannel,
  }) : _getInspections = getInspections,
       _saveInspection = saveInspection,
       _syncPendingInspections = syncPendingInspections,
       _repository = repository,
       _telemetryChannel = telemetryChannel,
       _backgroundSyncChannel = backgroundSyncChannel,
       super(const InspectionState()) {
    on<InspectionsStarted>(_onStarted);
    on<InspectionSaved>(_onSaved);
    on<InspectionDeleted>(_onDeleted);
    on<SyncRequested>(_onSyncRequested);
    on<DeadLetterRetried>(_onDeadLetterRetried);
    on<WifiOnlySyncToggled>(_onWifiOnlySyncToggled);
    on<TelemetryObserved>(_onTelemetryObserved);
    on<SyncStatusObserved>(_onSyncStatusObserved);
  }

  final GetInspections _getInspections;
  final SaveInspection _saveInspection;
  final SyncPendingInspections _syncPendingInspections;
  final InspectionRepository _repository;
  final DeviceTelemetryChannel _telemetryChannel;
  final BackgroundSyncChannel _backgroundSyncChannel;

  StreamSubscription<SyncEngineStatus>? _syncStatusSub;
  StreamSubscription<DeviceTelemetrySnapshot>? _telemetrySub;

  Future<void> _onStarted(
    InspectionsStarted event,
    Emitter<InspectionState> emit,
  ) async {
    emit(
      state.copyWith(
        viewStatus: InspectionViewStatus.loading,
        clearErrorMessage: true,
      ),
    );

    await _syncStatusSub?.cancel();
    _syncStatusSub = _repository.watchSyncStatus().listen(
      (status) => add(SyncStatusObserved(status)),
    );

    await _telemetrySub?.cancel();
    _telemetrySub = _telemetryChannel.telemetryStream.listen(
      (snapshot) => add(TelemetryObserved(snapshot)),
    );

    await _reloadCollections(emit);
  }

  Future<void> _onSaved(
    InspectionSaved event,
    Emitter<InspectionState> emit,
  ) async {
    emit(
      state.copyWith(
        viewStatus: InspectionViewStatus.saving,
        clearErrorMessage: true,
      ),
    );

    final result = await _saveInspection(event.inspection);
    await result.fold(
      (failure) async {
        emit(
          state.copyWith(
            viewStatus: InspectionViewStatus.failure,
            errorMessage: failure.message,
          ),
        );
      },
      (saved) async {
        final updatedList = _upsertOptimistically(state.inspections, saved);
        emit(
          state.copyWith(
            viewStatus: InspectionViewStatus.ready,
            inspections: updatedList,
            clearErrorMessage: true,
          ),
        );

        final canAutoSync =
            state.telemetry?.shouldAutoSync(wifiOnly: state.wifiOnlySync) ??
            false;
        if (canAutoSync) {
          add(const SyncRequested());
        } else {
          await _scheduleBackgroundFlush();
        }
      },
    );
  }

  Future<void> _onDeleted(
    InspectionDeleted event,
    Emitter<InspectionState> emit,
  ) async {
    final result = await _repository.deleteInspection(event.id);
    await result.fold(
      (failure) async {
        emit(
          state.copyWith(
            viewStatus: InspectionViewStatus.failure,
            errorMessage: failure.message,
          ),
        );
      },
      (_) async {
        final remaining = state.inspections
            .where((item) => item.id != event.id)
            .toList(growable: false);
        emit(
          state.copyWith(
            viewStatus: InspectionViewStatus.ready,
            inspections: remaining,
            clearErrorMessage: true,
          ),
        );
        if (state.telemetry?.shouldAutoSync(wifiOnly: state.wifiOnlySync) ??
            false) {
          add(const SyncRequested());
        } else {
          await _scheduleBackgroundFlush();
        }
      },
    );
  }

  Future<void> _onSyncRequested(
    SyncRequested event,
    Emitter<InspectionState> emit,
  ) async {
    if (state.syncStatus?.isSyncing == true) {
      return;
    }

    final result = await _syncPendingInspections();
    await result.fold((failure) async {
      emit(
        state.copyWith(
          viewStatus: InspectionViewStatus.failure,
          errorMessage: failure.message,
        ),
      );
    }, (_) async => _reloadCollections(emit));
  }

  Future<void> _onDeadLetterRetried(
    DeadLetterRetried event,
    Emitter<InspectionState> emit,
  ) async {
    final result = await _repository.retryDeadLetter(event.mutationId);
    await result.fold(
      (failure) async {
        emit(
          state.copyWith(
            viewStatus: InspectionViewStatus.failure,
            errorMessage: failure.message,
          ),
        );
      },
      (_) async {
        await _reloadCollections(emit);
        if (state.telemetry?.shouldAutoSync(wifiOnly: state.wifiOnlySync) ??
            false) {
          add(const SyncRequested());
        }
      },
    );
  }

  void _onWifiOnlySyncToggled(
    WifiOnlySyncToggled event,
    Emitter<InspectionState> emit,
  ) {
    final nextState = state.copyWith(wifiOnlySync: event.enabled);
    emit(nextState);

    final canAutoSync =
        nextState.telemetry?.shouldAutoSync(wifiOnly: event.enabled) ?? false;
    if (canAutoSync &&
        nextState.hasPendingWork &&
        nextState.syncStatus?.isSyncing != true) {
      add(const SyncRequested());
    }
  }

  void _onTelemetryObserved(
    TelemetryObserved event,
    Emitter<InspectionState> emit,
  ) {
    final nextState = state.copyWith(telemetry: event.snapshot);
    emit(nextState);

    final canAutoSync = event.snapshot.shouldAutoSync(
      wifiOnly: nextState.wifiOnlySync,
    );
    if (canAutoSync &&
        nextState.hasPendingWork &&
        nextState.syncStatus?.isSyncing != true) {
      add(const SyncRequested());
    }
  }

  Future<void> _onSyncStatusObserved(
    SyncStatusObserved event,
    Emitter<InspectionState> emit,
  ) async {
    final wasSyncing = state.syncStatus?.isSyncing ?? false;
    emit(state.copyWith(syncStatus: event.status));

    if (wasSyncing && !event.status.isSyncing) {
      await _reloadCollections(emit);
    }
  }

  Future<void> _reloadCollections(Emitter<InspectionState> emit) async {
    final inspectionsEither = await _getInspections();
    final deadLettersEither = await _repository.getDeadLetterMutations();

    inspectionsEither.fold(
      (failure) {
        emit(
          state.copyWith(
            viewStatus: InspectionViewStatus.failure,
            errorMessage: failure.message,
          ),
        );
      },
      (inspections) {
        final deadLetters = deadLettersEither.getOrElse(
          (_) => state.deadLetters,
        );
        emit(
          state.copyWith(
            viewStatus: InspectionViewStatus.ready,
            inspections: inspections,
            deadLetters: deadLetters,
            clearErrorMessage: true,
          ),
        );
      },
    );
  }

  List<Inspection> _upsertOptimistically(
    List<Inspection> current,
    Inspection saved,
  ) {
    final updated = <Inspection>[
      saved,
      ...current.where((item) => item.id != saved.id),
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return List<Inspection>.unmodifiable(updated);
  }

  Future<void> _scheduleBackgroundFlush() async {
    try {
      await _backgroundSyncChannel.scheduleOneTimeSync(delaySeconds: 15);
    } on Object {
      // Safe fallback on platforms/tests without native WorkManager bindings.
    }
  }

  @override
  Future<void> close() async {
    await _syncStatusSub?.cancel();
    await _telemetrySub?.cancel();
    return super.close();
  }
}
