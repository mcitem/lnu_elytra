# Keep rustls-platform-verifier Kotlin component.
# It is called from Rust via JNI so R8 sees it as unused code.
-keep, includedescriptorclasses class org.rustls.platformverifier.** { *; }
-keepclassmembers class org.rustls.platformverifier.** { *; }

# Keep JNI entry point declared on MyPlugin.
-keepclasseswithmembernames,includedescriptorclasses class com.mcitem.lnu_elytra.MyPlugin {
    native <methods>;
}

# Keep WebView @JavascriptInterface methods used by Android CSVPN login.
-keepattributes JavascriptInterface
-keepclassmembers class com.mcitem.lnu_elytra.** {
    @android.webkit.JavascriptInterface <methods>;
}
