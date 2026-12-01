import 'package:flutter_test/flutter_test.dart';
import 'package:offline_sync_queue/offline_sync_queue.dart';

void main() {
  group('LastWriteWinsConflictResolver', () {
    const resolver = LastWriteWinsConflictResolver();
    final t1 = DateTime.utc(2026, 12, 1, 10);
    final t2 = DateTime.utc(2026, 12, 1, 10, 5);

    SyncMutation makeMutation({DateTime? updatedAt, int clientVersion = 2}) {
      return SyncMutation(
        id: 'mut-conflict',
        entityType: 'inspection',
        entityId: 'insp-1',
        operation: MutationOperation.update,
        payload: const <String, Object?>{'notes': 'Local notes'},
        clientVersion: clientVersion,
        status: SyncStatus.syncing,
        createdAt: t1,
        updatedAt: updatedAt ?? t2,
      );
    }

    test(
      'client wins when local updatedAt is newer than serverUpdatedAt',
      () async {
        final local = makeMutation(updatedAt: t2);
        final conflict = SyncTransportConflict(
          message: '409 Conflict',
          serverVersion: 3,
          serverUpdatedAt: t1,
          serverPayload: const <String, Object?>{'notes': 'Stale server'},
        );

        final resolution = await resolver.resolve(
          localMutation: local,
          conflict: conflict,
        );

        expect(resolution, isA<RetryWithClientResolution>());
        final retry = resolution as RetryWithClientResolution;
        expect(retry.resolvedMutation.clientVersion, equals(4));
        expect(retry.resolvedMutation.payload['notes'], equals('Local notes'));
        expect(retry.resolvedMutation.status, equals(SyncStatus.pending));
      },
    );

    test(
      'server wins when serverUpdatedAt is newer than local updatedAt',
      () async {
        final local = makeMutation(updatedAt: t1, clientVersion: 5);
        final conflict = SyncTransportConflict(
          message: '409 Conflict',
          serverVersion: 4,
          serverUpdatedAt: t2,
          serverPayload: const <String, Object?>{'notes': 'Newer server'},
        );

        final resolution = await resolver.resolve(
          localMutation: local,
          conflict: conflict,
        );

        expect(resolution, isA<AcceptServerResolution>());
        final accepted = resolution as AcceptServerResolution;
        expect(accepted.serverVersion, equals(4));
        expect(accepted.serverUpdatedAt, equals(t2));
        expect(accepted.serverPayload?['notes'], equals('Newer server'));
      },
    );

    test(
      'equal timestamps break tie via clientVersion vs serverVersion',
      () async {
        final localHigher = makeMutation(updatedAt: t2, clientVersion: 5);
        final localEqual = makeMutation(updatedAt: t2, clientVersion: 3);
        final conflict = SyncTransportConflict(
          message: '409 Conflict',
          serverVersion: 3,
          serverUpdatedAt: t2,
          serverPayload: const <String, Object?>{'notes': 'Server'},
        );

        final higherResult = await resolver.resolve(
          localMutation: localHigher,
          conflict: conflict,
        );
        expect(higherResult, isA<RetryWithClientResolution>());
        expect(
          (higherResult as RetryWithClientResolution)
              .resolvedMutation
              .clientVersion,
          equals(6),
        );

        final equalResult = await resolver.resolve(
          localMutation: localEqual,
          conflict: conflict,
        );
        expect(equalResult, isA<AcceptServerResolution>());
      },
    );

    test(
      'missing serverUpdatedAt falls back to version, and missing both accepts server',
      () async {
        final local = makeMutation(updatedAt: t2, clientVersion: 4);

        final versionWins = await resolver.resolve(
          localMutation: local,
          conflict: const SyncTransportConflict(
            message: '409 Conflict',
            serverVersion: 2,
          ),
        );
        expect(versionWins, isA<RetryWithClientResolution>());

        final noMetadata = await resolver.resolve(
          localMutation: local,
          conflict: const SyncTransportConflict(message: '409 Conflict'),
        );
        expect(noMetadata, isA<AcceptServerResolution>());
      },
    );
  });
}
