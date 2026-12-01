import '../../domain/entities/inspection.dart';

/// Data-layer representation of [Inspection] with SQLite and JSON mapping.
class InspectionModel extends Inspection {
  const InspectionModel({
    required super.id,
    required super.title,
    required super.siteCode,
    required super.notes,
    required super.status,
    required super.syncState,
    required super.version,
    required super.updatedAt,
  });

  /// Converts a domain [Inspection] entity into an [InspectionModel].
  factory InspectionModel.fromEntity(Inspection entity) {
    if (entity is InspectionModel) {
      return entity;
    }
    return InspectionModel(
      id: entity.id,
      title: entity.title,
      siteCode: entity.siteCode,
      notes: entity.notes,
      status: entity.status,
      syncState: entity.syncState,
      version: entity.version,
      updatedAt: entity.updatedAt,
    );
  }

  /// Hydrates an [InspectionModel] from a SQLite row map.
  factory InspectionModel.fromDbMap(Map<String, Object?> row) {
    return InspectionModel(
      id: _readString(row, 'id'),
      title: _readString(row, 'title'),
      siteCode: _readString(row, 'site_code'),
      notes: _readString(row, 'notes'),
      status: InspectionStatus.fromDbValue(_readString(row, 'status')),
      syncState: InspectionSyncState.fromDbValue(
        _readString(row, 'sync_state'),
      ),
      version: _readInt(row, 'version'),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        _readInt(row, 'updated_at'),
        isUtc: true,
      ),
    );
  }

  /// Hydrates an [InspectionModel] from a remote JSON payload.
  factory InspectionModel.fromJson(Map<String, Object?> json) {
    final rawUpdatedAt = json['updated_at'];
    final DateTime parsedUpdatedAt;
    if (rawUpdatedAt is int) {
      parsedUpdatedAt = DateTime.fromMillisecondsSinceEpoch(
        rawUpdatedAt,
        isUtc: true,
      );
    } else if (rawUpdatedAt is String) {
      parsedUpdatedAt =
          DateTime.tryParse(rawUpdatedAt)?.toUtc() ?? DateTime.now().toUtc();
    } else {
      parsedUpdatedAt = DateTime.now().toUtc();
    }

    final rawSyncState = json['sync_state'];
    final syncState = rawSyncState is String
        ? InspectionSyncState.fromDbValue(rawSyncState)
        : InspectionSyncState.synced;

    return InspectionModel(
      id: _readString(json, 'id'),
      title: _readString(json, 'title'),
      siteCode: _readString(json, 'site_code'),
      notes: (json['notes'] as String?) ?? '',
      status: InspectionStatus.fromDbValue(
        (json['status'] as String?) ?? InspectionStatus.draft.dbValue,
      ),
      syncState: syncState,
      version: (json['version'] as int?) ?? 1,
      updatedAt: parsedUpdatedAt,
    );
  }

  /// Serializes this model for persistence in the `inspections` SQLite table.
  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'title': title,
      'site_code': siteCode,
      'notes': notes,
      'status': status.dbValue,
      'sync_state': syncState.dbValue,
      'version': version,
      'updated_at': updatedAt.toUtc().millisecondsSinceEpoch,
    };
  }

  /// Serializes this model for remote JSON API transport.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'title': title,
      'site_code': siteCode,
      'notes': notes,
      'status': status.dbValue,
      'version': version,
      'updated_at': updatedAt.toUtc().toIso8601String(),
    };
  }

  /// Serializes mutable inspection fields for outbox `SyncMutation.payload`.
  Map<String, Object?> toMutationPayload() {
    return <String, Object?>{
      'title': title,
      'site_code': siteCode,
      'notes': notes,
      'status': status.dbValue,
      'updated_at': updatedAt.toUtc().toIso8601String(),
    };
  }

  static String _readString(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value is String) {
      return value;
    }
    throw FormatException('Expected String for "$key", got $value');
  }

  static int _readInt(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value is int) {
      return value;
    }
    throw FormatException('Expected int for "$key", got $value');
  }
}
