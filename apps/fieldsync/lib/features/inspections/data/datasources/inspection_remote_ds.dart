import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/inspection_model.dart';

/// Contract for fetching remote inspection snapshots from the API.
abstract interface class InspectionRemoteDataSource {
  /// Fetches inspections from the remote backend.
  Future<List<InspectionModel>> fetchInspections();
}

/// Dio-backed implementation of [InspectionRemoteDataSource].
class DioInspectionRemoteDataSource implements InspectionRemoteDataSource {
  DioInspectionRemoteDataSource({required Dio dio}) : _dio = dio;

  final Dio _dio;

  @override
  Future<List<InspectionModel>> fetchInspections() async {
    final response = await _dio.get<Object?>('/inspections');
    final raw = _decodeList(response.data);
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(
          (item) => InspectionModel.fromJson(
            item.map<String, Object?>(
              (key, value) => MapEntry<String, Object?>(key.toString(), value),
            ),
          ),
        )
        .toList(growable: false);
  }

  List<Object?> _decodeList(Object? data) {
    if (data is List<Object?>) {
      return data;
    }
    if (data is String && data.trim().isNotEmpty) {
      final decoded = jsonDecode(data) as Object?;
      if (decoded is List<Object?>) {
        return decoded;
      }
    }
    throw const FormatException('Expected JSON array of inspections');
  }
}
