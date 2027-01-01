import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../src/rust/api/csvpn.dart';
import '../src/rust/frb_generated.dart';
import 'course_library.dart';
import 'grab_queue_store.dart';
import 'log_store.dart';
import 'selection_settings.dart';
import 'session_check_settings.dart';

Future<Directory>? _supportDirectoryFuture;
Future<String>? _csvpnBackendFuture;

/// Resolves and caches the application support directory once so settings
/// stores do not trigger duplicate `path_provider` platform-channel round-trips
/// during startup.
Future<Directory> appSupportDirectory() {
  final existing = _supportDirectoryFuture;
  if (existing != null) return existing;
  final future = getApplicationSupportDirectory().catchError((
    Object error,
    StackTrace stackTrace,
  ) {
    _supportDirectoryFuture = null;
    Error.throwWithStackTrace(error, stackTrace);
  });
  _supportDirectoryFuture = future;
  return future;
}

/// Resolves and caches the deterministic CSVPN teaching backend URL so repeat
/// restores and logins do not cross FFI unnecessarily.
Future<String> cachedCsvpnBackend() {
  final existing = _csvpnBackendFuture;
  if (existing != null) return existing;
  final future = AppBootstrap.ensureRustReady()
      .then((_) => csvpnBackend())
      .catchError((Object error, StackTrace stackTrace) {
        _csvpnBackendFuture = null;
        Error.throwWithStackTrace(error, stackTrace);
      });
  _csvpnBackendFuture = future;
  return future;
}

/// Coordinates deferred post-first-frame initialization for Rust FFI and
/// non-first-frame local stores so `runApp` paints immediately.
abstract final class AppBootstrap {
  static const _nativeInitChannel = MethodChannel('lnu_elytra/native_init');

  static Future<void>? _rustReady;
  static bool _deferredStarted = false;

  /// Starts background initialization after the first frame is committed.
  static void startDeferredInit() {
    if (_deferredStarted) return;
    _deferredStarted = true;
    unawaited(
      ensureRustReady().catchError((Object error, StackTrace stackTrace) {
        debugPrint('延迟初始化 Rust 运行时失败: $error');
      }),
    );
    unawaited(selectionSettings.load());
    unawaited(sessionCheckSettings.load());
    unawaited(courseLibrary.load());
    unawaited(grabQueueStore.load());
  }

  /// Ensures native Android TLS context, `flutter_rust_bridge`, and the Rust
  /// tracing log stream are initialized before any Rust API call.
  static Future<void> ensureRustReady() {
    if (RustLib.instance.initialized) return Future.value();
    return _rustReady ??= _initRust();
  }

  static Future<void> _initRust() async {
    try {
      if (!kIsWeb && Platform.isAndroid) {
        try {
          await _nativeInitChannel.invokeMethod<void>('awaitReady');
        } on MissingPluginException {
          // Running in widget tests or without the Android plugin attached.
        }
      }
      if (!RustLib.instance.initialized) {
        await RustLib.init();
      }
      logStore.start();
    } catch (_) {
      _rustReady = null;
      rethrow;
    }
  }
}
