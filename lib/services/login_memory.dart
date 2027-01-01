import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/endpoint.dart';

typedef SavedLogin = ({String username, String password});

/// Store one verified login per backend, independently of browser profiles.
class LoginMemory {
  const LoginMemory(this.endpoint);
  final Endpoint endpoint;

  static const _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  String get _site => base64Url.encode(utf8.encode(endpoint.url));
  String get _formKey => 'lnu.form.$_site';
  String get _browserKey => 'lnu.browser.$_site';
  String get _webCookieKey => 'lnu.webcookie.$_site';

  Future<SavedLogin?> read() async {
    final raw = await _storage.read(key: _formKey);
    if (raw == null) return null;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    return (
      username: data['username'] as String,
      password: data['password'] as String,
    );
  }

  Future<void> save(String username, String password) => _storage.write(
    key: _formKey,
    value: jsonEncode({'username': username, 'password': password}),
  );

  Future<void> forget() => _storage.delete(key: _formKey);

  Future<bool> rememberBrowser() async =>
      await _storage.read(key: _browserKey) != '0';

  Future<void> setRememberBrowser(bool enabled) async {
    if (enabled) {
      await _storage.write(key: _browserKey, value: '1');
    } else {
      await _storage.write(key: _browserKey, value: '0');
      await _storage.delete(key: _webCookieKey);
    }
  }

  Future<String?> readWebCookie() async {
    final raw = (await _storage.read(key: _webCookieKey))?.trim();
    return (raw == null || raw.isEmpty) ? null : raw;
  }

  Future<void> saveWebCookie(String cookies) async {
    final trimmed = cookies.trim();
    if (trimmed.isEmpty) return;
    await _storage.write(key: _webCookieKey, value: trimmed);
  }

  Future<void> forgetWebCookie() => _storage.delete(key: _webCookieKey);
}
