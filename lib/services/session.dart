import 'dart:async';

import 'package:flutter/foundation.dart';

import '../src/rust/third_party/lnu_elytra.dart';
import '../src/rust/third_party/lnu_elytra/flutter.dart';

/// Single user session: holds the logged-in [FClient] and login state.
///
/// Not persisted — the client and login state exist only in memory;
/// the user must log in again after a restart.
class AppSession extends ChangeNotifier {
  /// Username used for login (student ID / account name).
  String? username;

  /// Client, bound on login. `null` before login and after logout.
  FClient? _client;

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
  void attachClient(String username, FClient client) {
    _generation++;
    this.username = username;
    _client = client;
    inited = false;
    _initFuture = null;
    notifyListeners();
  }

  /// Discards the client and all login state.
  void logout() {
    _generation++;
    _client = null;
    username = null;
    inited = false;
    _initFuture = null;
    notifyListeners();
  }

  /// Runs `init()` at most once for the current client.
  ///
  /// Only course-selection paths need it, so it runs lazily before those calls
  /// (see [fetchCourses] / [selectCourse]). On failure the cached Future is
  /// cleared so subsequent calls can retry.
  Future<void> ensureInit() {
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
    await _trackRequest(() async {
      try {
        await client.init();
        _ensureCurrent(client, generation);
        inited = true;
        notifyListeners();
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
    return _trackRequest(() async {
      final c = _client;
      final generation = _generation;
      if (c == null) throw StateError('not logged in');
      await ensureInit();
      _ensureCurrent(c, generation);
      final course = await c.fetchCourses(q: q);
      _ensureCurrent(c, generation);
      return course;
    });
  }

  /// Submits a course-selection request, running [ensureInit] first.
  Future<SelectCourseResponse> selectCourse({
    required String courseId,
    required String courseDoId,
  }) async {
    return _trackRequest(() async {
      final c = _client;
      final generation = _generation;
      if (c == null) throw StateError('not logged in');
      await ensureInit();
      _ensureCurrent(c, generation);
      final response = await c.selectCourse(
        courseId: courseId,
        courseDoId: courseDoId,
      );
      _ensureCurrent(c, generation);
      return response;
    });
  }

  /// Verifies whether the current session is still valid by calling `checkLogin`.
  Future<String> verifyLogin() async {
    return _trackRequest(() async {
      final c = _client;
      final generation = _generation;
      if (c == null) throw StateError('not logged in');
      final account = await c.checkLogin();
      _ensureCurrent(c, generation);
      return account;
    });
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
}

/// Global session singleton.
final session = AppSession();
