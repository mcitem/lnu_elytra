package com.mcitem.lnu_elytra

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

internal data class WebLoginConfig(
    val sessionId: Long,
    val initialUrl: String,
    val origin: String,
    val teachingRoot: String,
    val remember: Boolean,
) {
    val isCsvpn: Boolean
        get() = teachingRoot.isNotEmpty()
}

/**
 * In-process bridge coordinating Flutter's MethodChannel in [MainActivity]
 * with the separate Recents-card [WebLoginActivity].
 */
internal object WebLoginBridge {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var nextSessionId = 1L

    @Volatile
    var activeConfig: WebLoginConfig? = null
        private set

    @Volatile
    var isDetached: Boolean = false
        private set

    @Volatile
    var lastUrl: String? = null
        private set

    @Volatile
    var isMainActivityResumed: Boolean = false

    @Volatile
    var mainTaskId: Int = -1

    @Volatile
    var themeMode: String = "system"
        private set

    private var channel: MethodChannel? = null
    private var webActivityRef: WeakReference<WebLoginActivity>? = null

    fun bindChannel(channel: MethodChannel) {
        this.channel = channel
    }

    fun unbindChannel(channel: MethodChannel, closeWindow: Boolean) {
        if (this.channel === channel) {
            this.channel = null
            if (closeWindow) {
                close()
            }
        }
    }

    fun attachActivity(activity: WebLoginActivity) {
        webActivityRef = WeakReference(activity)
    }

    fun detachActivity(
        activity: WebLoginActivity,
        sessionId: Long?,
        notifyClosed: Boolean,
        preserveSession: Boolean = false,
    ) {
        val current = webActivityRef?.get()
        if (current === activity) {
            webActivityRef = null
        }
        if (preserveSession) return
        val isCurrentSession = sessionId != null && activeConfig?.sessionId == sessionId
        if (isCurrentSession) {
            activeConfig = null
            isDetached = false
            lastUrl = null
            if (notifyClosed) {
                invokeChannel("closed", null)
            }
        }
    }

    fun updateLastUrl(sessionId: Long?, url: String?) {
        if (sessionId == null || url.isNullOrEmpty()) return
        if (activeConfig?.sessionId == sessionId) {
            lastUrl = url
        }
    }

    fun markDetached(sessionId: Long?) {
        if (sessionId != null && activeConfig?.sessionId == sessionId) {
            isDetached = true
        }
    }

    fun open(
        hostActivity: Activity,
        url: String,
        origin: String,
        teachingRoot: String,
        remember: Boolean,
        themeMode: String? = null,
    ): Boolean {
        if (themeMode != null) {
            this.themeMode = themeMode
        }
        val sessionId = nextSessionId++
        val config = WebLoginConfig(
            sessionId = sessionId,
            initialUrl = url,
            origin = origin,
            teachingRoot = teachingRoot,
            remember = remember,
        )
        activeConfig = config
        isDetached = false
        lastUrl = url

        val existing = webActivityRef?.get()
        if (existing != null && !existing.isFinishing && !existing.isDestroyed) {
            existing.reloadSession(config)
            if (moveAppTaskToFront(hostActivity, existing.taskId, WebLoginActivity::class.java.name)) {
                return true
            }
        }
        return launchCardIntent(hostActivity, sessionId)
    }

    fun stop() {
        if (activeConfig != null) {
            isDetached = true
        }
        val webActivity = webActivityRef?.get()
        if (webActivity != null && !webActivity.isFinishing && !webActivity.isDestroyed) {
            webActivity.onSessionDetached()
        }
    }

    fun close() {
        activeConfig = null
        isDetached = false
        lastUrl = null
        val webActivity = webActivityRef?.get()
        if (webActivity != null && !webActivity.isFinishing && !webActivity.isDestroyed) {
            webActivity.closeSilentlyAndRemoveTask()
        }
    }

    fun enterTeaching() {
        webActivityRef?.get()?.enterTeaching()
    }

    fun sync() {
        webActivityRef?.get()?.sync()
    }

    fun updateThemeMode(mode: String) {
        themeMode = mode
        webActivityRef?.get()?.refreshTheme()
    }

    fun focus(hostActivity: Activity) {
        val webActivity = webActivityRef?.get()
        if (webActivity == null || webActivity.isFinishing || webActivity.isDestroyed) {
            if (activeConfig != null && launchCardIntent(hostActivity, sessionId = null)) {
                return
            }
            activeConfig = null
            isDetached = false
            lastUrl = null
            invokeChannel("closed", null)
            return
        }
        if (moveAppTaskToFront(hostActivity, webActivity.taskId, WebLoginActivity::class.java.name)) {
            return
        }
        launchCardIntent(hostActivity, sessionId = null)
    }

    fun bringMainTaskToFront(caller: Activity): Boolean {
        return moveAppTaskToFront(caller, mainTaskId, MainActivity::class.java.name)
    }

    private fun moveAppTaskToFront(
        context: Context,
        targetTaskId: Int,
        baseActivityClassName: String,
    ): Boolean {
        return try {
            val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
                ?: return false
            val tasks = am.appTasks ?: return false
            val byId = if (targetTaskId >= 0) {
                tasks.firstOrNull { appTask ->
                    val info = appTask.taskInfo
                    val id = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        info.taskId
                    } else {
                        @Suppress("DEPRECATION")
                        info.id
                    }
                    id == targetTaskId
                }
            } else {
                null
            }
            val match = byId ?: tasks.firstOrNull { appTask ->
                appTask.taskInfo.baseActivity?.className == baseActivityClassName
            } ?: return false
            match.moveToFront()
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun notify(sessionId: Long, event: String, text: String = "") {
        val dispatch = Runnable {
            if (activeConfig?.sessionId == sessionId) {
                channel?.invokeMethod(event, text)
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            dispatch.run()
        } else {
            mainHandler.post(dispatch)
        }
    }

    private fun invokeChannel(method: String, arguments: Any?) {
        val dispatch = Runnable {
            channel?.invokeMethod(method, arguments)
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            dispatch.run()
        } else {
            mainHandler.post(dispatch)
        }
    }

    private fun launchCardIntent(hostActivity: Activity, sessionId: Long?): Boolean {
        return try {
            val intent = Intent(hostActivity, WebLoginActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_NEW_DOCUMENT or
                        Intent.FLAG_ACTIVITY_REORDER_TO_FRONT,
                )
                if (sessionId != null) {
                    putExtra(WebLoginActivity.EXTRA_SESSION_ID, sessionId)
                }
            }
            hostActivity.startActivity(intent)
            true
        } catch (_: Throwable) {
            false
        }
    }
}

/**
 * Native Android WebView login manager implementing the `lnu_elytra/web_login`
 * MethodChannel protocol backed by an independent Recents-card [WebLoginActivity].
 */
class WebLoginManager(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, CHANNEL_NAME)

    init {
        channel.setMethodCallHandler(this)
        WebLoginBridge.bindChannel(channel)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "open", "openCsvpn" -> {
                val vpn = call.method == "openCsvpn"
                val url = call.argument<String>("url")
                val remember = call.argument<Boolean>("remember")
                if (url == null || remember == null) {
                    result.error("arguments", "Missing url or remember argument", null)
                    return
                }
                if (!isValidStartUrl(url, vpn)) {
                    result.error("url", "Invalid login URL", null)
                    return
                }
                val origin = extractOrigin(url)
                if (origin == null) {
                    result.error("url", "Invalid login origin", null)
                    return
                }
                val teachingRoot = if (vpn) {
                    val idx = url.indexOf(CSVPN_SSO_SUFFIX)
                    if (idx <= 0) {
                        result.error("url", "Invalid CSVPN SSO URL", null)
                        return
                    }
                    url.substring(0, idx) + "/"
                } else {
                    ""
                }

                val launched = WebLoginBridge.open(
                    hostActivity = activity,
                    url = url,
                    origin = origin,
                    teachingRoot = teachingRoot,
                    remember = remember,
                    themeMode = call.argument<String>("themeMode"),
                )
                if (!launched) {
                    result.error("launch", "Failed to launch WebLoginActivity", null)
                    return
                }
                result.success(null)
            }

            "stop" -> {
                // Keep the independent webpage card open (parity with Windows) and
                // return focus to MainActivity for account confirmation.
                WebLoginBridge.stop()
                result.success(null)
            }

            "close" -> {
                WebLoginBridge.close()
                result.success(null)
            }

            "enterTeaching" -> {
                WebLoginBridge.enterTeaching()
                result.success(null)
            }

            "sync" -> {
                WebLoginBridge.sync()
                result.success(null)
            }

            "focus" -> {
                WebLoginBridge.focus(activity)
                result.success(null)
            }

            "setThemeMode" -> {
                val mode = call.argument<String>("themeMode") ?: "system"
                WebLoginBridge.updateThemeMode(mode)
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    fun dispose(closeWindow: Boolean) {
        channel.setMethodCallHandler(null)
        WebLoginBridge.unbindChannel(channel, closeWindow)
    }

    companion object {
        private const val CHANNEL_NAME = "lnu_elytra/web_login"
        private const val CSVPN_PREFIX = "https://csvpn.lingnan.edu.cn/http/"
        private const val CSVPN_SSO_SUFFIX = "/sso/jziotlogin"

        private fun isValidStartUrl(url: String, vpn: Boolean): Boolean {
            if (!url.startsWith("https://") && !url.startsWith("http://")) {
                return false
            }
            if (vpn) {
                return url.startsWith(CSVPN_PREFIX) && url.contains(CSVPN_SSO_SUFFIX)
            }
            return true
        }

        private fun extractOrigin(rawUrl: String): String? {
            val uri = Uri.parse(rawUrl)
            val scheme = uri.scheme?.lowercase() ?: return null
            if (scheme != "http" && scheme != "https") return null
            val authority = uri.encodedAuthority ?: return null
            if (authority.isEmpty() || uri.userInfo != null) return null
            return "$scheme://$authority/"
        }
    }
}
