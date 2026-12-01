import 'dart:convert';

import 'package:fieldsync/core/utils/isolate_parser.dart';
import 'package:fieldsync/features/inspections/domain/entities/inspection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('IsolateInspectionParser', () {
    test(
      'generateMockInspectionsJson produces 10,000 distinct JSON records',
      () {
        final rawJson = IsolateInspectionParser.generateMockInspectionsJson();
        final decoded = jsonDecode(rawJson) as Object?;

        expect(decoded, isA<List<Object?>>());
        final list = decoded! as List<Object?>;
        expect(list, hasLength(10000));

        final first = list.first! as Map<Object?, Object?>;
        final last = list.last! as Map<Object?, Object?>;
        expect(first['id'], isNot(equals(last['id'])));
        expect(first['site_code'], isNotNull);
      },
    );

    test(
      'parseBulkJsonInIsolate parses 10,000 records off the main isolate',
      () async {
        final rawJson = IsolateInspectionParser.generateMockInspectionsJson();
        final models = await IsolateInspectionParser.parseBulkJsonInIsolate(
          rawJson,
        );

        expect(models, hasLength(10000));
        expect(models.first.id, equals('bench-insp-0'));
        expect(models.first.syncState, equals(InspectionSyncState.synced));
        expect(models[1].status, equals(InspectionStatus.completed));
        expect(models.last.id, equals('bench-insp-9999'));
      },
    );

    test('parseBulkJsonSync throws FormatException for non-array JSON', () {
      expect(
        () => IsolateInspectionParser.parseBulkJsonSync('{"id":"1"}'),
        throwsFormatException,
      );
    });

    test(
      'benchmarkBulkSeed measures isolate parsing of 10,000 records',
      () async {
        final result = await IsolateInspectionParser.benchmarkBulkSeed();

        expect(result.recordCount, equals(10000));
        expect(result.payloadBytes, greaterThan(0));
        expect(result.parseDuration, greaterThanOrEqualTo(Duration.zero));
        expect(result.models, hasLength(10000));
      },
    );
  });
}
