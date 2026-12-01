import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:fieldsync/core/di/injection_container.dart';
import 'package:fieldsync/core/network/dio_client.dart';
import 'package:fieldsync/core/platform/background_sync_channel.dart';
import 'package:fieldsync/core/platform/device_telemetry_channel.dart';
import 'package:fieldsync/features/inspections/data/datasources/inspection_local_ds.dart';
import 'package:fieldsync/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MockHttpClientAdapter extends Mock implements HttpClientAdapter {}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    registerFallbackValue(RequestOptions(path: '/'));
  });

  group('Offline-to-Online Sync Flow Integration', () {
    late _MockHttpClientAdapter httpAdapter;
    late List<MethodCall> backgroundSyncCalls;
    late List<RequestOptions> sentRequests;

    const telemetryChannel = MethodChannel(DeviceTelemetryChannel.channelName);
    const backgroundChannel = MethodChannel(BackgroundSyncChannel.channelName);

    Future<void> emitTelemetry(Map<String, Object?> payload) {
      final envelope = const StandardMethodCodec().encodeSuccessEnvelope(
        payload,
      );
      return TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            DeviceTelemetryChannel.channelName,
            envelope,
            (ByteData? _) {},
          );
    }

    setUp(() {
      httpAdapter = _MockHttpClientAdapter();
      backgroundSyncCalls = <MethodCall>[];
      sentRequests = <RequestOptions>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(telemetryChannel, (MethodCall _) async {
            return null;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(backgroundChannel, (MethodCall call) async {
            backgroundSyncCalls.add(call);
            return null;
          });

      when(() => httpAdapter.fetch(any(), any(), any())).thenAnswer((
        inv,
      ) async {
        final opts = inv.positionalArguments.first as RequestOptions;
        sentRequests.add(opts);
        return ResponseBody.fromString(
          jsonEncode(<String, Object?>{
            'version': 2,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          }),
          201,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>[Headers.jsonContentType],
          },
        );
      });
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(telemetryChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(backgroundChannel, null);

      if (sl.isRegistered<InspectionLocalDatabase>()) {
        await sl<InspectionLocalDatabase>().close();
      }
      await sl.reset();
    });

    testWidgets(
      'creates inspection offline with optimistic Pending Sync badge, then auto-syncs to Synced on Wi-Fi reconnect',
      (WidgetTester tester) async {
        await tester.runAsync(() async {
          await configureDependencies(
            databaseFactoryOverride: databaseFactoryFfi,
            dbPath: inMemoryDatabasePath,
          );
          sl<DioClient>().dio.httpClientAdapter = httpAdapter;
        });

        await tester.pumpWidget(const FieldSyncApp());
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();

        // 1. Emit offline telemetry.
        await emitTelemetry(<String, Object?>{
          'isConnected': false,
          'networkType': 'none',
          'isMetered': false,
          'batteryLevel': 80,
          'isLowBattery': false,
        });
        await tester.pump();
        expect(find.text('Offline'), findsOneWidget);

        // 2. Navigate to New Inspection form and save while offline.
        await tester.tap(find.text('New Inspection'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('inspection_title_field')),
          'Compressor Seal Check',
        );
        await tester.enterText(
          find.byKey(const Key('inspection_site_field')),
          'CMP-12',
        );
        await tester.enterText(
          find.byKey(const Key('inspection_notes_field')),
          'Created while offline in basement',
        );

        await tester.tap(find.text('Save Inspection'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();

        // 3. Optimistic UI shows Pending Sync, no HTTP sent, WorkManager scheduled.
        expect(find.text('Compressor Seal Check'), findsOneWidget);
        expect(find.text('Pending Sync'), findsOneWidget);
        expect(find.textContaining('Pending: 1'), findsOneWidget);
        expect(sentRequests, isEmpty);
        expect(
          backgroundSyncCalls.any((c) => c.method == 'scheduleOneTimeSync'),
          isTrue,
        );

        // 4. Reconnect to Wi-Fi and verify automatic outbox flush.
        await emitTelemetry(<String, Object?>{
          'isConnected': true,
          'networkType': 'wifi',
          'isMetered': false,
          'batteryLevel': 80,
          'isLowBattery': false,
        });

        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();

        expect(sentRequests, hasLength(1));
        expect(sentRequests.first.method, equals('POST'));
        expect(sentRequests.first.path, equals('/inspections'));
        expect(
          sentRequests.first.headers['Idempotency-Key'],
          isA<String>().having((s) => s.isNotEmpty, 'non-empty UUID', isTrue),
        );

        expect(find.text('Synced'), findsOneWidget);
        expect(find.textContaining('Pending: 0'), findsOneWidget);
      },
    );
  });
}
