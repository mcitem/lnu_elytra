package com.mcitem.lnu_elytra

import android.app.Activity
import android.app.ActivityManager
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher

/**
 * Independent document-style Activity hosting the teaching/CSVPN login WebView
 * in its own Android Recents task card within the same process as [MainActivity].
 *
 * After login verification succeeds, [onSessionDetached] stops cookie forwarding
 * while keeping the webpage alive in its separate task card (matching Windows
 * multi-window behavior) and brings [MainActivity] back to the foreground.
 */
class WebLoginActivity : Activity() {
    private val mainHandler = Handler(Looper.getMainLooper())

    private var config: WebLoginConfig? = null
    private var listening = true
    private var attemptedSso = false
    private var silentClose = false
    private var cleanedUp = false
    private var inForeground = false
    private var backCallback: OnBackInvokedCallback? = null

    private var rootView: LinearLayout? = null
    private var toolbarView: LinearLayout? = null
    private var dividerView: View? = null
    private var closeButton: TextView? = null
    private var backButton: TextView? = null
    private var titleView: TextView? = null
    private var subtitleView: TextView? = null
    private var enterButton: TextView? = null
    private var returnButton: TextView? = null
    private var reloadButton: TextView? = null
    private var progressBar: ProgressBar? = null
    private var webView: WebView? = null

    val isInForeground: Boolean
        get() = inForeground && !isFinishing && !isDestroyed

    override fun onCreate(savedInstanceState: Bundle?) {
        val isDark = isNightMode()
        setTheme(
            if (isDark) {
                android.R.style.Theme_DeviceDefault_NoActionBar
            } else {
                android.R.style.Theme_DeviceDefault_Light_NoActionBar
            },
        )
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        super.onCreate(savedInstanceState)

        val initialConfig = WebLoginBridge.activeConfig
        if (initialConfig == null) {
            // Cold-restored Recents card after process death with no active session.
            silentClose = true
            finishAndRemoveTask()
            return
        }

        @Suppress("DEPRECATION")
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)

        buildUi()
        registerBackHandler()
        WebLoginBridge.attachActivity(this)
        val restoredUrl = WebLoginBridge.lastUrl ?: savedInstanceState?.getString(STATE_LAST_URL)
        val isRestored = savedInstanceState != null || WebLoginBridge.isDetached
        loadConfig(
            initialConfig,
            startUrl = if (isRestored && !restoredUrl.isNullOrEmpty()) restoredUrl else initialConfig.initialUrl,
            detached = WebLoginBridge.isDetached,
            clearSessionData = !isRestored && !initialConfig.remember,
        )
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        val currentUrl = webView?.url ?: WebLoginBridge.lastUrl
        if (!currentUrl.isNullOrEmpty()) {
            WebLoginBridge.updateLastUrl(config?.sessionId, currentUrl)
            outState.putString(STATE_LAST_URL, currentUrl)
        }
    }

    override fun onNewIntent(intent: Intent?) {
        super.onNewIntent(intent)
        setIntent(intent)
        val requestedSessionId = intent?.getLongExtra(EXTRA_SESSION_ID, -1L) ?: -1L
        val latestConfig = WebLoginBridge.activeConfig
        if (requestedSessionId > 0 && latestConfig != null &&
            latestConfig.sessionId == requestedSessionId &&
            latestConfig.sessionId != config?.sessionId
        ) {
            loadConfig(latestConfig)
        }
    }

    override fun onResume() {
        super.onResume()
        inForeground = true
    }

    override fun onPause() {
        inForeground = false
        super.onPause()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        updateHeaderText()
        applyThemeColors()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        handleBackNavigation()
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent?): Boolean {
        if (keyCode == KeyEvent.KEYCODE_BACK && event != null && !event.isCanceled) {
            handleBackNavigation()
            return true
        }
        return super.onKeyUp(keyCode, event)
    }

    override fun onDestroy() {
        inForeground = false
        unregisterBackHandler()
        val finishing = isFinishing || silentClose
        cleanup(notifyClosed = finishing && !silentClose, preserveSession = !finishing)
        super.onDestroy()
    }

    private fun registerBackHandler() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val callback = OnBackInvokedCallback { handleBackNavigation() }
            backCallback = callback
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                OnBackInvokedDispatcher.PRIORITY_DEFAULT,
                callback,
            )
        }
    }

    private fun unregisterBackHandler() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val callback = backCallback
            backCallback = null
            if (callback != null) {
                try {
                    onBackInvokedDispatcher.unregisterOnBackInvokedCallback(callback)
                } catch (_: Throwable) {
                    // Ignore if dispatcher already torn down.
                }
            }
        }
    }

    private fun handleBackNavigation() {
        val wv = webView
        if (wv != null && wv.canGoBack()) {
            wv.goBack()
            return
        }
        if (!listening) {
            // Post-login browsing: return to MainActivity while keeping this card open.
            returnToMainApp()
        } else {
            finishAndRemoveTask()
        }
    }

    internal fun reloadSession(newConfig: WebLoginConfig) {
        mainHandler.post {
            if (isFinishing || isDestroyed) return@post
            if (config?.sessionId == newConfig.sessionId) return@post
            loadConfig(newConfig)
        }
    }

    internal fun refreshTheme() {
        mainHandler.post {
            if (isFinishing || isDestroyed) return@post
            applyThemeColors()
        }
    }

    fun onSessionDetached() {
        mainHandler.post {
            if (isFinishing || isDestroyed) return@post
            listening = false
            WebLoginBridge.markDetached(config?.sessionId)
            updateHeaderText()
            updateTaskLabel()
            if (isInForeground && !WebLoginBridge.isMainActivityResumed) {
                returnToMainApp()
            }
        }
    }

    fun enterTeaching() {
        mainHandler.post {
            val cfg = config ?: return@post
            if (cleanedUp || !listening || !cfg.isCsvpn) return@post
            attemptedSso = true
            webView?.loadUrl(cfg.initialUrl)
        }
    }

    fun sync() {
        mainHandler.post {
            val cfg = config ?: return@post
            if (cleanedUp || !listening) return@post
            val wv = webView ?: return@post
            val current = wv.url ?: return@post
            if (!current.startsWith(cfg.origin)) return@post

            // Portal and identity-provider pages never export a session.
            if (cfg.isCsvpn && !current.startsWith(cfg.teachingRoot)) {
                WebLoginBridge.notify(cfg.sessionId, "waiting")
                if (!attemptedSso && isPortal(cfg, current)) {
                    watchPortal(wv)
                }
                return@post
            }

            val cookieManager = CookieManager.getInstance()
            val merged = LinkedHashMap<String, String>()
            collectCookies(cookieManager.getCookie(cfg.origin), merged)
            if (cfg.initialUrl != cfg.origin) {
                collectCookies(cookieManager.getCookie(cfg.initialUrl), merged)
            }
            if (current != cfg.initialUrl && current != cfg.origin) {
                collectCookies(cookieManager.getCookie(current), merged)
            }

            val parts = ArrayList<String>()
            var hasId = false
            for ((name, value) in merged) {
                if (cfg.isCsvpn) {
                    if (name != CSVPN_TICKET_COOKIE) continue
                } else if (name !in TEACHING_COOKIES) {
                    continue
                }
                if (value.isEmpty() || value.indexOfAny(charArrayOf(';', '\r', '\n')) >= 0) {
                    continue
                }
                if (cfg.isCsvpn || name == "JSESSIONID") {
                    hasId = true
                }
                parts.add("$name=$value")
            }

            if (hasId) {
                if (cfg.remember) cookieManager.flush()
                WebLoginBridge.notify(cfg.sessionId, "session", parts.joinToString("; "))
            } else if (cfg.isCsvpn) {
                WebLoginBridge.notify(cfg.sessionId, "waiting")
            }
        }
    }

    fun closeSilentlyAndRemoveTask() {
        mainHandler.post {
            silentClose = true
            listening = false
            if (!isFinishing && !isDestroyed) {
                finishAndRemoveTask()
            }
        }
    }

    fun returnToMainApp() {
        mainHandler.post {
            if (isFinishing || isDestroyed) return@post
            if (WebLoginBridge.bringMainTaskToFront(this)) return@post
            try {
                val intent = Intent(this, MainActivity::class.java).apply {
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP,
                    )
                }
                startActivity(intent)
            } catch (_: Throwable) {
                // Ignore if MainActivity is unavailable.
            }
        }
    }

    private fun buildUi() {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
            setOnApplyWindowInsetsListener { view, insets ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    val bars = insets.getInsets(
                        WindowInsets.Type.systemBars() or WindowInsets.Type.ime(),
                    )
                    view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                } else {
                    @Suppress("DEPRECATION")
                    view.setPadding(
                        insets.systemWindowInsetLeft,
                        insets.systemWindowInsetTop,
                        insets.systemWindowInsetRight,
                        insets.systemWindowInsetBottom,
                    )
                }
                insets
            }
        }
        rootView = root

        val toolbar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(2), dp(4), dp(4), dp(4))
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(52),
            )
        }
        toolbarView = toolbar

        val closeBtn = makeIconButton("✕", "关闭网页窗口") {
            finishAndRemoveTask()
        }
        closeButton = closeBtn
        toolbar.addView(closeBtn)

        val backBtn = makeIconButton("←", "返回上一页") {
            val wv = webView
            if (wv != null && wv.canGoBack()) {
                wv.goBack()
            }
        }.apply {
            visibility = View.GONE
        }
        backButton = backBtn
        toolbar.addView(backBtn)

        val titleCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(4), 0, dp(6), 0)
            layoutParams = LinearLayout.LayoutParams(
                0,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                1f,
            )
        }
        val title = TextView(this).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14.5f)
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        val sub = TextView(this).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        titleView = title
        subtitleView = sub
        titleCol.addView(title)
        titleCol.addView(sub)
        toolbar.addView(titleCol)

        val enterBtn = makePillButton("进入教务") {
            enterTeaching()
        }.apply {
            visibility = View.GONE
        }
        enterButton = enterBtn
        toolbar.addView(
            enterBtn,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                marginEnd = dp(4)
            },
        )

        val returnBtn = makePillButton("回主界面") {
            returnToMainApp()
        }
        returnButton = returnBtn
        toolbar.addView(
            returnBtn,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                marginEnd = dp(2)
            },
        )

        val reloadBtn = makeIconButton("↻", "刷新并检测") {
            webView?.reload()
        }
        reloadButton = reloadBtn
        toolbar.addView(reloadBtn)

        root.addView(toolbar)

        val progress = ProgressBar(
            this,
            null,
            android.R.attr.progressBarStyleHorizontal,
        ).apply {
            max = 100
            visibility = View.GONE
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(2),
            )
        }
        progressBar = progress
        root.addView(progress)

        val divider = View(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                1,
            )
        }
        dividerView = divider
        root.addView(divider)

        val wv = createWebView()
        webView = wv
        root.addView(
            wv,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f,
            ),
        )

        setContentView(root)
        applyThemeColors()
    }

    private fun loadConfig(
        nextConfig: WebLoginConfig,
        startUrl: String = nextConfig.initialUrl,
        detached: Boolean = false,
        clearSessionData: Boolean = !nextConfig.remember,
    ) {
        config = nextConfig
        listening = !detached
        attemptedSso = false
        silentClose = false

        updateHeaderText()
        subtitleView?.text = Uri.parse(startUrl).host ?: startUrl
        applyThemeColors()

        val wv = webView ?: return
        wv.removeJavascriptInterface(PORTAL_BRIDGE_NAME)
        if (nextConfig.isCsvpn && listening) {
            wv.addJavascriptInterface(PortalBridge(nextConfig.sessionId), PORTAL_BRIDGE_NAME)
        }

        val cookieManager = CookieManager.getInstance()
        cookieManager.setAcceptCookie(true)
        cookieManager.setAcceptThirdPartyCookies(wv, true)

        if (clearSessionData) {
            WebStorage.getInstance().deleteAllData()
            wv.clearCache(true)
            wv.clearFormData()
            wv.clearHistory()
            cookieManager.removeAllCookies {
                mainHandler.post {
                    if (!cleanedUp && config?.sessionId == nextConfig.sessionId) {
                        cookieManager.flush()
                        webView?.loadUrl(startUrl)
                    }
                }
            }
        } else {
            wv.clearHistory()
            wv.loadUrl(startUrl)
        }
    }

    private fun createWebView(): WebView {
        val wv = WebView(this)
        wv.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            useWideViewPort = true
            loadWithOverviewMode = true
            builtInZoomControls = true
            displayZoomControls = false
            setSupportMultipleWindows(true)
            javaScriptCanOpenWindowsAutomatically = true
            mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            allowFileAccess = false
            allowContentAccess = false
            @Suppress("DEPRECATION")
            saveFormData = false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            wv.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
        }
        wv.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView,
                request: WebResourceRequest,
            ): Boolean {
                val target = request.url?.toString() ?: return true
                return !(target.startsWith("https://") || target.startsWith("http://"))
            }

            override fun onPageFinished(view: WebView, url: String?) {
                super.onPageFinished(view, url)
                updateNavigationChrome(url)
                sync()
            }

            override fun doUpdateVisitedHistory(
                view: WebView,
                url: String?,
                isReload: Boolean,
            ) {
                super.doUpdateVisitedHistory(view, url, isReload)
                updateNavigationChrome(url)
                sync()
            }
        }
        wv.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                val bar = progressBar ?: return
                if (newProgress in 1..99) {
                    bar.visibility = View.VISIBLE
                    bar.progress = newProgress
                } else {
                    bar.visibility = View.GONE
                }
            }

            override fun onCreateWindow(
                view: WebView?,
                isDialog: Boolean,
                isUserGesture: Boolean,
                resultMsg: Message?,
            ): Boolean {
                val transport = resultMsg?.obj as? WebView.WebViewTransport ?: return false
                val temp = WebView(this@WebLoginActivity)
                temp.webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(
                        popupView: WebView,
                        request: WebResourceRequest,
                    ): Boolean {
                        val target = request.url?.toString()
                        if (!cleanedUp && target != null &&
                            (target.startsWith("https://") || target.startsWith("http://"))
                        ) {
                            webView?.loadUrl(target)
                        }
                        mainHandler.post { popupView.destroy() }
                        return true
                    }
                }
                transport.webView = temp
                resultMsg.sendToTarget()
                return true
            }
        }
        return wv
    }

    private fun updateHeaderText() {
        val isCsvpn = config?.isCsvpn == true
        val showEnter = isCsvpn && listening
        titleView?.text = when {
            showEnter -> "CSVPN 登录"
            isCsvpn -> "CSVPN 教务网页"
            listening -> "网页登录"
            else -> "教务网页"
        }
        enterButton?.visibility = if (showEnter) View.VISIBLE else View.GONE
        val narrow = resources.configuration.screenWidthDp < 480
        returnButton?.text = if (showEnter && narrow) "主界面" else "回主界面"
    }

    private fun updateTaskLabel() {
        val isCsvpn = config?.isCsvpn == true
        val label = when {
            isCsvpn && listening -> "CSVPN 登录"
            isCsvpn -> "CSVPN 教务"
            listening -> "网页登录"
            else -> "教务网页"
        }
        val bgColor = if (isNightMode()) Color.parseColor("#171C22") else Color.parseColor("#FFFFFF")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setTaskDescription(
                ActivityManager.TaskDescription.Builder()
                    .setLabel(label)
                    .setIcon(R.mipmap.ic_launcher)
                    .setPrimaryColor(bgColor)
                    .build(),
            )
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            @Suppress("DEPRECATION")
            setTaskDescription(ActivityManager.TaskDescription(label, R.mipmap.ic_launcher, bgColor))
        } else {
            @Suppress("DEPRECATION")
            setTaskDescription(ActivityManager.TaskDescription(label))
        }
    }

    private fun applyThemeColors() {
        val isDark = isNightMode()
        val bgColor = if (isDark) Color.parseColor("#101418") else Color.parseColor("#F8F9FF")
        val barColor = if (isDark) Color.parseColor("#171C22") else Color.parseColor("#FFFFFF")
        val dividerColor = if (isDark) Color.parseColor("#2A3139") else Color.parseColor("#DCE2E8")
        val fgColor = if (isDark) Color.parseColor("#E0E2E8") else Color.parseColor("#181C20")
        val mutedColor = if (isDark) Color.parseColor("#9AA3AE") else Color.parseColor("#5B6470")
        val accentColor = if (isDark) Color.parseColor("#8CCBFF") else Color.parseColor("#0076C1")

        rootView?.setBackgroundColor(bgColor)
        toolbarView?.setBackgroundColor(barColor)
        dividerView?.setBackgroundColor(dividerColor)
        closeButton?.setTextColor(fgColor)
        backButton?.setTextColor(fgColor)
        reloadButton?.setTextColor(fgColor)
        titleView?.setTextColor(fgColor)
        subtitleView?.setTextColor(mutedColor)

        enterButton?.apply {
            setTextColor(accentColor)
            background = GradientDrawable().apply {
                cornerRadius = dp(6).toFloat()
                setStroke(dp(1), accentColor)
            }
        }
        returnButton?.apply {
            setTextColor(fgColor)
            background = GradientDrawable().apply {
                cornerRadius = dp(6).toFloat()
                setStroke(dp(1), dividerColor)
            }
        }
        applySystemBars(barColor = barColor, isDark = isDark)
        updateTaskLabel()
    }

    private fun applySystemBars(barColor: Int, isDark: Boolean) {
        @Suppress("DEPRECATION")
        window.statusBarColor = barColor
        @Suppress("DEPRECATION")
        window.navigationBarColor = barColor
        val decor = window.decorView
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val mask = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            decor.post {
                if (!isDestroyed) {
                    window.insetsController?.setSystemBarsAppearance(if (isDark) 0 else mask, mask)
                }
            }
        } else {
            @Suppress("DEPRECATION")
            var flags = decor.systemUiVisibility
            @Suppress("DEPRECATION")
            val lightStatus = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
            @Suppress("DEPRECATION")
            val lightNav = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            } else {
                0
            }
            flags = if (isDark) {
                flags and (lightStatus or lightNav).inv()
            } else {
                flags or lightStatus or lightNav
            }
            @Suppress("DEPRECATION")
            decor.systemUiVisibility = flags
        }
    }

    private fun updateNavigationChrome(url: String?) {
        val wv = webView ?: return
        backButton?.visibility = if (wv.canGoBack()) View.VISIBLE else View.GONE
        if (!url.isNullOrEmpty()) {
            WebLoginBridge.updateLastUrl(config?.sessionId, url)
            subtitleView?.text = Uri.parse(url).host ?: url
        }
    }

    private fun cleanup(notifyClosed: Boolean, preserveSession: Boolean = false) {
        if (cleanedUp) return
        cleanedUp = true
        listening = false

        val cfg = config
        val wv = webView
        webView = null
        backButton = null
        subtitleView = null
        progressBar = null

        if (wv != null) {
            try {
                if (preserveSession) {
                    WebLoginBridge.updateLastUrl(cfg?.sessionId, wv.url)
                }
                wv.removeJavascriptInterface(PORTAL_BRIDGE_NAME)
                wv.stopLoading()
                (wv.parent as? ViewGroup)?.removeView(wv)
                if (!preserveSession && cfg?.remember != true) {
                    wv.clearCache(true)
                    wv.clearFormData()
                }
                wv.destroy()
            } catch (_: Throwable) {
                // Ignore WebView teardown exceptions when Activity is finishing.
            }
        }

        val cookieManager = CookieManager.getInstance()
        if (!preserveSession && cfg?.remember != true) {
            WebStorage.getInstance().deleteAllData()
            cookieManager.removeAllCookies { cookieManager.flush() }
        } else {
            cookieManager.flush()
        }

        WebLoginBridge.detachActivity(this, cfg?.sessionId, notifyClosed, preserveSession)
    }

    private fun isNightMode(): Boolean {
        return when (WebLoginBridge.themeMode) {
            "dark" -> true
            "light" -> false
            else -> (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
                Configuration.UI_MODE_NIGHT_YES
        }
    }

    private fun isPortal(cfg: WebLoginConfig, source: String): Boolean {
        if (!cfg.isCsvpn || !source.startsWith(cfg.origin)) return false
        return !source.regionMatches(cfg.origin.length, "http", 0, 4, ignoreCase = false)
    }

    private fun watchPortal(wv: WebView) {
        wv.evaluateJavascript(WATCH_PORTAL_SCRIPT, null)
    }

    private fun makeIconButton(
        symbol: String,
        description: String,
        onClick: () -> Unit,
    ): TextView {
        return TextView(this).apply {
            text = symbol
            contentDescription = description
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(dp(40), dp(44))
            setOnClickListener { onClick() }
        }
    }

    private fun makePillButton(
        label: String,
        onClick: () -> Unit,
    ): TextView {
        return TextView(this).apply {
            text = label
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            minHeight = dp(34)
            setPadding(dp(8), dp(5), dp(8), dp(5))
            setOnClickListener { onClick() }
        }
    }

    private fun dp(value: Int): Int {
        return TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics,
        ).toInt()
    }

    private inner class PortalBridge(private val sessionId: Long) {
        @JavascriptInterface
        fun postMessage(message: String?) {
            if (message != PORTAL_READY_MESSAGE) return
            mainHandler.post {
                val cfg = config ?: return@post
                if (cleanedUp || !listening || attemptedSso || cfg.sessionId != sessionId) return@post
                val current = webView?.url ?: return@post
                if (!isPortal(cfg, current)) return@post
                WebLoginBridge.notify(cfg.sessionId, "portalReady")
            }
        }
    }

    companion object {
        const val EXTRA_SESSION_ID = "lnu_elytra.web_login.session_id"
        private const val STATE_LAST_URL = "lnu_elytra.web_login.last_url"
        private const val PORTAL_BRIDGE_NAME = "__lnuPortal"
        private const val PORTAL_READY_MESSAGE = "lnu:teaching-ready"
        private const val CSVPN_TICKET_COOKIE = "wengine_vpn_ticketcsvpn_lingnan_edu_cn"
        private val TEACHING_COOKIES = setOf("JSESSIONID", "X-LB", "route", "zstack_cookie")

        private const val WATCH_PORTAL_SCRIPT = """
            (() => {
              if (window.__lnuWatchingPortal) return;
              window.__lnuWatchingPortal = true;
              const matches = () => Array.from(document.querySelectorAll('a.block-group__item'))
                .some(card => {
                  const name = card.querySelector('.block-group__item__name');
                  const host = card.querySelector('.block-group__item__desc');
                  return card.getClientRects().length > 0 &&
                    (name?.title || name?.textContent || '').trim() === '\u6559\u52a1' &&
                    (host?.title || host?.textContent || '').trim() === 'jw.lingnan.edu.cn';
                });
              const check = () => {
                if (!matches()) return;
                observer.disconnect();
                if (window.__lnuPortal && window.__lnuPortal.postMessage) {
                  window.__lnuPortal.postMessage('lnu:teaching-ready');
                }
              };
              const observer = new MutationObserver(check);
              observer.observe(document.documentElement, {
                subtree: true, childList: true, characterData: true, attributes: true,
                attributeFilter: ['title', 'class', 'style', 'hidden']
              });
              check();
            })();
        """

        private fun collectCookies(raw: String?, out: MutableMap<String, String>) {
            if (raw.isNullOrBlank()) return
            for (part in raw.split(';')) {
                val eq = part.indexOf('=')
                if (eq <= 0) continue
                val name = part.substring(0, eq).trim()
                val value = part.substring(eq + 1).trim()
                if (name.isNotEmpty() && value.isNotEmpty()) {
                    out[name] = value
                }
            }
        }
    }
}
