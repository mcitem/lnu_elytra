import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/grab_outcome.dart';
import '../src/rust/third_party/lnu_elytra.dart';
import '../src/rust/third_party/lnu_elytra/flutter.dart';
import 'selection_settings.dart';
import 'web_login.dart';

/// Single user session: holds the logged-in [FClient] and login state.
///
/// Not persisted — the client and login state exist only in memory;
/// the user must log in again after a restart.
class AppSession extends ChangeNotifier {
  AppSession(this._settings);

  final SelectionSettings _settings;

  /// Username used for login (student ID / account name).
  String? username;

  /// Client, bound on login. `null` before login and after logout.
  FClient? _client;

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
  final ValueNotifier<({String? username, bool csvpn})> _account =
      ValueNotifier((username: null, csvpn: false));
  ValueListenable<({String? username, bool csvpn})> get accountListenable =>
      _account;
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

  /// Binds a newly built, logged-in client for [username].
  void attachClient(String username, FClient client, {bool csvpn = false}) {
    _csvpn = csvpn;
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
    _account.value = (username: username, csvpn: csvpn);
    notifyListeners();
  }

  /// Discards the client and all login state.
  void logout() {
    unawaited(webLogin.close());
    _generation++;
    _client = null;
    _csvpn = false;
    _vpnCheck = null;
    _verified.stop();
    username = null;
    inited = false;
    _initFuture = null;
    _scheduledOpenAt = null;
    _pipelineScheduledOpenAt = null;
    _selectionNotOpen = false;
    _account.value = (username: null, csvpn: false);
    notifyListeners();
  }

  /// Runs `init()` at most once for the current client.
  ///
  /// Only course-selection paths need it, so it runs lazily before those calls
  /// (see [fetchCourses] / [selectCourse]). On failure the cached Future is
  /// cleared so subsequent calls can retry.
  Future<void> ensureInit() async {
    if (_csvpn &&
        (!_verified.isRunning ||
            _verified.elapsed >= const Duration(minutes: 1))) {
      final client = _client!;
      final generation = _generation;
      await verifyLogin();
      _ensureCurrent(client, generation);
    }
    return _ensureInit();
  }

  Future<void> _ensureInit() {
    final c = _client;
    if (c == null) return Future.error(StateError('not logged in'));
    if (inited) return Future.value();

    final pending = _initFuture;
    if (pending != null) return pending;

    final generation = _generation;
    final future = _runInit(c, generation);
    _initFuture = future;
    return future;
  }

  Future<void> _runInit(FClient client, int generation) async {
    await _selectionRequest(() async {
      try {
        await client.init();
        _ensureCurrent(client, generation);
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
  Future<Course> fetchCourses(String q) async {
    return _selectionRequest(() async {
      final c = _client;
      final generation = _generation;
      if (c == null) throw StateError('not logged in');
      await ensureInit();
      _ensureCurrent(c, generation);
      final course = await c.fetchCourse(q: q);
      _ensureCurrent(c, generation);
      markSelectionOpen();
      return course;
    });
  }

  /// Submits a course-selection request, running [ensureInit] first.
  Future<SelectCourseResponse> selectCourse({
    required Course course,
    required String courseDoId,
  }) async {
    return _selectionRequest(() async {
      final c = _client;
      final generation = _generation;
      if (c == null) throw StateError('not logged in');
      await ensureInit();
      _ensureCurrent(c, generation);
      final response = switch (_settings.version) {
        SelectionApi.jk => await c.selectCourseJk(
          course: course,
          courseDoId: courseDoId,
        ),
        SelectionApi.legacy => await c.selectCourse(
          courseId: course.kchId,
          courseDoId: courseDoId,
        ),
      };
      _ensureCurrent(c, generation);
      if (classifyResponse(response) == GrabOutcome.notOpen) {
        markSelectionNotOpen();
      } else {
        markSelectionOpen();
      }
      return response;
    });
  }

  /// Verifies whether the current session is still valid by calling `checkLogin`.
  Future<String> verifyLogin() {
    if (!_csvpn) return _verifyAccount();
    final pending = _vpnCheck;
    if (pending != null) return pending;
    _verified.stop();
    late final Future<String> check;
    check = _verifyAccount().whenComplete(() {
      if (identical(_vpnCheck, check)) _vpnCheck = null;
    });
    return _vpnCheck = check;
  }

  Future<String> _verifyAccount() {
    return _trackRequest(() async {
      final c = _client;
      final generation = _generation;
      if (c == null) throw StateError('not logged in');
      final account = (await c.checkLogin()).trim();
      _ensureCurrent(c, generation);
      if (_csvpn) {
        if (account.isEmpty || account != username) {
          throw const FError(
            kind: FErrorKind.loginFailed,
            error: 'CSVPN 教务账号已变更或失效',
          );
        }
        _verified
          ..reset()
          ..start();
      }
      return account;
    });
  }

  Future<T> _selectionRequest<T>(Future<T> Function() operation) async {
    final generation = _generation;
    try {
      return await _trackRequest(operation);
    } on FError catch (e) {
      if (generation != _generation) {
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

  void _ensureCurrent(FClient client, int generation) {
    if (_generation != generation || !identical(_client, client)) {
      throw StateError('session changed while the request was running');
    }
  }

  @override
  void dispose() {
    _account.dispose();
    super.dispose();
  }
}

/// Global session singleton.
final session = AppSession(selectionSettings);
