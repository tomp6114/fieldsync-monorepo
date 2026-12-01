import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fieldsync/core/network/dio_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

class _MockHttpClientAdapter extends Mock implements HttpClientAdapter {}

void main() {
  setUpAll(() {
    registerFallbackValue(RequestOptions(path: '/'));
  });

  group('DioSyncTransport', () {
    late _MockHttpClientAdapter adapter;
    late Dio dio;
    late DioSyncTransport transport;
    final timestamp = DateTime.utc(2026, 12, 1, 12);

    SyncMutation makeMutation({
      MutationOperation operation = MutationOperation.create,
    }) {
      return SyncMutation(
        id: 'uuid-idempotency-123',
        entityType: 'inspection',
        entityId: 'insp-1',
        operation: operation,
        payload: const <String, Object?>{'title': 'Pump Check'},
        clientVersion: 2,
        status: SyncStatus.syncing,
        createdAt: timestamp,
        updatedAt: timestamp,
      );
    }

    ResponseBody jsonResponse(Map<String, Object?> body, int statusCode) {
      return ResponseBody.fromString(
        jsonEncode(body),
        statusCode,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.jsonContentType],
        },
      );
    }

    setUp(() {
      adapter = _MockHttpClientAdapter();
      dio = Dio(BaseOptions(baseUrl: 'https://api.fieldsync.example'))
        ..httpClientAdapter = adapter;
      transport = DioSyncTransport(dio: dio);
    });

    test(
      'attaches Idempotency-Key header and maps 2xx to SyncTransportSuccess',
      () async {
        RequestOptions? capturedOptions;
        when(() => adapter.fetch(any(), any(), any())).thenAnswer((inv) async {
          capturedOptions = inv.positionalArguments.first as RequestOptions;
          return jsonResponse(<String, Object?>{
            'version': 3,
            'updated_at': timestamp.toIso8601String(),
          }, 201);
        });

        final result = await transport.execute(makeMutation());

        expect(
          capturedOptions?.headers['Idempotency-Key'],
          equals('uuid-idempotency-123'),
        );
        expect(capturedOptions?.method, equals('POST'));
        expect(capturedOptions?.path, equals('/inspections'));
        expect(result, isA<SyncTransportSuccess>());
        final success = result as SyncTransportSuccess;
        expect(success.serverVersion, equals(3));
        expect(success.serverUpdatedAt, equals(timestamp));
      },
    );

    test(
      'maps UPDATE and DELETE operations to PUT and DELETE endpoints',
      () async {
        final methods = <String>[];
        final paths = <String>[];

        when(() => adapter.fetch(any(), any(), any())).thenAnswer((inv) async {
          final opts = inv.positionalArguments.first as RequestOptions;
          methods.add(opts.method);
          paths.add(opts.path);
          return jsonResponse(const <String, Object?>{}, 200);
        });

        await transport.execute(
          makeMutation(operation: MutationOperation.update),
        );
        await transport.execute(
          makeMutation(operation: MutationOperation.delete),
        );

        expect(methods, equals(<String>['PUT', 'DELETE']));
        expect(
          paths,
          equals(<String>['/inspections/insp-1', '/inspections/insp-1']),
        );
      },
    );

    test(
      'maps 409 response to SyncTransportConflict with server metadata',
      () async {
        when(() => adapter.fetch(any(), any(), any())).thenAnswer(
          (_) async => jsonResponse(<String, Object?>{
            'message': 'Version conflict',
            'version': 5,
            'updated_at': timestamp.toIso8601String(),
            'data': <String, Object?>{'title': 'Server Title'},
          }, 409),
        );

        final result = await transport.execute(makeMutation());

        expect(result, isA<SyncTransportConflict>());
        final conflict = result as SyncTransportConflict;
        expect(conflict.serverVersion, equals(5));
        expect(conflict.serverUpdatedAt, equals(timestamp));
        expect(conflict.serverPayload?['title'], equals('Server Title'));
      },
    );

    test(
      'maps permanent 4xx (400, 403, 422) to SyncTransportPermanentFailure',
      () async {
        for (final code in <int>[400, 403, 422]) {
          when(() => adapter.fetch(any(), any(), any())).thenAnswer(
            (_) async => jsonResponse(<String, Object?>{
              'message': 'Client error $code',
            }, code),
          );

          final result = await transport.execute(makeMutation());

          expect(result, isA<SyncTransportPermanentFailure>());
          expect(
            (result as SyncTransportPermanentFailure).statusCode,
            equals(code),
          );
        }
      },
    );

    test('maps 5xx and timeouts to SyncTransportRetryableFailure', () async {
      when(() => adapter.fetch(any(), any(), any())).thenAnswer(
        (_) async =>
            jsonResponse(<String, Object?>{'message': 'Server error'}, 503),
      );

      final serverErr = await transport.execute(makeMutation());
      expect(serverErr, isA<SyncTransportRetryableFailure>());
      expect(
        (serverErr as SyncTransportRetryableFailure).statusCode,
        equals(503),
      );

      when(() => adapter.fetch(any(), any(), any())).thenThrow(
        DioException(
          requestOptions: RequestOptions(path: '/inspections'),
          type: DioExceptionType.connectionTimeout,
          message: 'Connection timed out',
        ),
      );

      final timeoutErr = await transport.execute(makeMutation());
      expect(timeoutErr, isA<SyncTransportRetryableFailure>());
    });
  });

  group('AuthQueuedInterceptor', () {
    test('injects Bearer token and serializes 401 refresh', () async {
      var token = 'expired-token';
      var refreshCalls = 0;

      final adapter = _MockHttpClientAdapter();
      final retryAdapter = _MockHttpClientAdapter();

      final retryDio = Dio(
        BaseOptions(baseUrl: 'https://api.fieldsync.example'),
      )..httpClientAdapter = retryAdapter;

      final dio = Dio(BaseOptions(baseUrl: 'https://api.fieldsync.example'))
        ..httpClientAdapter = adapter
        ..interceptors.add(
          AuthQueuedInterceptor(
            tokenProvider: () async => token,
            refreshToken: () async {
              refreshCalls++;
              token = 'fresh-token';
              return token;
            },
            retryDio: retryDio,
          ),
        );

      when(() => adapter.fetch(any(), any(), any())).thenAnswer((inv) async {
        final opts = inv.positionalArguments.first as RequestOptions;
        if (opts.headers['Authorization'] == 'Bearer expired-token') {
          return ResponseBody.fromString('{"message":"Unauthorized"}', 401);
        }
        return ResponseBody.fromString('{"ok":true}', 200);
      });

      when(() => retryAdapter.fetch(any(), any(), any())).thenAnswer((
        inv,
      ) async {
        final opts = inv.positionalArguments.first as RequestOptions;
        expect(opts.headers['Authorization'], equals('Bearer fresh-token'));
        return ResponseBody.fromBytes(
          Uint8List.fromList(utf8.encode('{"ok":true}')),
          200,
        );
      });

      final response = await dio.get<String>('/inspections');
      expect(response.statusCode, equals(200));
      expect(refreshCalls, equals(1));
    });
  });
}
