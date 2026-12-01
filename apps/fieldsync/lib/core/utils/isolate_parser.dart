import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../../features/inspections/data/models/inspection_model.dart';

/// Performance metrics captured while parsing bulk mock inspections off the
/// UI thread.
@immutable
class BulkSeedBenchmark {
  const BulkSeedBenchmark({
    required this.recordCount,
    required this.payloadBytes,
    required this.parseDuration,
    required this.models,
  });

  final int recordCount;
  final int payloadBytes;
  final Duration parseDuration;
  final List<InspectionModel> models;
}

/// Offloads heavy JSON decoding and model hydration (10,000+ inspection
/// records) onto a background Dart isolate via [Isolate.run].
class IsolateInspectionParser {
  const IsolateInspectionParser._();

  /// Parses a JSON array string into [InspectionModel] instances inside a
  /// background isolate via [Isolate.run].
  static Future<List<InspectionModel>> parseBulkJsonInIsolate(
    String rawJsonArray,
  ) {
    return Isolate.run(() => parseBulkJsonSync(rawJsonArray));
  }

  /// Synchronously decodes and validates a JSON array of inspections.
  static List<InspectionModel> parseBulkJsonSync(String rawJsonArray) {
    final decoded = jsonDecode(rawJsonArray) as Object?;
    if (decoded is! List<Object?>) {
      throw const FormatException('Expected a JSON array of inspections');
    }

    final models = <InspectionModel>[];
    for (final entry in decoded) {
      if (entry is Map<Object?, Object?>) {
        models.add(
          InspectionModel.fromJson(
            entry.map<String, Object?>(
              (key, value) => MapEntry<String, Object?>(key.toString(), value),
            ),
          ),
        );
      }
    }
    return List<InspectionModel>.unmodifiable(models);
  }

  /// Generates [count] realistic mock inspection JSON records for stress
  /// testing and DevTools frame/CPU profiling.
  static String generateMockInspectionsJson({int count = 10000}) {
    if (count < 0) {
      throw ArgumentError.value(count, 'count', 'Must be non-negative');
    }

    final anchor = DateTime.utc(2026, 12, 1, 8);
    final records = List<Map<String, Object?>>.generate(
      count,
      (int index) => <String, Object?>{
        'id': 'bench-insp-$index',
        'title': 'Facility Safety Inspection #$index',
        'site_code': 'SITE-${(index % 250).toString().padLeft(3, '0')}',
        'notes':
            'Automated benchmark payload for record $index covering valve, '
            'pressure, and thermal telemetry diagnostics.',
        'status': index.isEven ? 'draft' : 'completed',
        'sync_state': 'synced',
        'version': (index % 5) + 1,
        'updated_at': anchor.add(Duration(seconds: index)).toIso8601String(),
      },
      growable: false,
    );

    return jsonEncode(records);
  }

  /// Generates [count] mock inspection records and benchmarks [Isolate.run]
  /// parsing latency and payload size.
  static Future<BulkSeedBenchmark> benchmarkBulkSeed({
    int count = 10000,
  }) async {
    final rawJson = generateMockInspectionsJson(count: count);
    final payloadBytes = utf8.encode(rawJson).length;

    final stopwatch = Stopwatch()..start();
    final models = await parseBulkJsonInIsolate(rawJson);
    stopwatch.stop();

    return BulkSeedBenchmark(
      recordCount: models.length,
      payloadBytes: payloadBytes,
      parseDuration: stopwatch.elapsed,
      models: models,
    );
  }
}
