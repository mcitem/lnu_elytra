import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Receives native system resume-from-sleep notifications (Windows
/// `WM_POWERBROADCAST` / Modern Standby resume) so session checks run
/// immediately even if the window stayed focused across sleep.
class PowerEvents {
  PowerEvents({
    MethodChannel? channel,
    bool Function()? isSupported,
  }) : _channel = channel ?? _defaultChannel,
       _isSupported = isSupported ?? _defaultSupported;

  static const _defaultChannel = MethodChannel('lnu_elytra/power_events');
  static bool _defaultSupported() => !kIsWeb && Platform.isWindows;

  final MethodChannel _channel;
  final bool Function() _isSupported;

  final _listeners = <VoidCallback>{};
  bool _attached = false;

  void addListener(VoidCallback listener) {
    _listeners.add(listener);
    if (!_attached && _isSupported()) {
      _attached = true;
      _channel.setMethodCallHandler(_handleCall);
    }
  }

  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
    if (_listeners.isEmpty && _attached) {
      _attached = false;
      _channel.setMethodCallHandler(null);
    }
  }

  Future<void> _handleCall(MethodCall call) async {
    if (call.method != 'resumed') return;
    for (final listener in List<VoidCallback>.of(_listeners)) {
      listener();
    }
  }
}

final powerEvents = PowerEvents();
