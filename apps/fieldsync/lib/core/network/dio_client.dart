import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

/// Callback returning the current JWT access token, if signed in.
typedef TokenProvider = Future<String?> Function();

/// Callback refreshing an expired JWT access token.
typedef TokenRefresher = Future<String?> Function();

/// Serializes Bearer token injection and 401 token refresh across concurrent
/// requests using Dio's [QueuedInterceptor].
class AuthQueuedInterceptor extends QueuedInterceptor {
  AuthQueuedInterceptor({
    required TokenProvider tokenProvider,
    TokenRefresher? refreshToken,
    Dio? retryDio,
  }) : _tokenProvider = tokenProvider,
       _refreshToken = refreshToken,
       _retryDio = retryDio;

  static const String _retriedKey = '_auth_retried';

  final TokenProvider _tokenProvider;
  final TokenRefresher? _refreshToken;
  final Dio? _retryDio;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final token = await _tokenProvider();
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final statusCode = err.response?.statusCode;
    final alreadyRetried = err.requestOptions.extra[_retriedKey] == true;
    final refresher = _refreshToken;

    if (statusCode != 401 || alreadyRetried || refresher == null) {
      handler.next(err);
      return;
    }

    try {
      final newToken = await refresher();
      if (newToken == null || newToken.isEmpty) {
        handler.next(err);
        return;
      }

      final updatedHeaders = Map<String, Object?>.of(err.requestOptions.headers)
        ..['Authorization'] = 'Bearer $newToken';
      final updatedExtra = Map<String, Object?>.of(err.requestOptions.extra)
        ..[_retriedKey] = true;

      final retryOptions = err.requestOptions.copyWith(
        headers: updatedHeaders,
        extra: updatedExtra,
      );

      final client =
          _retryDio ?? Dio(BaseOptions(baseUrl: retryOptions.baseUrl));
      final response = await client.fetch<Object?>(retryOptions);
      handler.resolve(response);
    } on DioException catch (retryError) {
      handler.next(retryError);
    } on Object {
      handler.next(err);
    }
  }
}

/// Configured HTTP client wrapper for FieldSync API requests.
class DioClient {
  DioClient({
    required String baseUrl,
    TokenProvider? tokenProvider,
    TokenRefresher? refreshToken,
    HttpClientAdapter? adapter,
  }) : dio = Dio(
         BaseOptions(
           baseUrl: baseUrl,
           connectTimeout: const Duration(seconds: 10),
           receiveTimeout: const Duration(seconds: 15),
           headers: const <String, Object?>{
             'Accept': 'application/json',
             'Content-Type': 'application/json',
           },
         ),
       ) {
    if (adapter != null) {
      dio.httpClientAdapter = adapter;
    }
    if (tokenProvider != null) {
      dio.interceptors.add(
        AuthQueuedInterceptor(
          tokenProvider: tokenProvider,
          refreshToken: refreshToken,
        ),
      );
    }
  }

  /// Underlying configured [Dio] instance.
  final Dio dio;
}

/// `offline_sync_queue` transport implementation backed by [Dio].
class DioSyncTransport implements SyncTransport {
  DioSyncTransport({required Dio dio}) : _dio = dio;

  final Dio _dio;

  @override
  Future<SyncTransportResult> execute(SyncMutation mutation) async {
    final path = _endpointFor(mutation);
    final method = switch (mutation.operation) {
      MutationOperation.create => 'POST',
      MutationOperation.update => 'PUT',
      MutationOperation.delete => 'DELETE',
    };

    try {
      final response = await _dio.request<Object?>(
        path,
        data: mutation.operation == MutationOperation.delete
            ? null
            : <String, Object?>{
                ...mutation.payload,
                'id': mutation.entityId,
                'client_version': mutation.clientVersion,
              },
        options: Options(
          method: method,
          headers: <String, Object?>{'Idempotency-Key': mutation.id},
          validateStatus: (status) => status != null && status < 600,
        ),
      );

      return _mapStatusResponse(
        statusCode: response.statusCode ?? 500,
        rawBody: response.data,
      );
    } on DioException catch (err) {
      final response = err.response;
      if (response != null && response.statusCode != null) {
        return _mapStatusResponse(
          statusCode: response.statusCode!,
          rawBody: response.data,
        );
      }
      return SyncTransportRetryableFailure(
        message: err.message ?? 'Network failure (${err.type.name})',
      );
    }
  }

  String _endpointFor(SyncMutation mutation) {
    final collection = '/${mutation.entityType}s';
    return switch (mutation.operation) {
      MutationOperation.create => collection,
      MutationOperation.update ||
      MutationOperation.delete => '$collection/${mutation.entityId}',
    };
  }

  SyncTransportResult _mapStatusResponse({
    required int statusCode,
    required Object? rawBody,
  }) {
    final body = _asMap(rawBody);
    final message = _readMessage(body) ?? 'HTTP $statusCode';

    if (statusCode >= 200 && statusCode < 300) {
      return SyncTransportSuccess(
        serverVersion: _readInt(body?['version']),
        serverUpdatedAt: _readDateTime(body?['updated_at']),
        serverPayload: _asMap(body?['data']),
      );
    }

    if (statusCode == 409) {
      return SyncTransportConflict(
        message: message,
        serverVersion: _readInt(body?['version']),
        serverUpdatedAt: _readDateTime(body?['updated_at']),
        serverPayload: _asMap(body?['data']),
      );
    }

    if (statusCode >= 400 && statusCode < 500) {
      return SyncTransportPermanentFailure(
        message: message,
        statusCode: statusCode,
      );
    }

    return SyncTransportRetryableFailure(
      message: message,
      statusCode: statusCode,
    );
  }

  Map<String, Object?>? _asMap(Object? data) {
    if (data is Map<Object?, Object?>) {
      return data.map<String, Object?>(
        (key, value) => MapEntry<String, Object?>(key.toString(), value),
      );
    }
    if (data is String && data.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(data) as Object?;
        if (decoded is Map<Object?, Object?>) {
          return decoded.map<String, Object?>(
            (key, value) => MapEntry<String, Object?>(key.toString(), value),
          );
        }
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  String? _readMessage(Map<String, Object?>? body) {
    final raw = body?['message'];
    return raw is String && raw.isNotEmpty ? raw : null;
  }

  int? _readInt(Object? value) => value is int ? value : null;

  DateTime? _readDateTime(Object? value) {
    if (value is String) {
      return DateTime.tryParse(value)?.toUtc();
    }
    if (value is int) {
      return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
    }
    return null;
  }
}
