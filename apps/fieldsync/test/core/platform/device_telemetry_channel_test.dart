import 'dart:async';

import 'package:fieldsync/core/platform/device_telemetry_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DeviceTelemetrySnapshot', () {
    test('parses valid wifi, cellular, and none maps accurately', () {
      final wifi =
          DeviceTelemetrySnapshot.fromChannelMap(const <Object?, Object?>{
            'isConnected': true,
            'networkType': 'wifi',
            'isMetered': false,
            'batteryLevel': 78,
            'isLowBattery': false,
          });
      expect(wifi.isConnected, isTrue);
      expect(wifi.networkType, equals(NetworkType.wifi));
      expect(wifi.isMetered, isFalse);
      expect(wifi.batteryLevel, equals(78));
      expect(wifi.isLowBattery, isFalse);

      final cellular =
          DeviceTelemetrySnapshot.fromChannelMap(const <Object?, Object?>{
            'isConnected': true,
            'networkType': 'cellular',
            'isMetered': true,
            'batteryLevel': 15,
            'isLowBattery': true,
          });
      expect(cellular.networkType, equals(NetworkType.cellular));
      expect(cellular.isMetered, isTrue);
      expect(cellular.isLowBattery, isTrue);

      final offline =
          DeviceTelemetrySnapshot.fromChannelMap(const <Object?, Object?>{
            'isConnected': false,
            'networkType': 'unknown',
            'isMetered': false,
            'batteryLevel': 150,
            'isLowBattery': false,
          });
      expect(offline.isConnected, isFalse);
      expect(offline.networkType, equals(NetworkType.none));
      expect(offline.batteryLevel, equals(100));
    });

    test(
      'shouldAutoSync enforces connectivity, battery, and wifi-only policies',
      () {
        const healthyWifi = DeviceTelemetrySnapshot(
          isConnected: true,
          networkType: NetworkType.wifi,
          isMetered: false,
          batteryLevel: 80,
          isLowBattery: false,
        );
        const meteredCellular = DeviceTelemetrySnapshot(
          isConnected: true,
          networkType: NetworkType.cellular,
          isMetered: true,
          batteryLevel: 80,
          isLowBattery: false,
        );
        const lowBatteryWifi = DeviceTelemetrySnapshot(
          isConnected: true,
          networkType: NetworkType.wifi,
          isMetered: false,
          batteryLevel: 12,
          isLowBattery: true,
        );
        const disconnected = DeviceTelemetrySnapshot(
          isConnected: false,
          networkType: NetworkType.none,
          isMetered: false,
          batteryLevel: 90,
          isLowBattery: false,
        );

        expect(healthyWifi.shouldAutoSync(), isTrue);
        expect(healthyWifi.shouldAutoSync(wifiOnly: true), isTrue);

        expect(meteredCellular.shouldAutoSync(), isTrue);
        expect(meteredCellular.shouldAutoSync(wifiOnly: true), isFalse);

        expect(lowBatteryWifi.shouldAutoSync(), isFalse);
        expect(disconnected.shouldAutoSync(), isFalse);
      },
    );
  });

  group('DeviceTelemetryChannel', () {
    const channelName = DeviceTelemetryChannel.channelName;
    const methodChannel = MethodChannel(channelName);

    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            methodChannel,
            (MethodCall call) async => null,
          );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
    });

    test(
      'streams decoded DeviceTelemetrySnapshot events from EventChannel',
      () async {
        final channel = DeviceTelemetryChannel();
        final events = <DeviceTelemetrySnapshot>[];
        final completer = Completer<void>();

        final sub = channel.telemetryStream.listen((snapshot) {
          events.add(snapshot);
          if (events.length == 2 && !completer.isCompleted) {
            completer.complete();
          }
        });
        addTearDown(sub.cancel);

        Future<void> emitNative(Object? payload) {
          final encoded = const StandardMethodCodec().encodeSuccessEnvelope(
            payload,
          );
          return TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(channelName, encoded, (ByteData? _) {});
        }

        await emitNative(<String, Object?>{
          'isConnected': true,
          'networkType': 'wifi',
          'isMetered': false,
          'batteryLevel': 92,
          'isLowBattery': false,
        });
        await emitNative(<String, Object?>{
          'isConnected': false,
          'networkType': 'none',
          'isMetered': false,
          'batteryLevel': 14,
          'isLowBattery': true,
        });

        await completer.future;

        expect(events, hasLength(2));
        expect(events[0].networkType, equals(NetworkType.wifi));
        expect(events[0].batteryLevel, equals(92));
        expect(events[1].isConnected, isFalse);
        expect(events[1].isLowBattery, isTrue);
      },
    );
  });
}
