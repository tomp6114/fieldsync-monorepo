import Flutter
import Foundation
import Network
import UIKit

/// Streams network path and battery telemetry over `com.fieldsync/device_telemetry`
/// using `NWPathMonitor` and `UIDevice`.
final class DeviceTelemetryStreamHandler: NSObject, FlutterStreamHandler {
    private let monitorQueue = DispatchQueue(label: "com.fieldsync.telemetry.network")
    private var pathMonitor: NWPathMonitor?
    private var eventSink: FlutterEventSink?
    private var lastPayload: [String: Any]?

    func onListen(
        withArguments arguments: Any?,
        eventSink events: @escaping FlutterEventSink
    ) -> FlutterError? {
        eventSink = events

        UIDevice.current.isBatteryMonitoringEnabled = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleBatteryChange),
            name: UIDevice.batteryLevelDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleBatteryChange),
            name: UIDevice.batteryStateDidChangeNotification,
            object: nil
        )

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            self?.emitCurrentSnapshot(path: path)
        }
        pathMonitor = monitor
        monitor.start(queue: monitorQueue)

        emitCurrentSnapshot(path: monitor.currentPath)
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        pathMonitor?.cancel()
        pathMonitor = nil
        NotificationCenter.default.removeObserver(self)
        eventSink = nil
        lastPayload = nil
        return nil
    }

    @objc private func handleBatteryChange() {
        emitCurrentSnapshot(path: pathMonitor?.currentPath)
    }

    private func emitCurrentSnapshot(path: NWPath?) {
        let isConnected = path?.status == .satisfied
        let networkType: String
        if !isConnected {
            networkType = "none"
        } else if path?.usesInterfaceType(.wifi) == true ||
            path?.usesInterfaceType(.wiredEthernet) == true {
            networkType = "wifi"
        } else if path?.usesInterfaceType(.cellular) == true {
            networkType = "cellular"
        } else {
            networkType = "none"
        }

        let isMetered = isConnected && ((path?.isExpensive == true) || (path?.isConstrained == true))

        let rawLevel = UIDevice.current.batteryLevel
        let batteryLevel = rawLevel >= 0 ? Int((rawLevel * 100.0).rounded()) : 100
        let batteryState = UIDevice.current.batteryState
        let isCharging = batteryState == .charging || batteryState == .full
        let isLowBattery = batteryLevel <= 15 && !isCharging

        let payload: [String: Any] = [
            "isConnected": isConnected,
            "networkType": networkType,
            "isMetered": isMetered,
            "batteryLevel": min(max(batteryLevel, 0), 100),
            "isLowBattery": isLowBattery,
        ]

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let last = self.lastPayload, NSDictionary(dictionary: last).isEqual(to: payload) {
                return
            }
            self.lastPayload = payload
            self.eventSink?(payload)
        }
    }
}
