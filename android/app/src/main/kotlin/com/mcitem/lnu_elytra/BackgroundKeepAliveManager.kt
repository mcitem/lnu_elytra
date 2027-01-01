package com.mcitem.lnu_elytra

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Coordinates Dart's `lnu_elytra/background_keep_alive` channel with
 * [KeepAliveService] and Android 13+ notification permission prompting.
 */
class BackgroundKeepAliveManager(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    private val appContext = activity.applicationContext
    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private var requestedNotificationPermission = false

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "sync") {
            result.notImplemented()
            return
        }
        val active = call.argument<Boolean>("active") ?: false
        if (!active) {
            stopService()
            result.success(true)
            return
        }
        val title = call.argument<String>("title").orEmpty()
        val text = call.argument<String>("text").orEmpty()
        maybeRequestNotificationPermission()
        val started = startOrUpdateService(title, text)
        result.success(started)
    }

    private fun maybeRequestNotificationPermission() {
        if (requestedNotificationPermission) return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (activity.isFinishing || activity.isDestroyed) return
        if (activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        requestedNotificationPermission = true
        try {
            activity.requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_CODE_NOTIFICATIONS,
            )
        } catch (_: Throwable) {
            // Foreground service can still keep the process alive if prompting fails.
        }
    }

    private fun startOrUpdateService(title: String, text: String): Boolean {
        val intent = Intent(appContext, KeepAliveService::class.java).apply {
            action = KeepAliveService.ACTION_START_OR_UPDATE
            putExtra(KeepAliveService.EXTRA_TITLE, title)
            putExtra(KeepAliveService.EXTRA_TEXT, text)
        }
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                appContext.startForegroundService(intent)
            } else {
                appContext.startService(intent)
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun stopService() {
        try {
            appContext.stopService(Intent(appContext, KeepAliveService::class.java))
        } catch (_: Throwable) {
            // Ignore teardown errors.
        }
    }

    fun dispose(stop: Boolean) {
        channel.setMethodCallHandler(null)
        if (stop) {
            stopService()
        }
    }

    companion object {
        private const val CHANNEL_NAME = "lnu_elytra/background_keep_alive"
        private const val REQUEST_CODE_NOTIFICATIONS = 2001
    }
}
