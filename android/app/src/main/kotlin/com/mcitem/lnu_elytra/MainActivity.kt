package com.mcitem.lnu_elytra

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var webLoginManager: WebLoginManager? = null
    private var backgroundKeepAliveManager: BackgroundKeepAliveManager? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        flutterEngine.plugins.add(MyPlugin())
        super.configureFlutterEngine(flutterEngine)
        webLoginManager?.dispose(closeWindow = false)
        webLoginManager = WebLoginManager(this, flutterEngine.dartExecutor.binaryMessenger)
        backgroundKeepAliveManager?.dispose(stop = false)
        backgroundKeepAliveManager = BackgroundKeepAliveManager(
            this,
            flutterEngine.dartExecutor.binaryMessenger,
        )
    }

    override fun onResume() {
        super.onResume()
        WebLoginBridge.mainTaskId = taskId
        WebLoginBridge.isMainActivityResumed = true
    }

    override fun onPause() {
        WebLoginBridge.isMainActivityResumed = false
        super.onPause()
    }

    override fun onDestroy() {
        WebLoginBridge.isMainActivityResumed = false
        webLoginManager?.dispose(closeWindow = isFinishing)
        webLoginManager = null
        backgroundKeepAliveManager?.dispose(stop = isFinishing)
        backgroundKeepAliveManager = null
        super.onDestroy()
    }
}
