import 'package:bloc_test/bloc_test.dart';
import 'package:fieldsync/core/platform/device_telemetry_channel.dart';
import 'package:fieldsync/features/inspections/domain/entities/inspection.dart';
import 'package:fieldsync/features/inspections/presentation/bloc/inspection_bloc.dart';
import 'package:fieldsync/features/inspections/presentation/bloc/inspection_event.dart';
import 'package:fieldsync/features/inspections/presentation/bloc/inspection_state.dart';
import 'package:fieldsync/features/inspections/presentation/pages/inspection_form_page.dart';
import 'package:fieldsync/features/inspections/presentation/pages/inspection_list_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

class _MockInspectionBloc extends MockBloc<InspectionEvent, InspectionState>
    implements InspectionBloc {}

void main() {
  late _MockInspectionBloc mockBloc;
  final timestamp = DateTime.utc(2026, 12, 1, 11);

  final sampleInspections = <Inspection>[
    Inspection(
      id: 'insp-1',
      title: 'Substation Transformer Audit',
      siteCode: 'SUB-04',
      notes: 'Thermal check normal',
      status: InspectionStatus.completed,
      syncState: InspectionSyncState.synced,
      version: 2,
      updatedAt: timestamp,
    ),
    Inspection(
      id: 'insp-2',
      title: 'Pipeline Pressure Valve',
      siteCode: 'PIPE-19',
      notes: 'Pending upload',
      status: InspectionStatus.draft,
      syncState: InspectionSyncState.pendingSync,
      version: 1,
      updatedAt: timestamp,
    ),
  ];

  final sampleDeadLetter = SyncMutation(
    id: 'mut-dl-9',
    entityType: 'inspection',
    entityId: 'insp-2',
    operation: MutationOperation.create,
    payload: const <String, Object?>{'title': 'Pipeline Pressure Valve'},
    clientVersion: 1,
    status: SyncStatus.deadLetter,
    retryCount: 5,
    lastError: '422 Invalid site code',
    createdAt: timestamp,
    updatedAt: timestamp,
  );

  setUpAll(() {
    registerFallbackValue(const InspectionsStarted());
  });

  setUp(() {
    mockBloc = _MockInspectionBloc();
  });

  group('InspectionListPage & SyncStatusBanner', () {
    testWidgets(
      'renders inspections, sync badges, telemetry, and dead-letter retry UI',
      (WidgetTester tester) async {
        final state = InspectionState(
          viewStatus: InspectionViewStatus.ready,
          inspections: sampleInspections,
          deadLetters: <SyncMutation>[sampleDeadLetter],
          syncStatus: SyncEngineStatus(
            phase: SyncEnginePhase.idle,
            counts: const <SyncStatus, int>{
              SyncStatus.pending: 1,
              SyncStatus.deadLetter: 1,
            },
            updatedAt: timestamp,
          ),
          telemetry: const DeviceTelemetrySnapshot(
            isConnected: true,
            networkType: NetworkType.wifi,
            isMetered: false,
            batteryLevel: 78,
            isLowBattery: false,
          ),
        );

        when(() => mockBloc.state).thenReturn(state);

        await tester.pumpWidget(
          MaterialApp(
            home: BlocProvider<InspectionBloc>.value(
              value: mockBloc,
              child: const InspectionListPage(),
            ),
          ),
        );

        expect(find.text('Substation Transformer Audit'), findsOneWidget);
        expect(find.text('Pipeline Pressure Valve'), findsOneWidget);
        expect(find.text('Synced'), findsOneWidget);
        expect(find.text('Pending Sync'), findsOneWidget);
        expect(find.text('Wi-Fi'), findsOneWidget);
        expect(find.text('Wi-Fi Only'), findsOneWidget);
        expect(find.textContaining('78%'), findsOneWidget);
        expect(find.textContaining('422 Invalid site code'), findsOneWidget);

        await tester.tap(find.text('Retry'));
        await tester.pump();
        verify(
          () => mockBloc.add(const DeadLetterRetried('mut-dl-9')),
        ).called(1);

        await tester.tap(find.byType(Switch));
        await tester.pump();
        verify(() => mockBloc.add(const WifiOnlySyncToggled(true))).called(1);

        await tester.tap(find.text('Sync Now'));
        await tester.pump();
        verify(() => mockBloc.add(const SyncRequested())).called(1);
      },
    );
  });

  group('InspectionFormPage', () {
    testWidgets('validates required inputs and dispatches InspectionSaved', (
      WidgetTester tester,
    ) async {
      when(() => mockBloc.state).thenReturn(
        const InspectionState(viewStatus: InspectionViewStatus.ready),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<InspectionBloc>.value(
            value: mockBloc,
            child: const InspectionFormPage(),
          ),
        ),
      );

      await tester.tap(find.text('Save Inspection'));
      await tester.pump();
      expect(find.text('Title is required'), findsOneWidget);
      expect(find.text('Site code is required'), findsOneWidget);
      verifyNever(() => mockBloc.add(any()));

      await tester.enterText(
        find.byKey(const Key('inspection_title_field')),
        'Generator Load Test',
      );
      await tester.enterText(
        find.byKey(const Key('inspection_site_field')),
        'GEN-07',
      );
      await tester.enterText(
        find.byKey(const Key('inspection_notes_field')),
        'All phases balanced',
      );

      await tester.tap(find.text('Save Inspection'));
      await tester.pump();

      final captured = verify(() => mockBloc.add(captureAny())).captured;
      expect(captured, hasLength(1));
      final event = captured.first as InspectionSaved;
      expect(event.inspection.title, equals('Generator Load Test'));
      expect(event.inspection.siteCode, equals('GEN-07'));
      expect(event.inspection.notes, equals('All phases balanced'));
      expect(
        event.inspection.syncState,
        equals(InspectionSyncState.pendingSync),
      );
    });
  });
}
