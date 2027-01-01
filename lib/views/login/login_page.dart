import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../app_theme.dart';
import '../../components/step_header.dart';
import '../../models/endpoint.dart';
import '../../services/app_bootstrap.dart';
import '../../services/login_memory.dart';
import '../../services/session.dart';
import '../../services/toaster.dart';
import '../../services/web_login.dart';
import '../../src/rust/third_party/lnu_elytra/flutter.dart';
import 'custom_endpoint_dialog.dart';
import 'login_choices.dart';
import 'login_fields.dart';
import 'login_layout.dart';

/// Step-by-step login page:
/// 1. Choose a school / server endpoint
/// 2. Choose a login method supported by that server
/// 3. Enter credentials or launch the web login window
///
/// Only confirmed, opted-in password logins are saved.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key, this.footerAction, this.webLoginService});

  /// Optional extra action rendered alongside Help and GitHub in the footer
  /// (e.g. a desktop log-panel toggle button).
  final Widget? footerAction;

  /// Optional [WebLogin] override for tests.
  final WebLogin? webLoginService;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

enum _LoginStep { server, method, credentials }

class _LoginPageState extends State<LoginPage> {
  _LoginStep _step = _LoginStep.server;
  LoginMode _mode = LoginMode.password;

  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _cookieCtrl = TextEditingController();

  bool _busy = false;
  bool _confirming = false;
  bool _webPending = false;
  bool _useCsvpnCookie = false;
  bool _rememberForm = true;
  bool _rememberWeb = true;
  bool _rememberCsvpn = true;
  bool _hasSavedWebCookie = false;
  bool _hasSavedCsvpnCookie = false;
  bool _savingWebPreference = false;
  bool _hasSavedLogin = false;
  bool _filledPassword = false;
  String? _error;

  Endpoint? _selectedEndpoint;
  String _customUrl = '';

  WebLogin get _webLogin => widget.webLoginService ?? webLogin;

  Endpoint get _activeEndpoint =>
      _mode == LoginMode.csvpn ? csvpnEndpoint : _selectedEndpoint!;

  LoginMemory get _activeMemory => LoginMemory(_activeEndpoint);

  bool get _blocked => _busy || _savingWebPreference;

  bool get _isWebMode => _mode == LoginMode.web || _mode == LoginMode.csvpn;

  bool get _rememberActiveWeb =>
      _mode == LoginMode.csvpn ? _rememberCsvpn : _rememberWeb;

  bool get _hasSavedActiveWebCookie =>
      _mode == LoginMode.csvpn ? _hasSavedCsvpnCookie : _hasSavedWebCookie;

  bool get _canQuickRestoreWeb =>
      _isWebMode &&
      !_webPending &&
      _rememberActiveWeb &&
      _hasSavedActiveWebCookie;

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    _cookieCtrl.dispose();
    super.dispose();
  }

  Future<void> _selectEndpoint(Endpoint endpoint) async {
    FocusScope.of(context).unfocus();
    final changed = _selectedEndpoint?.url != endpoint.url;
    if (!changed) {
      setState(() {
        _step = _LoginStep.method;
        _error = null;
      });
      return;
    }

    setState(() {
      _busy = true;
      _selectedEndpoint = endpoint;
      _step = _LoginStep.method;
      if (!endpoint.supportsCsvpn && _mode == LoginMode.csvpn) {
        _mode = LoginMode.password;
      }
      _useCsvpnCookie = false;
      _userCtrl.clear();
      _passCtrl.clear();
      _cookieCtrl.clear();
      _rememberForm = true;
      _rememberWeb = true;
      _rememberCsvpn = true;
      _hasSavedWebCookie = false;
      _hasSavedCsvpnCookie = false;
      _hasSavedLogin = false;
      _filledPassword = false;
      _error = null;
    });

    try {
      final webSupported = _webLogin.supported;
      final supportsCsvpn = webSupported && endpoint.supportsCsvpn;
      final memory = LoginMemory(endpoint);
      const csvpnMemory = LoginMemory(csvpnEndpoint);
      final (saved, browser, webCookie, csvpnBrowser, csvpnCookie) = await (
        memory.read(),
        webSupported ? memory.rememberBrowser() : Future.value(false),
        webSupported ? memory.readWebCookie() : Future<String?>.value(null),
        supportsCsvpn ? csvpnMemory.rememberBrowser() : Future.value(false),
        supportsCsvpn
            ? csvpnMemory.readWebCookie()
            : Future<String?>.value(null),
      ).wait;
      if (!mounted || _selectedEndpoint?.url != endpoint.url) return;
      _rememberWeb = browser;
      _rememberCsvpn = csvpnBrowser;
      _hasSavedWebCookie = browser && webCookie != null;
      _hasSavedCsvpnCookie = csvpnBrowser && csvpnCookie != null;
      if (saved != null && _userCtrl.text.isEmpty && _passCtrl.text.isEmpty) {
        _rememberForm = _hasSavedLogin = _filledPassword = true;
        _userCtrl.text = saved.username;
        _passCtrl.text = saved.password;
      }
    } catch (_) {
      if (mounted) _error = '无法读取安全存储，请手动登录';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickCustomEndpoint() async {
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => CustomEndpointDialog(initialUrl: _customUrl),
    );
    if (!mounted || url == null || url.isEmpty) return;
    _customUrl = url;
    await _selectEndpoint(Endpoint('自定义', url));
  }

  void _selectMode(LoginMode mode) {
    FocusScope.of(context).unfocus();
    setState(() {
      _mode = mode;
      _step = _LoginStep.credentials;
      _error = null;
    });
  }

  void _goBack() {
    if (_blocked) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      if (_step == _LoginStep.credentials) {
        _step = _LoginStep.method;
      } else if (_step == _LoginStep.method) {
        _step = _LoginStep.server;
      }
    });
  }

  Future<void> _setRememberForm(bool? enabled) async {
    if (enabled == true || !_hasSavedLogin) {
      setState(() => _rememberForm = enabled == true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _activeMemory.forget();
      if (!mounted) return;
      _rememberForm = _hasSavedLogin = _filledPassword = false;
      _passCtrl.clear();
      _userCtrl.clear();
      toaster.success('已清除已保存的账号密码');
    } catch (_) {
      if (mounted) toaster.error('清除失败，请检查安全存储');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setRememberWeb(bool? enabled) async {
    if (_savingWebPreference) return;
    final isCsvpn = _mode == LoginMode.csvpn;
    final previous = isCsvpn ? _rememberCsvpn : _rememberWeb;
    final hadCookie = isCsvpn ? _hasSavedCsvpnCookie : _hasSavedWebCookie;
    final next = enabled == true;
    setState(() {
      if (isCsvpn) {
        _rememberCsvpn = next;
      } else {
        _rememberWeb = next;
      }
      _savingWebPreference = true;
    });
    try {
      await _activeMemory.setRememberBrowser(next);
      if (!mounted) return;
      if (!next && hadCookie) {
        if (isCsvpn) {
          _hasSavedCsvpnCookie = false;
        } else {
          _hasSavedWebCookie = false;
        }
        toaster.success('已清除已保存的网页会话');
      }
    } catch (_) {
      if (!mounted) return;
      if (isCsvpn) {
        _rememberCsvpn = previous;
      } else {
        _rememberWeb = previous;
      }
      toaster.error('保存设置失败');
    } finally {
      if (mounted) setState(() => _savingWebPreference = false);
    }
  }

  Future<void> _openWebLogin({bool tryRestore = true}) async {
    final endpoint = _activeEndpoint;
    final memory = _activeMemory;
    final isCsvpn = _mode == LoginMode.csvpn;
    final remember = isCsvpn ? _rememberCsvpn : _rememberWeb;
    final hasSavedCookie = isCsvpn ? _hasSavedCsvpnCookie : _hasSavedWebCookie;
    var openedBrowser = false;
    var attached = false;

    try {
      if (tryRestore && remember && hasSavedCookie) {
        setState(() {
          _busy = true;
          _webPending = false;
          _error = null;
        });
        String? savedCookies;
        try {
          savedCookies = await memory.readWebCookie();
        } catch (_) {
          savedCookies = null;
        }
        if (!mounted) return;

        if (savedCookies != null) {
          final restored = await _webLogin.restore(
            endpoint,
            cookies: savedCookies,
          );
          if (!mounted) return;
          if (restored != null) {
            if (await _confirmAccount(restored.account) != true || !mounted) {
              return;
            }
            await session.waitForIdle();
            if (!mounted) return;
            attached = true;
            session.attachClient(
              restored.account,
              restored.client,
              csvpn: endpoint.isCsvpn,
              webCookieEndpoint: endpoint,
            );
            return;
          }
          // Saved cookie was rejected by the server; drop it and fall back to web login.
          try {
            await memory.forgetWebCookie();
          } catch (_) {}
          if (!mounted) return;
          setState(() {
            if (isCsvpn) {
              _hasSavedCsvpnCookie = false;
            } else {
              _hasSavedWebCookie = false;
            }
          });
          toaster.info('上次会话已过期，请重新登录');
        }
      }

      setState(() {
        _busy = _webPending = true;
        _error = null;
      });
      openedBrowser = true;
      final verified = await _webLogin.open(endpoint, remember: remember);
      if (verified == null || !mounted) return;
      setState(() => _webPending = false);
      if (await _confirmAccount(verified.account) != true || !mounted) return;
      await session.waitForIdle();
      if (!mounted) return;
      if (remember) {
        try {
          await memory.saveWebCookie(verified.cookies);
          if (mounted) {
            if (isCsvpn) {
              _hasSavedCsvpnCookie = true;
            } else {
              _hasSavedWebCookie = true;
            }
          }
        } catch (_) {
          if (mounted) toaster.error('已登录，但会话未能保存');
        }
        if (!mounted) return;
      }
      attached = true;
      session.attachClient(
        verified.account,
        verified.client,
        csvpn: endpoint.isCsvpn,
        webCookieEndpoint: endpoint,
      );
    } on TimeoutException {
      if (mounted) {
        setState(() => _error = '验证超时，请检查网络或重新网页登录');
      }
    } on FError catch (e) {
      if (mounted) {
        setState(() => _error = '验证失败：${e.error}');
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = Platform.isAndroid
              ? '无法打开网页登录，请检查地址与 WebView'
              : '无法打开登录窗口，请检查地址与 WebView2',
        );
      }
    } finally {
      if (openedBrowser && !attached) await _webLogin.close();
      if (mounted) setState(() => _busy = _webPending = _confirming = false);
    }
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final isPassword = _mode == LoginMode.password;
      final useCsvpnCookie =
          _mode == LoginMode.cookie &&
          _useCsvpnCookie &&
          _selectedEndpoint!.supportsCsvpn;

      if (isPassword && _userCtrl.text.trim().isEmpty) {
        throw const _Invalid('请输入账号');
      }
      if (isPassword) {
        if (_passCtrl.text.isEmpty) {
          throw const _Invalid('请输入密码');
        }
      } else {
        if (_cookieCtrl.text.trim().isEmpty) {
          throw const _Invalid('请输入 Cookie');
        }
      }

      await AppBootstrap.ensureRustReady();
      final backend = useCsvpnCookie
          ? await cachedCsvpnBackend()
          : _activeEndpoint.url;
      final client = await FClient.newWithBase(backend: backend);

      if (isPassword) {
        await client.login(
          username: _userCtrl.text.trim(),
          password: _passCtrl.text,
        );
      } else {
        await client.insertCookies(cookies: _cookieCtrl.text.trim());
      }

      final accountInfo = await client.checkLogin();
      if (!mounted) return;

      final confirmed = await _confirmAccount(accountInfo);
      if (!mounted) return;

      if (confirmed == true) {
        // A previous session may still be draining an uncancellable bridge
        // request after logout. Do not bind this new client until it is done.
        await session.waitForIdle();
        if (!mounted) return;

        final username = isPassword ? _userCtrl.text.trim() : accountInfo;
        if (isPassword && _rememberForm) {
          try {
            await _activeMemory.save(username, _passCtrl.text);
          } catch (_) {
            if (mounted) toaster.error('已登录，但账号密码未能保存');
          }
          if (!mounted) return;
        }
        session.attachClient(
          username,
          client,
          csvpn: useCsvpnCookie,
          passwordCredentials: isPassword
              ? (
                  backendUrl: _activeEndpoint.url,
                  username: username,
                  password: _passCtrl.text,
                )
              : null,
        );

        if (mounted) {
          setState(() => _error = null);
        }
      } else {
        if (mounted) {
          setState(() => _error = '已取消登录');
        }
      }
    } on FError catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    } on _Invalid catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '登录失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _confirmAccount(String account) async {
    if (mounted) setState(() => _confirming = true);
    try {
      return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('确认账号'),
          content: Text('是否登录账号「$account」？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  String _describe(FError e) => switch (e.kind) {
    FErrorKind.reqwest => '网络连接失败，请检查网络或地址',
    FErrorKind.urlParseError => '教务地址无效，请检查配置',
    FErrorKind.cookieError => 'Cookie 无效，请重新粘贴',
    _ => '登录失败：${e.error}',
  };

  @override
  Widget build(BuildContext context) => LoginLayout(
    stepIndex: _step.index,
    enabled: !_blocked,
    onBack: _goBack,
    footerAction: widget.footerAction,
    child: KeyedSubtree(
      key: ValueKey(_step),
      child: switch (_step) {
        _LoginStep.server => ServerStep(
          enabled: !_blocked,
          onSelect: _selectEndpoint,
          onCustom: _pickCustomEndpoint,
        ),
        _LoginStep.method => LoginMethodStep(
          endpoint: _selectedEndpoint!,
          enabled: !_blocked,
          webSupported: _webLogin.supported,
          onBack: _goBack,
          onSelect: _selectMode,
        ),
        _LoginStep.credentials => _buildCredentialsStep(Theme.of(context)),
      },
    ),
  );

  Widget _buildCredentialsStep(ThemeData theme) {
    final scheme = theme.colorScheme;
    final useCsvpnCookie =
        _mode == LoginMode.cookie &&
        _useCsvpnCookie &&
        _selectedEndpoint!.supportsCsvpn;
    final endpoint = useCsvpnCookie ? csvpnEndpoint : _activeEndpoint;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StepHeader(
          title: _mode.title,
          subtitle: endpoint.isCsvpn
              ? 'CSVPN（${endpoint.displayHost}）'
              : '${endpoint.label}（${endpoint.displayHost}）',
          onBack: _goBack,
          enabled: !_blocked,
        ),
        const SizedBox(height: 16),
        if (!_isWebMode || _webPending) ...[
          _loginFields(),
          const SizedBox(height: 8),
        ],
        if (_mode != LoginMode.cookie && !_webPending) _rememberOption(),
        if (_error != null) ...[
          const SizedBox(height: 4),
          Semantics(
            liveRegion: true,
            child: Text(_error!, style: TextStyle(color: scheme.error)),
          ),
        ],
        const SizedBox(height: 12),
        _primaryButton(),
        if (_canQuickRestoreWeb) ...[
          const SizedBox(height: 6),
          TextButton(
            onPressed: _blocked ? null : () => _openWebLogin(tryRestore: false),
            child: Text(_mode == LoginMode.csvpn ? '重新打开 CSVPN' : '重新网页登录'),
          ),
        ],
      ],
    );
  }

  Widget _loginFields() => switch (_mode) {
    LoginMode.web || LoginMode.csvpn => WebLoginInstructions(
      isCsvpn: _mode == LoginMode.csvpn,
      webLogin: _webLogin,
    ),
    LoginMode.cookie => CookieFields(
      controller: _cookieCtrl,
      enabled: !_blocked,
      canUseCsvpn: _selectedEndpoint!.supportsCsvpn,
      useCsvpnCookie: _useCsvpnCookie,
      onModeChanged: (value) => setState(() {
        _useCsvpnCookie = value;
        _error = null;
      }),
      onSubmit: _submit,
    ),
    LoginMode.password => PasswordFields(
      username: _userCtrl,
      password: _passCtrl,
      enabled: !_blocked,
      onUsernameChanged: () {
        if (_filledPassword) _passCtrl.clear();
        _filledPassword = false;
      },
      onPasswordChanged: () => _filledPassword = false,
      onSubmit: _submit,
    ),
  };

  Widget _rememberOption() {
    final isWeb = _isWebMode;
    final value = switch (_mode) {
      LoginMode.csvpn => _rememberCsvpn,
      LoginMode.web => _rememberWeb,
      _ => _rememberForm,
    };
    final description = switch (_mode) {
      LoginMode.web ||
      LoginMode.csvpn when _hasSavedActiveWebCookie => '已保存会话，取消勾选将清除',
      LoginMode.web || LoginMode.csvpn => '加密保存会话，下次可快速登录',
      LoginMode.password when _hasSavedLogin => '取消勾选将清除已保存的账号密码',
      _ => '在本机保存账号密码',
    };
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      shape: const RoundedRectangleBorder(
        borderRadius: AppMetrics.controlRadius,
      ),
      controlAffinity: ListTileControlAffinity.leading,
      title: const Text('记住我'),
      subtitle: Text(description),
      value: value,
      onChanged: _blocked ? null : (isWeb ? _setRememberWeb : _setRememberForm),
    );
  }

  Widget _primaryButton() {
    final (label, action) = switch (_mode) {
      LoginMode.web ||
      LoginMode.csvpn when _webPending => ('显示窗口', _webLogin.focus),
      LoginMode.csvpn ||
      LoginMode.web when _canQuickRestoreWeb => ('继续登录', _openWebLogin),
      LoginMode.csvpn => ('打开 CSVPN 登录', _openWebLogin),
      LoginMode.web => ('打开网页登录', _openWebLogin),
      _ => ('登录', _submit),
    };
    return FilledButton(
      onPressed: _blocked && !_webPending ? null : action,
      style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
      child: _busy && !_webPending && !_confirming
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: '处理中',
              ),
            )
          : Text(label),
    );
  }
}

class _Invalid implements Exception {
  final String message;
  const _Invalid(this.message);
}
