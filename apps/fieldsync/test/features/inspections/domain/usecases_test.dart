import 'package:fieldsync/core/error/failures.dart';
import 'package:fieldsync/features/inspections/domain/entities/inspection.dart';
import 'package:fieldsync/features/inspections/domain/repositories/inspection_repository.dart';
import 'package:fieldsync/features/inspections/domain/usecases/get_inspections.dart';
import 'package:fieldsync/features/inspections/domain/usecases/save_inspection.dart';
import 'package:fieldsync/features/inspections/domain/usecases/sync_pending_inspections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

class _MockInspectionRepository extends Mock implements InspectionRepository {}

void main() {
  late _MockInspectionRepository repository;
  final timestamp = DateTime.utc(2026, 12, 1, 10);

  Inspection buildInspection({
    String title = 'Valve Audit',
    String siteCode = 'SITE-01',
  }) {
    return Inspection(
      id: 'insp-1',
      title: title,
      siteCode: siteCode,
      notes: 'Pressure nominal',
      status: InspectionStatus.draft,
      syncState: InspectionSyncState.pendingSync,
      version: 1,
      updatedAt: timestamp,
    );
  }

  setUpAll(() {
    registerFallbackValue(buildInspection());
  });

  setUp(() {
    repository = _MockInspectionRepository();
  });

  group('GetInspections', () {
    test('returns list of inspections from repository', () async {
      final expected = <Inspection>[buildInspection()];
      when(
        () => repository.getInspections(),
      ).thenAnswer((_) async => Right<Failure, List<Inspection>>(expected));

      final usecase = GetInspections(repository);
      final result = await usecase();

      expect(result, equals(Right<Failure, List<Inspection>>(expected)));
      verify(() => repository.getInspections()).called(1);
    });
  });

  group('SaveInspection', () {
    test('returns ValidationFailure when title or siteCode is blank', () async {
      final usecase = SaveInspection(repository);

      final emptyTitle = await usecase(buildInspection(title: '   '));
      expect(emptyTitle.isLeft(), isTrue);
      emptyTitle.fold(
        (failure) => expect(failure, isA<ValidationFailure>()),
        (_) => fail('Expected Left(ValidationFailure)'),
      );

      final emptySite = await usecase(buildInspection(siteCode: ''));
      expect(emptySite.isLeft(), isTrue);

      verifyNever(() => repository.saveInspection(any()));
    });

    test('delegates valid inspection to repository.saveInspection', () async {
      final inspection = buildInspection();
      when(
        () => repository.saveInspection(inspection),
      ).thenAnswer((_) async => Right<Failure, Inspection>(inspection));

      final usecase = SaveInspection(repository);
      final result = await usecase(inspection);

      expect(result, equals(Right<Failure, Inspection>(inspection)));
      verify(() => repository.saveInspection(inspection)).called(1);
    });
  });

  group('SyncPendingInspections', () {
    test('delegates flush to repository.syncPendingInspections', () async {
      const flushResult = SyncFlushResult(
        processed: 2,
        succeeded: 2,
        retried: 0,
        conflicted: 0,
        deadLettered: 0,
        hasMore: false,
      );
      when(() => repository.syncPendingInspections()).thenAnswer(
        (_) async => const Right<Failure, SyncFlushResult>(flushResult),
      );

      final usecase = SyncPendingInspections(repository);
      final result = await usecase();

      expect(
        result,
        equals(const Right<Failure, SyncFlushResult>(flushResult)),
      );
      verify(() => repository.syncPendingInspections()).called(1);
    });
  });
}
