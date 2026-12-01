import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';

/// Workflow status of a field inspection record.
enum InspectionStatus {
  draft('draft'),
  completed('completed');

  const InspectionStatus(this.dbValue);

  /// Persisted SQLite string value.
  final String dbValue;

  /// Parses a SQLite string into [InspectionStatus].
  static InspectionStatus fromDbValue(String value) {
    for (final status in InspectionStatus.values) {
      if (status.dbValue == value) {
        return status;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown InspectionStatus');
  }
}

/// Synchronization state tracked in the local `inspections` cache.
enum InspectionSyncState {
  synced('synced'),
  pendingSync('pending_sync'),
  conflict('conflict'),
  deadLetter('dead_letter');

  const InspectionSyncState(this.dbValue);

  /// Persisted SQLite string value.
  final String dbValue;

  /// Parses a SQLite string into [InspectionSyncState].
  static InspectionSyncState fromDbValue(String value) {
    for (final state in InspectionSyncState.values) {
      if (state.dbValue == value) {
        return state;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown InspectionSyncState');
  }
}

/// Core domain entity representing a field site inspection.
@immutable
class Inspection extends Equatable {
  const Inspection({
    required this.id,
    required this.title,
    required this.siteCode,
    required this.notes,
    required this.status,
    required this.syncState,
    required this.version,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final String siteCode;
  final String notes;
  final InspectionStatus status;
  final InspectionSyncState syncState;
  final int version;
  final DateTime updatedAt;

  /// Returns a copy of this inspection with updated fields.
  Inspection copyWith({
    String? id,
    String? title,
    String? siteCode,
    String? notes,
    InspectionStatus? status,
    InspectionSyncState? syncState,
    int? version,
    DateTime? updatedAt,
  }) {
    return Inspection(
      id: id ?? this.id,
      title: title ?? this.title,
      siteCode: siteCode ?? this.siteCode,
      notes: notes ?? this.notes,
      status: status ?? this.status,
      syncState: syncState ?? this.syncState,
      version: version ?? this.version,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  List<Object?> get props => <Object?>[
    id,
    title,
    siteCode,
    notes,
    status,
    syncState,
    version,
    updatedAt,
  ];
}
