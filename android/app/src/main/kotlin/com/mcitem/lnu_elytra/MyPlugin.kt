package com.mcitem.lnu_elytra

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.annotation.NonNull
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result

/**
 * Flutter plugin that lazily initializes the Rust-side Android NDK context on
 * a background thread when Dart invokes `lnu_elytra/native_init` -> `awaitReady`
 * (scheduled right after Flutter paints the first frame).
 *
 * Keeping `System.loadLibrary("rust_lib_lnu_elytra")` out of `onAttachedToEngine`
 * avoids bionic `dlopen` lock contention with Vulkan / Impeller driver loading
 * during cold start, while still guaranteeing `rustls-platform-verifier` is
 * initialized before any Rust FFI or TLS call executes.
 */
class MyPlugin : FlutterPlugin, MethodCallHandler {

    private var channel: MethodChannel? = null
    private var appContext: Context? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    /** Forwarded to Rust; the JNI side captures the JavaVM and application Context. */
    external fun init_android(ctx: Context)

    override fun onAttachedToEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        val ch = MethodChannel(binding.binaryMessenger, CHANNEL_NAME)
        ch.setMethodCallHandler(this)
        channel = ch
    }

    override fun onMethodCall(@NonNull call: MethodCall, @NonNull result: Result) {
        if (call.method != "awaitReady") {
            result.notImplemented()
            return
        }
        val ctx = appContext
        if (ctx == null) {
            result.error("native_init", "Application context unavailable", null)
            return
        }

        val shouldStart: Boolean
        synchronized(stateLock) {
            if (initState == InitState.READY) {
                result.success(null)
                return
            }
            pendingResults.add(result)
            shouldStart = initState == InitState.IDLE
            if (shouldStart) {
                initState = InitState.LOADING
            }
        }

        if (shouldStart) {
            Thread({
                var failure: Throwable? = null
                try {
                    System.loadLibrary("rust_lib_lnu_elytra")
                    init_android(ctx)
                } catch (error: Throwable) {
                    failure = error
                }
                val callbacks: List<Result>
                synchronized(stateLock) {
                    initState = if (failure == null) InitState.READY else InitState.IDLE
                    callbacks = pendingResults.toList()
                    pendingResults.clear()
                }
                val err = failure
                mainHandler.post {
                    for (callback in callbacks) {
                        try {
                            if (err != null) {
                                callback.error(
                                    "native_init",
                                    err.message ?: "Failed to initialize Rust library",
                                    null,
                                )
                            } else {
                                callback.success(null)
                            }
                        } catch (_: Throwable) {
                            // Channel already detached.
                        }
                    }
                }
            }, "lnu-rust-init").start()
        }
    }

    override fun onDetachedFromEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        appContext = null
    }

    private enum class InitState { IDLE, LOADING, READY }

    companion object {
        private const val CHANNEL_NAME = "lnu_elytra/native_init"
        private val stateLock = Any()
        private var initState = InitState.IDLE
        private val pendingResults = mutableListOf<Result>()
    }
}
