import 'package:fieldsync/core/platform/background_sync_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BackgroundSyncChannel', () {
    const channel = MethodChannel(BackgroundSyncChannel.channelName);
    late List<MethodCall> recordedCalls;
    late BackgroundSyncChannel syncChannel;

    setUp(() {
      recordedCalls = <MethodCall>[];
      syncChannel = BackgroundSyncChannel();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            recordedCalls.add(call);
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test(
      'scheduleOneTimeSync invokes method channel with delaySeconds',
      () async {
        await syncChannel.scheduleOneTimeSync(delaySeconds: 45);

        expect(recordedCalls, hasLength(1));
        expect(recordedCalls.first.method, equals('scheduleOneTimeSync'));
        expect(
          recordedCalls.first.arguments,
          equals(<String, Object?>{'delaySeconds': 45}),
        );
      },
    );

    test(
      'scheduleOneTimeSync throws ArgumentError when delaySeconds is negative',
      () async {
        await expectLater(
          () => syncChannel.scheduleOneTimeSync(delaySeconds: -1),
          throwsArgumentError,
        );
        expect(recordedCalls, isEmpty);
      },
    );

    test(
      'cancelScheduledSync invokes cancelScheduledSync on method channel',
      () async {
        await syncChannel.cancelScheduledSync();

        expect(recordedCalls, hasLength(1));
        expect(recordedCalls.first.method, equals('cancelScheduledSync'));
      },
    );
  });
}
