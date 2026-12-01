import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

import '../../../../core/platform/device_telemetry_channel.dart';
import '../../domain/entities/inspection.dart';

/// UI lifecycle state for the inspections feature.
enum InspectionViewStatus { initial, loading, ready, saving, failure }

/// Immutable state emitted by [InspectionBloc].
@immutable
class InspectionState extends Equatable {
  const InspectionState({
    this.viewStatus = InspectionViewStatus.initial,
    this.inspections = const <Inspection>[],
    this.deadLetters = const <SyncMutation>[],
    this.syncStatus,
    this.telemetry,
    this.wifiOnlySync = false,
    this.errorMessage,
  });

  final InspectionViewStatus viewStatus;
  final List<Inspection> inspections;
  final List<SyncMutation> deadLetters;
  final SyncEngineStatus? syncStatus;
  final DeviceTelemetrySnapshot? telemetry;
  final bool wifiOnlySync;
  final String? errorMessage;

  /// Whether the active outbox currently has pending or retry-queued mutations.
  bool get hasPendingWork {
    final status = syncStatus;
    if (status == null) {
      return inspections.any(
        (item) => item.syncState == InspectionSyncState.pendingSync,
      );
    }
    return status.pendingCount > 0 || status.failedCount > 0;
  }

  /// Returns a copy of this state with updated fields.
  InspectionState copyWith({
    InspectionViewStatus? viewStatus,
    List<Inspection>? inspections,
    List<SyncMutation>? deadLetters,
    SyncEngineStatus? syncStatus,
    DeviceTelemetrySnapshot? telemetry,
    bool? wifiOnlySync,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return InspectionState(
      viewStatus: viewStatus ?? this.viewStatus,
      inspections: inspections ?? this.inspections,
      deadLetters: deadLetters ?? this.deadLetters,
      syncStatus: syncStatus ?? this.syncStatus,
      telemetry: telemetry ?? this.telemetry,
      wifiOnlySync: wifiOnlySync ?? this.wifiOnlySync,
      errorMessage: clearErrorMessage
          ? null
          : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  List<Object?> get props => <Object?>[
    viewStatus,
    inspections,
    deadLetters,
    syncStatus,
    telemetry,
    wifiOnlySync,
    errorMessage,
  ];
}
