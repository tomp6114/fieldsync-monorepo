import 'package:flutter/services.dart';

/// Dart wrapper around the custom `com.fieldsync/background_sync` MethodChannel
/// backed by Android `WorkManager`.
class BackgroundSyncChannel {
  BackgroundSyncChannel({MethodChannel? methodChannel})
    : _methodChannel = methodChannel ?? const MethodChannel(channelName);

  static const String channelName = 'com.fieldsync/background_sync';

  final MethodChannel _methodChannel;

  /// Enqueues a one-time background outbox flush after [delaySeconds] once a
  /// connected network is available.
  Future<void> scheduleOneTimeSync({required int delaySeconds}) async {
    if (delaySeconds < 0) {
      throw ArgumentError.value(
        delaySeconds,
        'delaySeconds',
        'Must be non-negative',
      );
    }
    await _methodChannel.invokeMethod<void>(
      'scheduleOneTimeSync',
      <String, Object?>{'delaySeconds': delaySeconds},
    );
  }

  /// Cancels any pending scheduled outbox flush work request.
  Future<void> cancelScheduledSync() {
    return _methodChannel.invokeMethod<void>('cancelScheduledSync');
  }
}
