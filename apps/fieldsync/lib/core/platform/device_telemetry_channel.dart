import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Active transport type reported by native platform telemetry.
enum NetworkType { wifi, cellular, none }

/// Immutable snapshot of device network and battery telemetry.
@immutable
class DeviceTelemetrySnapshot extends Equatable {
  const DeviceTelemetrySnapshot({
    required this.isConnected,
    required this.networkType,
    required this.isMetered,
    required this.batteryLevel,
    required this.isLowBattery,
  });

  /// Parses the map payload emitted over `com.fieldsync/device_telemetry`.
  factory DeviceTelemetrySnapshot.fromChannelMap(Map<Object?, Object?> map) {
    final rawType = map['networkType'];
    final networkType = switch (rawType is String
        ? rawType.toLowerCase()
        : '') {
      'wifi' => NetworkType.wifi,
      'cellular' => NetworkType.cellular,
      _ => NetworkType.none,
    };

    final rawBattery = map['batteryLevel'];
    final parsedBattery = rawBattery is int
        ? rawBattery
        : (rawBattery is num ? rawBattery.toInt() : 100);

    return DeviceTelemetrySnapshot(
      isConnected: map['isConnected'] == true,
      networkType: networkType,
      isMetered: map['isMetered'] == true,
      batteryLevel: parsedBattery.clamp(0, 100),
      isLowBattery: map['isLowBattery'] == true,
    );
  }

  final bool isConnected;
  final NetworkType networkType;
  final bool isMetered;
  final int batteryLevel;
  final bool isLowBattery;

  /// Evaluates FieldSync's auto-sync policy:
  /// - Requires `isConnected && !isLowBattery`.
  /// - When [wifiOnly] is enabled, also requires an unmetered Wi-Fi network.
  bool shouldAutoSync({bool wifiOnly = false}) {
    if (!isConnected || isLowBattery) {
      return false;
    }
    if (wifiOnly && (networkType != NetworkType.wifi || isMetered)) {
      return false;
    }
    return true;
  }

  @override
  List<Object?> get props => <Object?>[
    isConnected,
    networkType,
    isMetered,
    batteryLevel,
    isLowBattery,
  ];
}

/// Dart wrapper around the custom `com.fieldsync/device_telemetry` EventChannel.
class DeviceTelemetryChannel {
  DeviceTelemetryChannel({EventChannel? eventChannel})
    : _eventChannel = eventChannel ?? const EventChannel(channelName);

  static const String channelName = 'com.fieldsync/device_telemetry';

  final EventChannel _eventChannel;

  /// Broadcast-compatible stream of native [DeviceTelemetrySnapshot] updates.
  Stream<DeviceTelemetrySnapshot> get telemetryStream {
    return _eventChannel
        .receiveBroadcastStream()
        .expand<DeviceTelemetrySnapshot>((Object? event) {
          if (event is Map<Object?, Object?>) {
            return <DeviceTelemetrySnapshot>[
              DeviceTelemetrySnapshot.fromChannelMap(event),
            ];
          }
          return const <DeviceTelemetrySnapshot>[];
        });
  }
}
