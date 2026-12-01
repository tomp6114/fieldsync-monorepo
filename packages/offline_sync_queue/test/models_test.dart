import 'package:flutter_test/flutter_test.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

void main() {
  group('SyncStatus', () {
    test('maps every enum value to expected SQLite string and back', () {
      const expected = <SyncStatus, String>{
        SyncStatus.pending: 'pending',
        SyncStatus.syncing: 'syncing',
        SyncStatus.failed: 'failed',
        SyncStatus.deadLetter: 'dead_letter',
        SyncStatus.synced: 'synced',
      };

      for (final entry in expected.entries) {
        expect(entry.key.dbValue, equals(entry.value));
        expect(SyncStatus.fromDbValue(entry.value), equals(entry.key));
      }
    });

    test('fromDbValue throws ArgumentError on unknown value', () {
      expect(
        () => SyncStatus.fromDbValue('unknown_status'),
        throwsArgumentError,
      );
    });
  });

  group('MutationOperation', () {
    test('maps every enum value to expected SQLite string and back', () {
      const expected = <MutationOperation, String>{
        MutationOperation.create: 'CREATE',
        MutationOperation.update: 'UPDATE',
        MutationOperation.delete: 'DELETE',
      };

      for (final entry in expected.entries) {
        expect(entry.key.dbValue, equals(entry.value));
        expect(MutationOperation.fromDbValue(entry.value), equals(entry.key));
      }
    });

    test('fromDbValue throws ArgumentError on unknown value', () {
      expect(
        () => MutationOperation.fromDbValue('UPSERT'),
        throwsArgumentError,
      );
    });
  });

  group('SyncMutation', () {
    final createdAt = DateTime.utc(2026, 12, 1, 10);
    final updatedAt = DateTime.utc(2026, 12, 1, 10, 5);
    final nextRetryAt = DateTime.utc(2026, 12, 1, 10, 6);

    SyncMutation buildMutation({
      Map<String, Object?>? payload,
      SyncStatus status = SyncStatus.pending,
      int retryCount = 0,
      DateTime? retryAt,
      String? lastError,
    }) {
      return SyncMutation(
        id: 'mut-1',
        entityType: 'inspection',
        entityId: 'insp-42',
        operation: MutationOperation.create,
        payload:
            payload ??
            <String, Object?>{
              'title': 'Site A',
              'meta': <String, Object?>{'priority': 1},
              'tags': <Object?>['safety', 'electrical'],
            },
        clientVersion: 1,
        status: status,
        retryCount: retryCount,
        nextRetryAt: retryAt,
        lastError: lastError,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
    }

    test('wraps payload as an unmodifiable map', () {
      final source = <String, Object?>{'title': 'Initial'};
      final mutation = buildMutation(payload: source);

      source['title'] = 'Mutated Outside';
      expect(mutation.payload['title'], equals('Initial'));
      expect(() => mutation.payload['extra'] = true, throwsUnsupportedError);
    });

    test('supports deep value equality and consistent hashCode', () {
      final a = buildMutation();
      final b = buildMutation();
      final c = buildMutation(
        payload: <String, Object?>{
          'title': 'Site A',
          'meta': <String, Object?>{'priority': 2},
          'tags': <Object?>['safety', 'electrical'],
        },
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });

    test(
      'copyWith updates fields and can explicitly clear nullable fields',
      () {
        final initial = buildMutation(
          status: SyncStatus.failed,
          retryCount: 2,
          retryAt: nextRetryAt,
          lastError: '503 Service Unavailable',
        );

        final retried = initial.copyWith(
          status: SyncStatus.pending,
          retryCount: 0,
          clearNextRetryAt: true,
          clearLastError: true,
        );

        expect(retried.status, equals(SyncStatus.pending));
        expect(retried.retryCount, equals(0));
        expect(retried.nextRetryAt, isNull);
        expect(retried.lastError, isNull);
        expect(retried.id, equals(initial.id));
      },
    );
  });

  group('SyncConfig', () {
    test('provides expected defaults', () {
      final config = SyncConfig();

      expect(config.maxRetries, equals(5));
      expect(config.baseDelay, equals(const Duration(seconds: 2)));
      expect(config.maxDelay, equals(const Duration(minutes: 5)));
      expect(config.batchSize, equals(20));
    });

    test('validates bounds on construction', () {
      expect(() => SyncConfig(maxRetries: -1), throwsAssertionError);
      expect(() => SyncConfig(batchSize: 0), throwsAssertionError);
      expect(
        () => SyncConfig(baseDelay: const Duration(milliseconds: -1)),
        throwsAssertionError,
      );
      expect(
        () => SyncConfig(
          baseDelay: const Duration(seconds: 10),
          maxDelay: const Duration(seconds: 5),
        ),
        throwsAssertionError,
      );
    });

    test('supports copyWith and value equality', () {
      final a = SyncConfig(maxRetries: 3, batchSize: 10);
      final b = SyncConfig().copyWith(maxRetries: 3, batchSize: 10);

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });
  });

  group('SyncTransportResult & SyncFlushResult', () {
    test(
      'supports exhaustive pattern matching across all transport outcomes',
      () {
        final results = <SyncTransportResult>[
          const SyncTransportSuccess(serverVersion: 2),
          const SyncTransportRetryableFailure(
            message: 'Gateway timeout',
            statusCode: 504,
          ),
          SyncTransportConflict(
            message: 'Version mismatch',
            serverVersion: 3,
            serverUpdatedAt: DateTime.utc(2026, 12, 1, 11),
            serverPayload: const <String, Object?>{'title': 'Server'},
          ),
          const SyncTransportPermanentFailure(
            message: 'Unprocessable entity',
            statusCode: 422,
          ),
        ];

        final labels = results.map((result) {
          return switch (result) {
            SyncTransportSuccess() => 'success',
            SyncTransportRetryableFailure() => 'retryable',
            SyncTransportConflict() => 'conflict',
            SyncTransportPermanentFailure() => 'permanent',
          };
        }).toList();

        expect(
          labels,
          equals(<String>['success', 'retryable', 'conflict', 'permanent']),
        );
      },
    );

    test('SyncFlushResult stores counts and supports equality', () {
      const a = SyncFlushResult(
        processed: 5,
        succeeded: 3,
        retried: 1,
        conflicted: 0,
        deadLettered: 1,
        hasMore: true,
      );
      const b = SyncFlushResult(
        processed: 5,
        succeeded: 3,
        retried: 1,
        conflicted: 0,
        deadLettered: 1,
        hasMore: true,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a.processed, equals(5));
      expect(a.hasMore, isTrue);
    });
  });
}
