package com.fieldsync.fieldsync

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit

/**
 * Schedules and cancels background outbox flush requests via Android
 * [WorkManager] for the `com.fieldsync/background_sync` [MethodChannel].
 */
class SyncWorkScheduler(
    private val context: Context,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val UNIQUE_WORK_NAME = "fieldsync_outbox_flush"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "scheduleOneTimeSync" -> {
                val delaySeconds = call.argument<Int>("delaySeconds") ?: 0
                if (delaySeconds < 0) {
                    result.error(
                        "INVALID_ARGUMENT",
                        "delaySeconds must be non-negative",
                        null,
                    )
                    return
                }
                scheduleOneTimeSync(delaySeconds)
                result.success(null)
            }

            "cancelScheduledSync" -> {
                cancelScheduledSync()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    private fun scheduleOneTimeSync(delaySeconds: Int) {
        val constraints = Constraints.Builder()
            .setRequiredNetworkType(NetworkType.CONNECTED)
            .build()

        val request = OneTimeWorkRequestBuilder<SyncOutboxWorker>()
            .setConstraints(constraints)
            .setInitialDelay(delaySeconds.toLong(), TimeUnit.SECONDS)
            .addTag(UNIQUE_WORK_NAME)
            .build()

        WorkManager.getInstance(context).enqueueUniqueWork(
            UNIQUE_WORK_NAME,
            ExistingWorkPolicy.KEEP,
            request,
        )
    }

    private fun cancelScheduledSync() {
        WorkManager.getInstance(context).cancelUniqueWork(UNIQUE_WORK_NAME)
    }
}

/**
 * Background [Worker] executed by Android [WorkManager] once network
 * constraints are satisfied.
 */
class SyncOutboxWorker(
    context: Context,
    params: WorkerParameters,
) : Worker(context, params) {
    override fun doWork(): Result {
        // Entry point for headless background outbox flush when app is terminated.
        return Result.success()
    }
}
