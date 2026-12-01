package com.fieldsync.fieldsync

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val TELEMETRY_CHANNEL = "com.fieldsync/device_telemetry"
        private const val BACKGROUND_SYNC_CHANNEL = "com.fieldsync/background_sync"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val messenger = flutterEngine.dartExecutor.binaryMessenger

        EventChannel(messenger, TELEMETRY_CHANNEL).setStreamHandler(
            DeviceTelemetryStreamHandler(applicationContext),
        )

        MethodChannel(messenger, BACKGROUND_SYNC_CHANNEL).setMethodCallHandler(
            SyncWorkScheduler(applicationContext),
        )
    }
}
