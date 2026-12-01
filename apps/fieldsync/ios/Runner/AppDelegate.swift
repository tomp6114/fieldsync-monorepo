import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
    private let telemetryChannelName = "com.fieldsync/device_telemetry"
    private let backgroundSyncChannelName = "com.fieldsync/background_sync"
    private let telemetryHandler = DeviceTelemetryStreamHandler()

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        GeneratedPluginRegistrant.register(with: self)

        if let controller = window?.rootViewController as? FlutterViewController {
            let messenger = controller.binaryMessenger

            let telemetryChannel = FlutterEventChannel(
                name: telemetryChannelName,
                binaryMessenger: messenger
            )
            telemetryChannel.setStreamHandler(telemetryHandler)

            let syncChannel = FlutterMethodChannel(
                name: backgroundSyncChannelName,
                binaryMessenger: messenger
            )
            syncChannel.setMethodCallHandler { call, result in
                switch call.method {
                case "scheduleOneTimeSync":
                    let args = call.arguments as? [String: Any]
                    let delaySeconds = args?["delaySeconds"] as? Int ?? 0
                    if delaySeconds < 0 {
                        result(
                            FlutterError(
                                code: "INVALID_ARGUMENT",
                                message: "delaySeconds must be non-negative",
                                details: nil
                            )
                        )
                        return
                    }
                    result(nil)
                case "cancelScheduledSync":
                    result(nil)
                default:
                    result(FlutterMethodNotImplemented)
                }
            }
        }

        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }
}
