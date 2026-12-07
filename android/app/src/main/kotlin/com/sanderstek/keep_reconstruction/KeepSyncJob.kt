package com.sanderstek.keep_reconstruction

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

// Android manages the wakeup/network window. This service never runs a
// persistent foreground notification or changes battery optimization settings.
// When Keep has an Activity, reuse its vault owner. A cold job has its own
// temporary engine, and Activity startup waits for its vault to close.
class KeepSyncJob : JobService() {
    companion object {
        private const val ID = 0x4b5359
        private const val CHANNEL = "keep/background-sync"
        private var ui: MethodChannel? = null
        private var ready = false
        private var headless = false
        private val waiting = mutableListOf<MethodChannel.Result>()

        fun attach(context: Context, engine: FlutterEngine): MethodChannel {
            val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            ui = channel
            ready = false
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "awaitIdle" -> if (headless) waiting.add(result) else result.success(null)
                    "ready" -> { if (ui === channel) ready = true; result.success(null) }
                    "notReady" -> { if (ui === channel) ready = false; result.success(null) }
                    "schedule" -> {
                        schedule(context, call.arguments == true)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
            return channel
        }

        fun detach(channel: MethodChannel?) {
            if (ui === channel) {
                ui = null
                ready = false
            }
            channel?.setMethodCallHandler(null)
        }

        private fun schedule(context: Context, enabled: Boolean) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (!enabled) {
                scheduler.cancel(ID)
                return
            }
            if (scheduler.getPendingJob(ID) != null) return
            scheduler.schedule(
                JobInfo.Builder(ID, ComponentName(context, KeepSyncJob::class.java))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .apply { if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) setRequiresBatteryNotLow(true) }
                    .setPeriodic(JobInfo.getMinPeriodMillis(), JobInfo.getMinFlexMillis())
                    .setPersisted(true)
                    .build()
            )
        }
    }

    private var parameters: JobParameters? = null
    private var engine: FlutterEngine? = null
    private var stopped = false
    private var runningChannel: MethodChannel? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (parameters != null) return false
        val activity = ui
        if (activity != null && !ready) return false // Opening the app will pull immediately.
        parameters = params
        stopped = false
        if (activity != null) {
            runningChannel = activity
            activity.invokeMethod("run", null, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    val data = result as? Map<*, *>
                    finish(data?.get("success") == true, (data?.get("changes") as? Number)?.toInt() ?: 0)
                }
                override fun error(code: String, message: String?, details: Any?) = finish(false)
                override fun notImplemented() = finish(false)
            })
        } else {
            headless = true
            try {
                val worker = FlutterEngine(applicationContext)
                engine = worker
                val channel = MethodChannel(worker.dartExecutor.binaryMessenger, CHANNEL)
                runningChannel = channel
                channel.setMethodCallHandler { call, result ->
                        if (call.method != "complete") {
                            result.notImplemented()
                        } else {
                            val paired = call.argument<Boolean>("paired") != false
                            val success = call.argument<Boolean>("success") == true
                            val changes = call.argument<Int>("changes") ?: 0
                            result.success(null)
                            if (!paired) schedule(applicationContext, false)
                            // Let the channel respond before destroying its engine.
                            android.os.Handler(mainLooper).post { finish(success, changes) }
                        }
                    }
                val loader = FlutterInjector.instance().flutterLoader()
                worker.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "keepBackgroundSync")
                )
            } catch (_: Exception) {
                android.os.Handler(mainLooper).post { finish(false) }
            }
        }
        return true
    }

    private fun finish(success: Boolean, changes: Int = 0) {
        val params = parameters ?: return
        parameters = null
        Log.i("KeepSync", "Scheduled sync ${if (success) "completed" else "deferred"}; applied=${changes}; cold=${engine != null}")
        engine?.destroy()
        engine = null
        runningChannel = null
        if (headless) {
            headless = false
            val callbacks = waiting.toList()
            waiting.clear()
            callbacks.forEach { it.success(null) }
        }
        // onStopJob already returned the scheduler's retry decision. Dart can
        // still finish releasing its vault afterward, so only a job that
        // retained its scheduler ownership sends jobFinished.
        if (!stopped) jobFinished(params, !success)
    }

    override fun onStopJob(params: JobParameters): Boolean {
        // Stop network work when Android withdraws the job. A cold engine
        // still releases its vault normally before Activity startup proceeds.
        stopped = true
        runningChannel?.invokeMethod("stop", null)
        return true
    }
}
