import 'package:equatable/equatable.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

import '../../../../core/platform/device_telemetry_channel.dart';
import '../../domain/entities/inspection.dart';

/// Base event processed by [InspectionBloc].
sealed class InspectionEvent extends Equatable {
  const InspectionEvent();

  @override
  List<Object?> get props => <Object?>[];
}

/// Initial load and stream subscription trigger.
final class InspectionsStarted extends InspectionEvent {
  const InspectionsStarted();
}

/// Saves or updates an [Inspection] optimistically.
final class InspectionSaved extends InspectionEvent {
  const InspectionSaved(this.inspection);

  final Inspection inspection;

  @override
  List<Object?> get props => <Object?>[inspection];
}

/// Deletes an [Inspection] locally and queues a `DELETE` outbox mutation.
final class InspectionDeleted extends InspectionEvent {
  const InspectionDeleted(this.id);

  final String id;

  @override
  List<Object?> get props => <Object?>[id];
}

/// Requests an immediate outbox flush cycle.
final class SyncRequested extends InspectionEvent {
  const SyncRequested();
}

/// Requeues a dead-lettered outbox mutation for retry.
final class DeadLetterRetried extends InspectionEvent {
  const DeadLetterRetried(this.mutationId);

  final String mutationId;

  @override
  List<Object?> get props => <Object?>[mutationId];
}

/// Toggles the "Wi-Fi Only Sync" user policy.
final class WifiOnlySyncToggled extends InspectionEvent {
  const WifiOnlySyncToggled(this.enabled);

  final bool enabled;

  @override
  List<Object?> get props => <Object?>[enabled];
}

/// Internal/stream notification carrying native device telemetry updates.
final class TelemetryObserved extends InspectionEvent {
  const TelemetryObserved(this.snapshot);

  final DeviceTelemetrySnapshot snapshot;

  @override
  List<Object?> get props => <Object?>[snapshot];
}

/// Internal/stream notification carrying `SyncEngineStatus` updates.
final class SyncStatusObserved extends InspectionEvent {
  const SyncStatusObserved(this.status);

  final SyncEngineStatus status;

  @override
  List<Object?> get props => <Object?>[status];
}
