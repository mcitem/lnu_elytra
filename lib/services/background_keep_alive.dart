import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'log_store.dart';

typedef _KeepAlivePayload = ({bool active, String title, String text});

/// Coordinates Android's foreground service and partial WakeLock so background
/// session keep-alive and scheduled course grabbing survive screen-off / Doze.
///
/// No-op on non-Android platforms and safe in widget tests without the plugin.
class BackgroundKeepAlive {
  BackgroundKeepAlive({
    MethodChannel? channel,
    bool Function()? isSupported,
  }) : _channel = channel ?? _defaultChannel,
       _isSupported = isSupported ?? _defaultSupported;

  static const _defaultChannel = MethodChannel('lnu_elytra/background_keep_alive');
  static bool _defaultSupported() => !kIsWeb && Platform.isAndroid;

  final MethodChannel _channel;
  final bool Function() _isSupported;

  bool _loggedIn = false;
  bool _expired = false;
  bool _autoRelogin = false;
  int _checkMinutes = 3;
  bool _grabRunning = false;
  String? _scheduledLabel;

  _KeepAlivePayload? _lastSent;
  bool _active = false;
  Future<void> _pending = Future.value();
  int _revision = 0;

  bool get isActive => _active;

  void updateSession({
    required bool loggedIn,
    required bool expired,
    required bool autoRelogin,
    required int checkMinutes,
  }) {
    _loggedIn = loggedIn;
    _expired = expired;
    _autoRelogin = autoRelogin;
    _checkMinutes = checkMinutes;
    if (!loggedIn || expired) {
      _grabRunning = false;
      _scheduledLabel = null;
    }
    _sync();
  }

  void updateGrabState({
    required bool running,
    String? scheduledLabel,
  }) {
    _grabRunning = running;
    _scheduledLabel = scheduledLabel;
    _sync();
  }

  void stop() {
    _loggedIn = false;
    _expired = false;
    _grabRunning = false;
    _scheduledLabel = null;
    _sync();
  }

  @visibleForTesting
  Future<void> flush() => _pending;

  _KeepAlivePayload _desiredPayload() {
    if (!_loggedIn || _expired) {
      return (active: false, title: '', text: '');
    }
    if (_grabRunning) {
      return (
        active: true,
        title: '自动抢课进行中',
        text: '后台保持运行，持续执行抢课队列',
      );
    }
    if (_scheduledLabel != null) {
      return (
        active: true,
        title: '定时抢课等待中',
        text: '将于 $_scheduledLabel 自动开抢，后台保持运行',
      );
    }
    return (
      active: true,
      title: _autoRelogin ? '后台会话保活中' : '后台会话检测中',
      text: _autoRelogin
          ? '每 $_checkMinutes 分钟自动保活，失效自动重登'
          : '每 $_checkMinutes 分钟检测登录状态',
    );
  }

  void _sync() {
    if (!_isSupported()) {
      _active = false;
      _lastSent = null;
      return;
    }
    final next = _desiredPayload();
    if (_lastSent == next) return;
    final wasActive = _active;
    _lastSent = next;
    _active = next.active;
    final revision = ++_revision;
    _pending = _pending.then((_) async {
      if (revision != _revision) return;
      try {
        final ok = await _channel.invokeMethod<bool>('sync', {
          'active': next.active,
          'title': next.title,
          'text': next.text,
        });
        if (revision != _revision) return;
        if (next.active && ok == false) {
          _active = false;
          _lastSent = null;
          logStore.warn('无法启动 Android 后台保活前台服务，熄屏后定时任务可能延迟', target: 'session');
          return;
        }
        if (next.active && !wasActive) {
          logStore.info('已开启 Android 后台保活服务与唤醒锁', target: 'session');
        } else if (!next.active && wasActive) {
          logStore.info('已关闭 Android 后台保活服务与唤醒锁', target: 'session');
        }
      } on MissingPluginException {
        _active = false;
      } on PlatformException catch (e) {
        if (next.active) {
          _active = false;
          _lastSent = null;
          logStore.warn('Android 后台保活服务启动失败：${e.message ?? e.code}', target: 'session');
        }
      }
    });
    unawaited(_pending);
  }
}

final backgroundKeepAlive = BackgroundKeepAlive();
