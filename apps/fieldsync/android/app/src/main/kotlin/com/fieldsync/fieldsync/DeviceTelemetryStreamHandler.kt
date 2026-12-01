package com.fieldsync.fieldsync

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

/**
 * Streams real-time network connectivity and battery telemetry over
 * `com.fieldsync/device_telemetry` using Android's [ConnectivityManager] and
 * [BatteryManager].
 */
class DeviceTelemetryStreamHandler(
    private val context: Context,
) : EventChannel.StreamHandler {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val connectivityManager =
        context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    private var eventSink: EventChannel.EventSink? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var batteryReceiver: BroadcastReceiver? = null
    private var lastSnapshot: Map<String, Any>? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        eventSink = events
        registerNetworkCallback()
        registerBatteryReceiver()
        emitCurrentSnapshot()
    }

    override fun onCancel(arguments: Any?) {
        unregisterNetworkCallback()
        unregisterBatteryReceiver()
        eventSink = null
        lastSnapshot = null
    }

    private fun registerNetworkCallback() {
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) = emitCurrentSnapshot()
            override fun onLost(network: Network) = emitCurrentSnapshot()
            override fun onCapabilitiesChanged(
                network: Network,
                networkCapabilities: NetworkCapabilities,
            ) = emitCurrentSnapshot()
        }
        networkCallback = callback
        connectivityManager.registerDefaultNetworkCallback(callback)
    }

    private fun unregisterNetworkCallback() {
        networkCallback?.let { callback ->
            runCatching { connectivityManager.unregisterNetworkCallback(callback) }
        }
        networkCallback = null
    }

    private fun registerBatteryReceiver() {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                emitCurrentSnapshot()
            }
        }
        batteryReceiver = receiver
        context.registerReceiver(receiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    }

    private fun unregisterBatteryReceiver() {
        batteryReceiver?.let { receiver ->
            runCatching { context.unregisterReceiver(receiver) }
        }
        batteryReceiver = null
    }

    private fun emitCurrentSnapshot() {
        val snapshot = readSnapshot()
        if (snapshot == lastSnapshot) {
            return
        }
        lastSnapshot = snapshot
        mainHandler.post {
            eventSink?.success(snapshot)
        }
    }

    private fun readSnapshot(): Map<String, Any> {
        val activeNetwork = connectivityManager.activeNetwork
        val capabilities = activeNetwork?.let { connectivityManager.getNetworkCapabilities(it) }

        val isConnected = capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
        val networkType = when {
            !isConnected -> "none"
            capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true ||
                capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true -> "wifi"
            capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true -> "cellular"
            else -> "none"
        }
        val isMetered = isConnected && connectivityManager.isActiveNetworkMetered

        val batteryIntent = context.registerReceiver(
            null,
            IntentFilter(Intent.ACTION_BATTERY_CHANGED),
        )
        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val batteryLevel = if (level >= 0 && scale > 0) {
            ((level * 100f) / scale).toInt().coerceIn(0, 100)
        } else {
            100
        }

        val status = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL
        val isLowBattery = batteryLevel <= 15 && !isCharging

        return mapOf(
            "isConnected" to isConnected,
            "networkType" to networkType,
            "isMetered" to isMetered,
            "batteryLevel" to batteryLevel,
            "isLowBattery" to isLowBattery,
        )
    }
}
