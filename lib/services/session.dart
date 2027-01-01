import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/endpoint.dart';
import '../models/grab_outcome.dart';
import '../src/rust/third_party/lnu_elytra.dart';
import '../src/rust/third_party/lnu_elytra/flutter.dart';
import 'log_store.dart';
import 'login_memory.dart';
import 'selection_settings.dart';
import 'session_check_settings.dart';
import 'toaster.dart';
import 'web_login.dart';

/// In-memory credentials retained only for the current password-login session
/// to power automatic keep-alive and transparent re-login on expiry.
typedef PasswordReloginCredentials = ({
  String backendUrl,
  String username,
  String password,
});

/// Scoped account snapshot listened to by top-level shell/chrome widgets.
typedef SessionAccountState = ({
  String? username,
  bool csvpn,
  bool autoRelogin,
  bool expired,
});

/// Event emitted when the current session is known to have expired and requires
/// user re-authentication.
@immutable
class SessionExpiryNotice {
  const SessionExpiryNotice({
    required this.id,
    required this.message,
    this.autoReloginFailed = false,
  });

  final int id;
  final String message;
  final bool autoReloginFailed;
}

/// Thrown when an operation declined to retry stale payloads after a
/// transparent password auto-relogin succeeded (e.g. manual course submission
/// holding teaching-class IDs fetched in an earlier session).
class SessionReloggedInException implements Exception {
  const SessionReloggedInException();
}

enum _BackgroundCheckTrigger { periodic, appResume, systemWake }

class _ClientReplacedException implements Exception {
  const _ClientReplacedException();
}

enum _ReloginOutcomeKind { succeeded, transientError, failed }

class _ReloginOutcome {
  const _ReloginOutcome.succeeded()
    : kind = _ReloginOutcomeKind.succeeded,
      detail = null;
  const _ReloginOutcome.transientError(this.detail)
    : kind = _ReloginOutcomeKind.transientError;
  const _ReloginOutcome.failed(this.detail) : kind = _ReloginOutcomeKind.failed;

  final _ReloginOutcomeKind kind;
  final String? detail;
}

/// Single user session: holds the logged-in [FClient] and login state.
///
/// Not persisted — the client and login state exist only in memory;
/// the user must log in again after a restart.
class AppSession extends ChangeNotifier {
  AppSession(
    this._settings, {
    SessionCheckSettings? checkSettings,
    Future<FClient> Function({required String backend})? createClient,
    Future<void> Function(Endpoint endpoint)? forgetWebCookie,
    Duration? keepAliveInterval,
    Duration? expiryCheckInterval,
    Duration resumeCheckMinGap = const Duration(seconds: 30),
    Duration wakeCheckCooldown = const Duration(seconds: 5),
    Duration wakeRetryDelay = const Duration(seconds: 5),
    Duration reloginTimeout = const Duration(seconds: 20),
    DateTime Function()? clock,
  }) : _checkSettings = checkSettings,
       _createClient = createClient ?? FClient.newWithBase,
       _forgetWebCookie = forgetWebCookie ?? _defaultForgetWebCookie,
       _keepAliveIntervalOverride = keepAliveInterval,
       _expiryCheckIntervalOverride = expiryCheckInterval,
       _resumeCheckMinGap = resumeCheckMinGap,
       _wakeCheckCooldown = wakeCheckCooldown,
       _wakeRetryDelay = wakeRetryDelay,
       _reloginTimeout = reloginTimeout,
       _clock = clock ?? DateTime.now {
    _checkSettings?.addListener(_onCheckSettingsChanged);
  }

  static Future<void> _defaultForgetWebCookie(Endpoint endpoint) =>
      LoginMemory(endpoint).forgetWebCookie();

  final SelectionSettings _settings;
  final SessionCheckSettings? _checkSettings;
  final Future<FClient> Function({required String backend}) _createClient;
  final Future<void> Function(Endpoint endpoint) _forgetWebCookie;
  final Duration? _keepAliveIntervalOverride;
  final Duration? _expiryCheckIntervalOverride;
  final Duration _resumeCheckMinGap;
  final Duration _wakeCheckCooldown;
  final Duration _wakeRetryDelay;
  final Duration _reloginTimeout;
  final DateTime Function() _clock;

  Duration get _keepAliveInterval =>
      _keepAliveIntervalOverride ??
      _checkSettings?.interval ??
      const Duration(minutes: kDefaultSessionCheckMinutes);

  Duration get _expiryCheckInterval =>
      _expiryCheckIntervalOverride ??
      _checkSettings?.interval ??
      const Duration(minutes: kDefaultSessionCheckMinutes);

  /// Current effective background check interval for this session.
  Duration get monitorInterval =>
      canAutoRelogin ? _keepAliveInterval : _expiryCheckInterval;

  /// Username used for login (student ID / account name).
  String? username;

  /// Client, bound on login. `null` before login and after logout.
  FClient? _client;

  /// Logical login identity that stays stable across transparent auto-relogin
  /// and changes only on [attachClient] or [logout].
  Object? _sessionToken;
  Object? get sessionToken => _sessionToken;

  PasswordReloginCredentials? _passwordCredentials;
  bool get canAutoRelogin => _passwordCredentials != null;

  /// Endpoint whose saved web/CSVPN cookie should be forgotten when this
  /// session expires so the next login skips a doomed quick-restore attempt.
  Endpoint? _webCookieEndpoint;

  /// Increments on every new underlying server session (login, logout, or
  /// transparent password auto-relogin) so UI caches like manual search results
  /// can discard potentially session-bound teaching-class IDs.
  int _clientEpoch = 0;
  int get clientEpoch => _clientEpoch;

  bool _sessionExpired = false;
  bool get sessionExpired => _sessionExpired;
  String? _sessionExpiredDetail;
  String get sessionExpiredNotice => _sessionExpiredDetail ?? expiredMessage;

  int _expiryNoticeSeq = 0;
  final ValueNotifier<SessionExpiryNotice?> _expiryNotice = ValueNotifier(null);
  ValueListenable<SessionExpiryNotice?> get expiryNoticeListenable =>
      _expiryNotice;

  Timer? _monitorTimer;
  Timer? _wakeRetryTimer;
  int _monitorRetainers = 0;
  Object? _activeMonitorToken;
  Duration? _activeMonitorInterval;
  DateTime? _lastCheckedAt;
  DateTime? _lastWakeCheckAt;
  bool _backgroundCheckInFlight = false;
  Future<_ReloginOutcome>? _reloginFuture;
  FClient? _reloginSourceClient;

  bool _selectionNotOpen = false;
  bool get selectionNotOpen => _selectionNotOpen;
  DateTime? _scheduledOpenAt;
  DateTime? get scheduledOpenAt => _scheduledOpenAt;
  DateTime? _pipelineScheduledOpenAt;
  DateTime? get pipelineScheduledOpenAt => _pipelineScheduledOpenAt;

  void markSelectionNotOpen() {
    if (_selectionNotOpen) return;
    _selectionNotOpen = true;
    notifyListeners();
  }

  void markSelectionOpen() {
    if (!_selectionNotOpen) return;
    _selectionNotOpen = false;
    notifyListeners();
  }

  void setScheduledOpenAt(DateTime? target, {bool pipeline = false}) {
    if (pipeline) {
      if (_pipelineScheduledOpenAt == target) return;
      _pipelineScheduledOpenAt = target;
    } else {
      if (_scheduledOpenAt == target) return;
      _scheduledOpenAt = target;
    }
    notifyListeners();
  }

  bool _csvpn = false;
  bool get isCsvpn => _csvpn;
  final ValueNotifier<SessionAccountState> _account = ValueNotifier((
    username: null,
    csvpn: false,
    autoRelogin: false,
    expired: false,
  ));
  ValueListenable<SessionAccountState> get accountListenable => _account;
  Future<String>? _vpnCheck;
  final _verified = Stopwatch();

  String get expiredMessage => _csvpn ? 'CSVPN 或教务登录已失效，请重新登录' : '登录已失效，请重新登录';

  /// Whether `init()` has completed successfully for the current client.
  bool inited = false;

  /// In-flight `init()`, so concurrent callers share the same invocation.
  Future<void>? _initFuture;

  /// Changes whenever the bound client or its initialization epoch changes.
  ///
  /// An older async `init()` must never mark a newer client as initialized.
  int _generation = 0;

  /// Number of bridge calls that have not completed yet.
  ///
  /// A logout invalidates these calls immediately, but Rust network requests
  /// cannot be force-cancelled. The next login waits for this count to reach
  /// zero before binding a new course-selection client.
  int _activeRequests = 0;
  Completer<void>? _idleCompleter;

  bool get isLoggedIn => username != null;
  FClient? get client => _client;

  /// Completes once all requests issued by the previous session have drained.
  Future<void> waitForIdle() => _idleCompleter?.future ?? Future.value();

  void _syncAccount() {
    final next = (
      username: username,
      csvpn: _csvpn,
      autoRelogin: canAutoRelogin,
      expired: _sessionExpired,
    );
    if (_account.value != next) _account.value = next;
  }

  /// Binds a newly built, logged-in client for [username].
  ///
  /// Only password logins pass [passwordCredentials] to enable background
  /// keep-alive and automatic re-login. Web/CSVPN logins pass
  /// [webCookieEndpoint] so expired remembered cookies are cleared immediately
  /// upon session expiration.
  void attachClient(
    String username,
    FClient client, {
    bool csvpn = false,
    PasswordReloginCredentials? passwordCredentials,
    Endpoint? webCookieEndpoint,
  }) {
    _stopMonitor();
    _csvpn = csvpn;
    _passwordCredentials = csvpn ? null : passwordCredentials;
    _webCookieEndpoint = passwordCredentials != null ? null : webCookieEndpoint;
    _sessionToken = Object();
    _clientEpoch++;
    _sessionExpired = false;
    _sessionExpiredDetail = null;
    _expiryNotice.value = null;
    _reloginFuture = null;
    _reloginSourceClient = null;
    _backgroundCheckInFlight = false;
    _lastCheckedAt = _clock();
    _lastWakeCheckAt = null;
    _vpnCheck = null;
    _verified
      ..stop()
      ..reset();
    _generation++;
    this.username = username;
    _client = client;
    inited = false;
    _initFuture = null;
    _scheduledOpenAt = null;
    _pipelineScheduledOpenAt = null;
    _selectionNotOpen = false;
    _syncAccount();
    _startMonitor();
    notifyListeners();
  }

  /// Marks the active session as expired and notifies the UI to prompt for
  /// re-login without immediately tearing down the workspace.
  void markExpired({
    String? message,
    bool autoReloginFailed = false,
    bool forcePrompt = false,
  }) {
    if (!isLoggedIn) return;
    final resolved = message ?? _sessionExpiredDetail ?? expiredMessage;
    final effectiveAutoReloginFailed =
        autoReloginFailed || (_expiryNotice.value?.autoReloginFailed ?? false);
    if (_sessionExpired) {
      if (forcePrompt) {
        _expiryNotice.value = SessionExpiryNotice(
          id: ++_expiryNoticeSeq,
          message: resolved,
          autoReloginFailed: effectiveAutoReloginFailed,
        );
      }
      return;
    }
    _stopMonitor();
    final expiredWebEndpoint = _webCookieEndpoint;
    _webCookieEndpoint = null;
    if (expiredWebEndpoint != null) {
      unawaited(
        _forgetWebCookie(expiredWebEndpoint)
            .then((_) {
              logStore.info('已清理失效的网页登录会话缓存', target: 'session');
            })
            .catchError((_) {}),
      );
    }
    _sessionExpired = true;
    _sessionExpiredDetail = resolved;
    _expiryNotice.value = SessionExpiryNotice(
      id: ++_expiryNoticeSeq,
      message: resolved,
      autoReloginFailed: effectiveAutoReloginFailed,
    );
    _syncAccount();
    notifyListeners();
  }

  /// Re-emits the re-login prompt when the user tries to perform an action
  /// after dismissing an earlier expiration dialog.
  void promptReLogin() {
    if (!isLoggedIn || !_sessionExpired) return;
    markExpired(
      message: _sessionExpiredDetail,
      autoReloginFailed: _expiryNotice.value?.autoReloginFailed ?? false,
      forcePrompt: true,
    );
  }

  /// Discards the client and all login state.
  void logout() {
    _stopMonitor();
    _activeMonitorToken = null;
    _activeMonitorInterval = null;
    unawaited(webLogin.close());
    _generation++;
    _clientEpoch++;
    _sessionToken = null;
    _client = null;
    _csvpn = false;
    _passwordCredentials = null;
    _webCookieEndpoint = null;
    _sessionExpired = false;
    _sessionExpiredDetail = null;
    _expiryNotice.value = null;
    _reloginFuture = null;
    _reloginSourceClient = null;
    _backgroundCheckInFlight = false;
    _lastCheckedAt = null;
    _lastWakeCheckAt = null;
    _vpnCheck = null;
    _verified.stop();
    username = null;
    inited = false;
    _initFuture = null;
    _scheduledOpenAt = null;
    _pipelineScheduledOpenAt = null;
    _selectionNotOpen = false;
    _syncAccount();
    notifyListeners();
  }

  void _onCheckSettingsChanged() {
    if (_monitorRetainers == 0 || !isLoggedIn || _sessionExpired) return;
    final nextInterval = monitorInterval;
    if (_activeMonitorInterval == nextInterval) return;
    _startMonitor(intervalUpdated: true);
  }

  String _formatInterval(Duration interval) {
    if (interval.inSeconds % 60 == 0 && interval.inMinutes >= 1) {
      return '${interval.inMinutes} 分钟';
    }
    return '${interval.inSeconds} 秒';
  }

  /// Enables periodic background keep-alive / expiration checks while at least
  /// one app shell retainer is mounted.
  void retainMonitor() {
    _monitorRetainers++;
    if (_monitorRetainers == 1) _startMonitor();
  }

  /// Releases a monitor retainer and stops the background timer when none
  /// remain.
  void releaseMonitor() {
    if (_monitorRetainers == 0) return;
    _monitorRetainers--;
    if (_monitorRetainers == 0) {
      _stopMonitor();
      _activeMonitorToken = null;
      _activeMonitorInterval = null;
    }
  }

  void _startMonitor({bool intervalUpdated = false}) {
    _stopMonitor();
    if (_monitorRetainers == 0 || !isLoggedIn || _sessionExpired) return;
    final interval = monitorInterval;
    if (interval <= Duration.zero) return;
    final label = _formatInterval(interval);
    final sameSessionAndInterval =
        identical(_activeMonitorToken, _sessionToken) &&
        _activeMonitorInterval == interval;
    _activeMonitorToken = _sessionToken;
    _activeMonitorInterval = interval;
    if (intervalUpdated) {
      logStore.info('后台会话检测间隔已更新：每 $label一次', target: 'session');
    } else if (!sameSessionAndInterval) {
      logStore.info(
        canAutoRelogin
            ? '已启动后台会话保活与检测（每 $label一次，失效自动重登）'
            : '已启动后台会话过期检测（每 $label一次）',
        target: 'session',
      );
    }
    _monitorTimer = Timer.periodic(interval, (_) {
      unawaited(checkBackgroundSession(skipIfBusy: true));
    });
  }

  void _stopMonitor() {
    _monitorTimer?.cancel();
    _monitorTimer = null;
    _cancelWakeRetry();
  }

  void _cancelWakeRetry() {
    _wakeRetryTimer?.cancel();
    _wakeRetryTimer = null;
  }

  void _scheduleWakeRetry(Object token) {
    if (_monitorRetainers == 0 ||
        _wakeRetryDelay <= Duration.zero ||
        _sessionExpired ||
        !identical(_sessionToken, token)) {
      return;
    }
    _cancelWakeRetry();
    _wakeRetryTimer = Timer(_wakeRetryDelay, () {
      _wakeRetryTimer = null;
      if (identical(_sessionToken, token) && !_sessionExpired) {
        unawaited(
          _checkBackgroundSession(
            skipIfBusy: true,
            trigger: _BackgroundCheckTrigger.periodic,
          ),
        );
      }
    });
  }

  /// Triggers an immediate background check when returning to the foreground
  /// after enough time has elapsed (e.g. device sleep or backgrounding).
  Future<void> checkBackgroundSessionIfStale() {
    if (!isLoggedIn || _sessionExpired) return Future.value();
    final last = _lastCheckedAt;
    if (last != null && _clock().difference(last) < _resumeCheckMinGap) {
      return Future.value();
    }
    return _checkBackgroundSession(
      skipIfBusy: true,
      trigger: _BackgroundCheckTrigger.appResume,
    );
  }

  /// Triggers an immediate check right after OS wake-from-sleep notifications
  /// (e.g. Windows `WM_POWERBROADCAST`), coalescing duplicate wake broadcasts
  /// and scheduling one short retry if Wi-Fi has not reconnected yet.
  Future<void> checkBackgroundSessionOnSystemWake() {
    if (!isLoggedIn || _sessionExpired) return Future.value();
    final now = _clock();
    final lastWake = _lastWakeCheckAt;
    if (lastWake != null && now.difference(lastWake) < _wakeCheckCooldown) {
      return Future.value();
    }
    _lastWakeCheckAt = now;
    _cancelWakeRetry();
    return _checkBackgroundSession(
      skipIfBusy: true,
      trigger: _BackgroundCheckTrigger.systemWake,
    );
  }

  /// Runs a lightweight background session check.
  ///
  /// - Password login: keeps the server session alive and transparently
  ///   re-logs in if it expired.
  /// - Non-password login (CSVPN / Cookie / Web): detects expiration and
  ///   triggers [markExpired] so the UI prompts the user to log in again.
  Future<void> checkBackgroundSession({
    bool skipIfBusy = false,
    bool fromResume = false,
  }) => _checkBackgroundSession(
    skipIfBusy: skipIfBusy,
    trigger: fromResume
        ? _BackgroundCheckTrigger.appResume
        : _BackgroundCheckTrigger.periodic,
  );

  Future<void> _checkBackgroundSession({
    required bool skipIfBusy,
    required _BackgroundCheckTrigger trigger,
  }) async {
    if (!isLoggedIn || _sessionExpired) return;
    if (_backgroundCheckInFlight || _reloginFuture != null) return;
    final prefix = switch (trigger) {
      _BackgroundCheckTrigger.periodic => '后台会话检测',
      _BackgroundCheckTrigger.appResume => '后台会话检测（返回前台）',
      _BackgroundCheckTrigger.systemWake => '后台会话检测（系统唤醒）',
    };
    if (skipIfBusy && _activeRequests > 0) {
      logStore.debug('$prefix：存在进行中的请求，跳过本次检测', target: 'session');
      return;
    }
    final token = _sessionToken;
    final client = _client;
    if (token == null || client == null) return;

    _backgroundCheckInFlight = true;
    try {
      await _trackRequest(() async {
        final account = (await client.checkLogin().timeout(
          _reloginTimeout,
        )).trim();
        if (_sessionToken != token || !identical(_client, client)) return;
        if (account.isEmpty || (_csvpn && account != username)) {
          throw FError(
            kind: FErrorKind.loginFailed,
            error: _csvpn ? 'CSVPN 教务账号已变更或失效' : '登录已失效',
          );
        }
        _lastCheckedAt = _clock();
        if (_csvpn) {
          _verified
            ..reset()
            ..start();
        }
        logStore.info(
          canAutoRelogin
              ? '$prefix：登录有效（账号 $account，已保活）'
              : _csvpn
              ? '$prefix：CSVPN 会话有效（账号 $account）'
              : '$prefix：登录有效（账号 $account）',
          target: 'session',
        );
      });
    } on FError catch (e) {
      if (_sessionToken != token) return;
      if (e.kind == FErrorKind.loginFailed) {
        if (canAutoRelogin) {
          logStore.warn('$prefix：登录已失效，尝试自动重登…', target: 'session');
          final outcome = await _autoRelogin(failedClient: client, token: token);
          if (_sessionToken != token) return;
          if (outcome.kind == _ReloginOutcomeKind.transientError) {
            logStore.warn(
              '$prefix：自动重登网络异常，稍后重试（${outcome.detail ?? ''}）',
              target: 'session',
            );
            if (trigger == _BackgroundCheckTrigger.systemWake) {
              _scheduleWakeRetry(token);
            }
          }
        } else {
          logStore.error('$prefix：$expiredMessage', target: 'session');
          markExpired(message: expiredMessage);
        }
      } else if (e.kind == FErrorKind.reqwest) {
        logStore.warn('$prefix：网络异常，稍后重试（${e.error}）', target: 'session');
        if (trigger == _BackgroundCheckTrigger.systemWake) {
          _scheduleWakeRetry(token);
        }
      }
    } on TimeoutException {
      logStore.warn('$prefix：请求超时，稍后重试', target: 'session');
      if (trigger == _BackgroundCheckTrigger.systemWake) {
        _scheduleWakeRetry(token);
      }
    } catch (e) {
      debugPrint('后台会话检测跳过: $e');
    } finally {
      _backgroundCheckInFlight = false;
    }
  }

  /// Runs `init()` at most once for the current client.
  ///
  /// Only course-selection paths need it, so it runs lazily before those calls
  /// (see [fetchCourses] / [selectCourse]). On failure the cached Future is
  /// cleared so subsequent calls can retry.
  Future<void> ensureInit() async {
    final token = _sessionToken;
    if (token == null || _client == null) throw StateError('not logged in');
    await _ensureCsvpnVerified(token);
    return _runWithAutoRelogin(
      (client, generation) => _ensureInitFor(client, generation, token),
    );
  }

  Future<void> _ensureCsvpnVerified(Object token) async {
    if (_csvpn &&
        (!_verified.isRunning ||
            _verified.elapsed >= const Duration(minutes: 1))) {
      await verifyLogin();
      _ensureSession(token);
    }
  }

  Future<void> _ensureInitFor(FClient client, int generation, Object token) {
    _ensureSession(token);
    if (_generation != generation || !identical(_client, client)) {
      return Future.error(const _ClientReplacedException());
    }
    if (inited) return Future.value();

    final pending = _initFuture;
    if (pending != null) return pending;

    final future = _runInit(client, generation, token);
    _initFuture = future;
    return future;
  }

  Future<void> _runInit(FClient client, int generation, Object token) async {
    await _selectionRequest(() async {
      try {
        await client.init();
        _ensureSession(token);
        if (_generation != generation || !identical(_client, client)) {
          throw const _ClientReplacedException();
        }
        inited = true;
        if (selectionNotOpen) {
          markSelectionOpen();
        } else {
          notifyListeners();
        }
      } catch (_) {
        // Do not clear a newer client's in-flight initialization.
        if (_generation == generation) {
          _initFuture = null;
        }
        rethrow;
      }
    });
  }

  /// Forces a re-run of `init()`.
  ///
  /// Clears the cached init state and calls [ensureInit] again,
  /// for manual triggering when the course-selection context expires or needs resetting.
  Future<void> reinit() {
    _generation++;
    inited = false;
    _initFuture = null;
    return ensureInit();
  }

  /// Searches courses, running [ensureInit] first.
  Future<Course> fetchCourses(String q) {
    return _selectionRequest(() async {
      final token = _sessionToken;
      if (token == null || _client == null) throw StateError('not logged in');
      await _ensureCsvpnVerified(token);
      return _runWithAutoRelogin((client, generation) async {
        await _ensureInitFor(client, generation, token);
        final course = await client.fetchCourse(q: q);
        _ensureSession(token);
        markSelectionOpen();
        return course;
      });
    });
  }

  /// Submits a course-selection request, running [ensureInit] first.
  ///
  /// Set [retryAfterRelogin] to `false` when [courseDoId] came from an earlier
  /// manual search so an expired session re-logs in cleanly and throws
  /// [SessionReloggedInException] instead of submitting a potentially
  /// session-bound `do_jxb_id`.
  Future<SelectCourseResponse> selectCourse({
    required Course course,
    required String courseDoId,
    bool retryAfterRelogin = true,
  }) {
    return _selectionRequest(() async {
      final token = _sessionToken;
      if (token == null || _client == null) throw StateError('not logged in');
      await _ensureCsvpnVerified(token);
      return _runWithAutoRelogin(
        (client, generation) async {
          await _ensureInitFor(client, generation, token);
          final response = switch (_settings.version) {
            SelectionApi.jk => await client.selectCourseJk(
              course: course,
              courseDoId: courseDoId,
            ),
            SelectionApi.legacy => await client.selectCourse(
              courseId: course.kchId,
              courseDoId: courseDoId,
            ),
          };
          _ensureSession(token);
          if (classifyResponse(response) == GrabOutcome.notOpen) {
            markSelectionNotOpen();
          } else {
            markSelectionOpen();
          }
          return response;
        },
        retryAfterRelogin: retryAfterRelogin,
      );
    });
  }

  /// Verifies whether the current session is still valid by calling `checkLogin`.
  Future<String> verifyLogin() {
    if (!_csvpn) {
      return _runWithAutoRelogin(
        (client, generation) => _verifyAccountFor(client, _sessionToken!),
      );
    }
    final pending = _vpnCheck;
    if (pending != null) return pending;
    _verified.stop();
    late final Future<String> check;
    check =
        _runWithAutoRelogin(
          (client, generation) => _verifyAccountFor(client, _sessionToken!),
        ).whenComplete(() {
          if (identical(_vpnCheck, check)) _vpnCheck = null;
        });
    return _vpnCheck = check;
  }

  Future<String> _verifyAccountFor(FClient client, Object token) {
    return _trackRequest(() async {
      final account = (await client.checkLogin()).trim();
      _ensureSession(token);
      if (account.isEmpty || (_csvpn && account != username)) {
        throw FError(
          kind: FErrorKind.loginFailed,
          error: _csvpn ? 'CSVPN 教务账号已变更或失效' : '登录已失效',
        );
      }
      if (_csvpn) {
        _verified
          ..reset()
          ..start();
      }
      return account;
    });
  }

  Future<T> _runWithAutoRelogin<T>(
    Future<T> Function(FClient client, int generation) operation, {
    bool retryAfterRelogin = true,
  }) async {
    final token = _sessionToken;
    if (token == null || _client == null) {
      throw StateError('not logged in');
    }
    if (_sessionExpired) {
      promptReLogin();
      throw FError(kind: FErrorKind.loginFailed, error: sessionExpiredNotice);
    }

    var retried = false;
    while (true) {
      final pendingRelogin = _reloginFuture;
      if (pendingRelogin != null) {
        final outcome = await pendingRelogin;
        _ensureSession(token);
        if (outcome.kind == _ReloginOutcomeKind.transientError) {
          throw FError(
            kind: FErrorKind.reqwest,
            error: outcome.detail ?? '自动重登网络异常',
          );
        }
        if (outcome.kind == _ReloginOutcomeKind.failed || _sessionExpired) {
          throw FError(
            kind: FErrorKind.loginFailed,
            error: outcome.detail ?? sessionExpiredNotice,
          );
        }
        if (!retryAfterRelogin) {
          throw const SessionReloggedInException();
        }
      }

      final client = _client;
      final generation = _generation;
      if (client == null || _sessionToken != token) {
        throw StateError('session changed while the request was running');
      }

      try {
        final result = await operation(client, generation);
        _ensureSession(token);
        _lastCheckedAt = _clock();
        return result;
      } on _ClientReplacedException {
        _ensureSession(token);
        if (!retryAfterRelogin) {
          throw const SessionReloggedInException();
        }
        continue;
      } on FError catch (e) {
        if (_sessionToken != token) {
          throw StateError('session changed while the request was running');
        }
        if (e.kind != FErrorKind.loginFailed) rethrow;
        if (!canAutoRelogin) {
          markExpired(message: expiredMessage);
          rethrow;
        }
        if (retried) {
          const msg = '登录已失效，自动重登后仍无法验证，请重新登录';
          markExpired(message: msg, autoReloginFailed: true);
          rethrow;
        }
        retried = true;
        final outcome = await _autoRelogin(failedClient: client, token: token);
        _ensureSession(token);
        switch (outcome.kind) {
          case _ReloginOutcomeKind.succeeded:
            if (!retryAfterRelogin) {
              throw const SessionReloggedInException();
            }
            continue;
          case _ReloginOutcomeKind.transientError:
            throw FError(
              kind: FErrorKind.reqwest,
              error: outcome.detail ?? '自动重登网络异常',
            );
          case _ReloginOutcomeKind.failed:
            throw FError(
              kind: FErrorKind.loginFailed,
              error: outcome.detail ?? sessionExpiredNotice,
            );
        }
      }
    }
  }

  Future<_ReloginOutcome> _autoRelogin({
    required FClient failedClient,
    required Object token,
  }) async {
    if (_sessionToken != token) {
      return const _ReloginOutcome.failed('会话已切换');
    }
    if (!canAutoRelogin) {
      markExpired(message: expiredMessage);
      return _ReloginOutcome.failed(expiredMessage);
    }
    // Another concurrent caller already replaced the expired client.
    if (!identical(_client, failedClient)) {
      return const _ReloginOutcome.succeeded();
    }
    final pending = _reloginFuture;
    if (pending != null && identical(_reloginSourceClient, failedClient)) {
      return pending;
    }

    _reloginSourceClient = failedClient;
    late final Future<_ReloginOutcome> task;
    task = _performAutoRelogin(token).whenComplete(() {
      if (identical(_reloginFuture, task)) {
        _reloginFuture = null;
        _reloginSourceClient = null;
      }
    });
    _reloginFuture = task;
    return task;
  }

  Future<_ReloginOutcome> _performAutoRelogin(Object token) async {
    final creds = _passwordCredentials;
    if (creds == null) {
      markExpired(message: expiredMessage);
      return _ReloginOutcome.failed(expiredMessage);
    }
    return _trackRequest(() async {
      logStore.info('检测到登录已失效，正在自动重新登录（${creds.username}）…', target: 'session');
      try {
        final freshClient = await _createClient(backend: creds.backendUrl);
        if (_sessionToken != token) {
          return const _ReloginOutcome.failed('会话已切换');
        }
        await freshClient
            .login(username: creds.username, password: creds.password)
            .timeout(_reloginTimeout);
        if (_sessionToken != token) {
          return const _ReloginOutcome.failed('会话已切换');
        }
        final account = (await freshClient.checkLogin().timeout(
          _reloginTimeout,
        )).trim();
        if (_sessionToken != token) {
          return const _ReloginOutcome.failed('会话已切换');
        }
        if (account.isEmpty) {
          const msg = '登录已失效，自动重登校验失败，请重新登录';
          logStore.error(msg, target: 'session');
          markExpired(message: msg, autoReloginFailed: true);
          return const _ReloginOutcome.failed(msg);
        }

        _generation++;
        _clientEpoch++;
        _client = freshClient;
        inited = false;
        _initFuture = null;
        _sessionExpired = false;
        _sessionExpiredDetail = null;
        _expiryNotice.value = null;
        _lastCheckedAt = _clock();
        _syncAccount();
        _startMonitor();
        toaster.info('会话已过期，已自动重新登录');
        notifyListeners();
        return const _ReloginOutcome.succeeded();
      } on TimeoutException {
        logStore.warn('自动重登超时，稍后将重试', target: 'session');
        return const _ReloginOutcome.transientError('自动重登超时');
      } on FError catch (e) {
        if (_sessionToken != token) {
          return const _ReloginOutcome.failed('会话已切换');
        }
        if (e.kind == FErrorKind.reqwest) {
          logStore.warn('自动重登网络异常：${e.error}', target: 'session');
          return _ReloginOutcome.transientError(e.error);
        }
        const msg = '登录已失效，自动重登失败，请重新登录';
        logStore.error('$msg（${e.error}）', target: 'session');
        markExpired(message: msg, autoReloginFailed: true);
        return const _ReloginOutcome.failed(msg);
      } catch (e) {
        if (_sessionToken != token) {
          return const _ReloginOutcome.failed('会话已切换');
        }
        const msg = '登录已失效，自动重登失败，请重新登录';
        logStore.error('$msg（$e）', target: 'session');
        markExpired(message: msg, autoReloginFailed: true);
        return const _ReloginOutcome.failed(msg);
      }
    });
  }

  Future<T> _selectionRequest<T>(Future<T> Function() operation) async {
    final token = _sessionToken;
    try {
      return await _trackRequest(operation);
    } on FError catch (e) {
      if (token != _sessionToken) {
        throw StateError('session changed during selection');
      }
      if (e.kind == FErrorKind.notyetStarted) markSelectionNotOpen();
      rethrow;
    }
  }

  Future<T> _trackRequest<T>(Future<T> Function() operation) async {
    if (_activeRequests++ == 0) {
      _idleCompleter = Completer<void>();
    }
    try {
      return await operation();
    } finally {
      _activeRequests--;
      if (_activeRequests == 0) {
        _idleCompleter?.complete();
        _idleCompleter = null;
      }
    }
  }

  void _ensureSession(Object? token) {
    if (_sessionToken == null || !identical(_sessionToken, token)) {
      throw StateError('session changed while the request was running');
    }
  }

  @override
  void dispose() {
    _checkSettings?.removeListener(_onCheckSettingsChanged);
    _stopMonitor();
    _account.dispose();
    _expiryNotice.dispose();
    super.dispose();
  }
}

/// Global session singleton.
final session = AppSession(
  selectionSettings,
  checkSettings: sessionCheckSettings,
);
