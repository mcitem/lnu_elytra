import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/endpoint.dart';
import '../src/rust/third_party/lnu_elytra/flutter.dart';
import 'app_bootstrap.dart';
import 'theme_settings.dart';

typedef WebAccount = ({FClient client, String account, String cookies});

Uri webLoginUri(Endpoint endpoint) {
  final base = Uri.parse(endpoint.url);
  if (!{'http', 'https'}.contains(base.scheme) ||
      base.host.isEmpty ||
      base.userInfo.isNotEmpty) {
    throw const FormatException('无效的教务地址');
  }
  const login = 'xtgl/login_slogin.html';
  return base.path.endsWith('/$login') ? base : base.resolve(login);
}

/// A single interactive sign-in. The browser outlives the login widget.
/// After verification it no longer forwards session changes to Flutter.
class WebLogin {
  WebLogin({
    this.resolveVpn = cachedCsvpnBackend,
    this.createClient = FClient.newWithBase,
  });

  final Future<String> Function() resolveVpn;
  final Future<FClient> Function({required String backend}) createClient;

  static const _channel = MethodChannel('lnu_elytra/web_login');
  final isOpen = ValueNotifier(false);
  final status = ValueNotifier('');
  Completer<WebAccount?>? _pending;
  bool get supported => Platform.isWindows || Platform.isAndroid;

  Future<void> _ensureRustIfNeeded({required bool vpn}) async {
    if (identical(createClient, FClient.newWithBase) ||
        (vpn && identical(resolveVpn, cachedCsvpnBackend))) {
      await AppBootstrap.ensureRustReady();
    }
  }

  /// Attempts to restore a saved web/CSVPN session using previously captured
  /// [cookies] without launching the browser window.
  ///
  /// Returns a verified [WebAccount] when the server still accepts the session,
  /// or `null` if the saved session has expired or is invalid.
  Future<WebAccount?> restore(
    Endpoint endpoint, {
    required String cookies,
  }) async {
    final trimmed = cookies.trim();
    if (trimmed.isEmpty) return null;
    final vpn = endpoint.isCsvpn;
    await _ensureRustIfNeeded(vpn: vpn);
    final backend = vpn ? await resolveVpn() : endpoint.url;
    final client = await createClient(backend: backend);
    try {
      await client.insertCookies(cookies: trimmed);
      final account = (await client.checkLogin().timeout(
        const Duration(seconds: 20),
      )).trim();
      if (account.isEmpty) return null;
      return (client: client, account: account, cookies: trimmed);
    } on FError catch (error) {
      if (error.kind == FErrorKind.loginFailed ||
          error.kind == FErrorKind.cookieError) {
        return null;
      }
      rethrow;
    }
  }

  Future<WebAccount?> open(Endpoint endpoint, {bool remember = false}) async {
    if (_pending != null) throw StateError('正在进行网页登录');
    final vpn = endpoint.isCsvpn;
    final pending = Completer<WebAccount?>();
    _pending = pending;
    final String backend;
    try {
      await _ensureRustIfNeeded(vpn: vpn);
      backend = vpn ? await resolveVpn() : endpoint.url;
      if (pending.isCompleted) return null;
      return await _open(endpoint, backend, pending, remember);
    } finally {
      _pending = null;
    }
  }

  Future<WebAccount?> _open(
    Endpoint endpoint,
    String backend,
    Completer<WebAccount?> pending,
    bool remember,
  ) async {
    final vpn = endpoint.isCsvpn;
    final url = vpn
        ? Uri.parse(backend).resolve('sso/jziotlogin')
        : webLoginUri(endpoint);
    if (vpn && url.origin != csvpnEndpoint.url) {
      throw const FormatException('CSVPN 地址异常');
    }
    status.value = vpn
        ? '请完成 CSVPN 登录，随后将自动授权教务'
        : '请在窗口中完成登录，完成后返回确认';
    var checking = false;
    var triedSso = false;
    String? latest;
    bool active() => identical(_pending, pending) && !pending.isCompleted;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'closed' || call.method == 'failed') {
        isOpen.value = false;
        if (active()) {
          if (call.method == 'failed') {
            pending.completeError(StateError('WebView2'));
          } else {
            pending.complete(null);
          }
        }
        return;
      }
      if (call.method == 'portalReady' && active() && vpn && !triedSso) {
        triedSso = true;
        status.value = '正在自动授权教务…';
        try {
          await enterTeaching();
        } on PlatformException {
          if (active()) status.value = '自动跳转失败，请点击「进入教务」';
        }
        return;
      }
      if (call.method == 'waiting' && active() && vpn) {
        status.value = triedSso
            ? '授权未完成，请查看网页或点击「进入教务」'
            : '请完成 CSVPN 登录，或点击「进入教务」';
        return;
      }
      if (call.method != 'session' || !active()) return;
      // Coalesce redirects without missing a login completed during a check.
      latest = call.arguments as String;
      if (checking) return;
      checking = true;
      try {
        while (latest != null && active()) {
          final cookies = latest!;
          latest = null;
          try {
            if (vpn) status.value = '正在验证登录状态…';
            final client = await createClient(backend: backend);
            if (!active()) return;
            await client.insertCookies(cookies: cookies);
            if (!active()) return;
            final account = (await client.checkLogin().timeout(
              const Duration(seconds: 20),
            )).trim();
            if (!active()) return;
            if (account.isEmpty) {
              if (vpn) status.value = '未检测到账号，请在窗口中完成登录';
              continue;
            }
            if (active()) {
              pending.complete((
                client: client,
                account: account,
                cookies: cookies,
              ));
            }
          } on TimeoutException {
            if (active()) status.value = '验证超时，请检查网络后重试';
          } on FError catch (error) {
            // Login pages can create anonymous sessions before sign-in.
            if (vpn && active() && error.kind == FErrorKind.loginFailed) {
              status.value = '教务尚未授权，请登录后点击「进入教务」';
            } else if (vpn && active() && error.kind == FErrorKind.reqwest) {
              status.value = '无法连接 CSVPN，请检查网络';
            } else if (error.kind != FErrorKind.loginFailed && active()) {
              pending.completeError(error);
            }
          }
        }
      } catch (_) {
        if (active()) pending.completeError(StateError('验证网页会话失败'));
      } finally {
        checking = false;
      }
    });
    isOpen.value = true;
    try {
      // Listen before opening: native startup can fail synchronously.
      unawaited(
        _channel
            .invokeMethod<void>(vpn ? 'openCsvpn' : 'open', {
              'url': url.toString(),
              'remember': remember,
              'themeMode': themeSettings.mode.name,
            })
            .catchError((Object error) {
              if (active()) pending.completeError(error);
            }),
      );
      final result = await pending.future;
      if (result != null) {
        await _channel.invokeMethod<void>('stop');
      }
      return result;
    } catch (_) {
      await close();
      rethrow;
    } finally {
      latest = null;
      // Release the completed Future (and its Rust client) after sign-in.
      _channel.setMethodCallHandler(isOpen.value ? _onWindowEvent : null);
    }
  }

  Future<void> _onWindowEvent(MethodCall call) async {
    if (call.method == 'closed') {
      isOpen.value = false;
      _channel.setMethodCallHandler(null);
    }
  }

  Future<void> enterTeaching() => _channel.invokeMethod<void>('enterTeaching');
  Future<void> focus() => _channel.invokeMethod<void>('focus');
  Future<void> sync() => _channel.invokeMethod<void>('sync');

  /// Syncs the in-app theme mode (`system` / `light` / `dark`) to Android's
  /// independent [WebLoginActivity] window when supported.
  Future<void> syncThemeMode(String mode) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setThemeMode', {'themeMode': mode});
    } on MissingPluginException {
      // Running in tests or without the Android channel attached.
    } on PlatformException {
      // Ignore transient platform channel errors.
    }
  }

  Future<void> close() async {
    final pending = _pending;
    if (pending != null && !pending.isCompleted) pending.complete(null);
    if (!isOpen.value) return;
    isOpen.value = false;
    _channel.setMethodCallHandler(null);
    await _channel.invokeMethod<void>('close');
  }
}

final webLogin = WebLogin();
