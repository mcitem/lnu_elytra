import 'dart:async';

import 'package:flutter/material.dart';

import '../../../models/grab_outcome.dart';
import '../../../services/log_store.dart';
import '../../../services/session.dart';
import '../../../src/rust/third_party/lnu_elytra.dart';
import '../../../src/rust/third_party/lnu_elytra/flutter.dart';

/// Processing strategy for the keyword list.
enum GrabStrategy { parallel, sequential }

/// Runtime status of a single keyword.
enum KeywordStatus { pending, running, success, giveUp, failed }

enum _RetryReason { polling, rateLimited, networkError }

enum _JxbAttemptResult {
  success,
  giveUp,
  notOpen,
  retry,
  rateLimited,
  networkError,
  cancelled,
}

class _KeywordTask {
  _KeywordTask(this.keyword, {this.teacherFilter, this.timeFilter});

  final String keyword;
  final String? teacherFilter;
  final String? timeFilter;
  KeywordStatus status = KeywordStatus.pending;
  String note = '';
  int attempts = 0;
  _RetryReason retryReason = _RetryReason.polling;
  int backoffStreak = 0;

  bool get hasFilters =>
      (teacherFilter != null && teacherFilter!.isNotEmpty) ||
      (timeFilter != null && timeFilter!.isNotEmpty);
}

class _TaskNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// Cancellation state for one run of the auto-grab worker.
///
/// Network calls made through the Rust bridge cannot be forcefully aborted,
/// but all waits between attempts can be woken immediately when this signal
/// is completed.  Keeping this state separate from the widget also prevents a
/// stale run from affecting a later run after the page has been rebuilt.
class _RunCancellation {
  _RunCancellation(this.sessionClient);

  final Object? sessionClient;
  final _cancelled = Completer<void>();
  bool isCancelled = false;
  bool loginExpired = false;
  DateTime? _rateLimitedUntil;

  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (isCancelled) return;
    isCancelled = true;
    _cancelled.complete();
  }

  void deferAfterRateLimit(Duration delay) {
    final until = DateTime.now().add(delay);
    final current = _rateLimitedUntil;
    if (current == null || until.isAfter(current)) {
      _rateLimitedUntil = until;
    }
  }

  Duration get rateLimitDelay {
    final until = _rateLimitedUntil;
    if (until == null) return Duration.zero;
    final delay = until.difference(DateTime.now());
    return delay.isNegative ? Duration.zero : delay;
  }
}

/// Auto course-grabbing tab with a collapsible strategy panel.
class AutoGrabTab extends StatefulWidget {
  const AutoGrabTab({super.key});

  @override
  State<AutoGrabTab> createState() => _AutoGrabTabState();
}

class _AutoGrabTabState extends State<AutoGrabTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  static const _kButtonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(8)),
  );
  static final _kAddStyle = FilledButton.styleFrom(
    padding: EdgeInsets.zero,
    shape: _kButtonShape,
  );
  static final _kFilledStyle = FilledButton.styleFrom(shape: _kButtonShape);
  static final _kOutlinedStyle = OutlinedButton.styleFrom(shape: _kButtonShape);

  final _inputCtrl = TextEditingController();
  final _teacherFilterCtrl = TextEditingController();
  final _timeFilterCtrl = TextEditingController();
  final _retryIntervalCtrl = TextEditingController();
  final _taskNotifier = _TaskNotifier();
  final List<_KeywordTask> _tasks = [];

  static const _kMinRetryIntervalMs = 100;
  static const _kMaxRetryIntervalMs = 30000;
  static const _kRateLimitBackoffStartMs = 500;
  static const _kRateLimitBackoffCapMs = 5000;
  static const _kNetworkBackoffStartMs = 1000;
  static const _kNetworkBackoffCapMs = 8000;

  GrabStrategy _strategy = GrabStrategy.parallel;
  int _retryIntervalMs = 100;

  bool _running = false;
  bool _cancelRequested = false;
  bool _strategyExpanded = true;
  _RunCancellation? _activeRun;

  @override
  void initState() {
    super.initState();
    _retryIntervalCtrl.text = '$_retryIntervalMs';
  }

  @override
  void dispose() {
    _requestCancel();
    _inputCtrl.dispose();
    _teacherFilterCtrl.dispose();
    _timeFilterCtrl.dispose();
    _retryIntervalCtrl.dispose();
    _taskNotifier.dispose();
    super.dispose();
  }

  void _addKeyword() {
    final kw = _inputCtrl.text.trim();
    if (kw.isEmpty) return;
    final tf = _teacherFilterCtrl.text.trim();
    final st = _timeFilterCtrl.text.trim();
    final teacherFilter = tf.isEmpty ? null : tf;
    final timeFilter = st.isEmpty ? null : st;
    if (_tasks.any(
      (t) =>
          t.keyword == kw &&
          t.teacherFilter == teacherFilter &&
          t.timeFilter == timeFilter,
    )) {
      _inputCtrl.clear();
      return;
    }
    setState(() {
      _tasks.add(
        _KeywordTask(kw, teacherFilter: teacherFilter, timeFilter: timeFilter),
      );
      _inputCtrl.clear();
      _teacherFilterCtrl.clear();
      _timeFilterCtrl.clear();
    });
  }

  void _removeAt(int i) {
    if (_running) return;
    setState(() => _tasks.removeAt(i));
  }

  Future<void> _start() async {
    if (_tasks.isEmpty || _running) return;

    final run = _RunCancellation(session.client);
    _activeRun = run;
    setState(() {
      _running = true;
      _cancelRequested = false;
      _strategyExpanded = false;
      for (final t in _tasks) {
        t.status = KeywordStatus.pending;
        t.note = '';
        t.attempts = 0;
        t.retryReason = _RetryReason.polling;
        t.backoffStreak = 0;
      }
    });

    try {
      await _runLoop(run);
    } finally {
      // Complete the cancellation future even after a normal finish so any
      // losing branches created by Future.any can release their listeners.
      run.cancel();
      if (identical(_activeRun, run)) {
        _activeRun = null;
      }
      if (mounted) {
        setState(() {
          _running = false;
          _cancelRequested = false;
          for (final t in _tasks) {
            if (!_isSettled(t)) {
              t.status = KeywordStatus.pending;
              t.note = '';
            }
          }
        });
      }
      if (run.loginExpired && identical(session.client, run.sessionClient)) {
        session.logout();
      }
    }
  }

  void _requestCancel() {
    _cancelRequested = true;
    _activeRun?.cancel();
  }

  void _cancel() {
    if (!_running) return;
    _requestCancel();
    if (!mounted) return;
    setState(() {
      for (final t in _tasks) {
        if (!_isSettled(t)) {
          t.status = KeywordStatus.running;
          t.note = '停止中，正在等待已发送的请求结束...';
        }
      }
    });
  }

  bool _isActive(_RunCancellation run) =>
      mounted &&
      !_cancelRequested &&
      !run.isCancelled &&
      identical(_activeRun, run);

  bool _isSettled(_KeywordTask t) =>
      t.status == KeywordStatus.success || t.status == KeywordStatus.giveUp;

  Future<void> _runLoop(_RunCancellation run) async {
    final remaining = _tasks.where((t) => !_isSettled(t)).toList();
    if (_strategy == GrabStrategy.parallel) {
      await Future.wait(remaining.map((t) => _runTask(t, run)));
      return;
    }

    for (final t in remaining) {
      if (!_isActive(run)) break;
      await _runTask(t, run);
    }
  }

  Future<void> _runTask(_KeywordTask t, _RunCancellation run) async {
    while (_isActive(run) && !_isSettled(t)) {
      await _waitForRateLimit(run);
      if (!_isActive(run) || _isSettled(t)) break;

      final reason = await _attempt(t, run);
      if (reason == null || !_isActive(run) || _isSettled(t)) break;
      _recordRetryReason(t, reason);
      final delay = _retryDelayMs(t);
      if (reason == _RetryReason.rateLimited) {
        run.deferAfterRateLimit(Duration(milliseconds: delay));
      }
      await _delay(run, delay);
    }
  }

  Future<void> _waitForRateLimit(_RunCancellation run) async {
    while (_isActive(run)) {
      final delay = run.rateLimitDelay;
      if (delay == Duration.zero) return;
      await _delay(run, delay.inMilliseconds);
    }
  }

  int _effectiveRetryBaseMs() {
    if (_retryIntervalMs < _kMinRetryIntervalMs) {
      return _kMinRetryIntervalMs;
    }
    if (_retryIntervalMs > _kMaxRetryIntervalMs) {
      return _kMaxRetryIntervalMs;
    }
    return _retryIntervalMs;
  }

  void _recordRetryReason(_KeywordTask t, _RetryReason reason) {
    if (reason == _RetryReason.polling) {
      t.retryReason = reason;
      t.backoffStreak = 0;
      return;
    }

    if (t.retryReason == reason) {
      t.backoffStreak++;
    } else {
      t.retryReason = reason;
      t.backoffStreak = 1;
    }
  }

  int _retryDelayMs(_KeywordTask t) {
    final base = _effectiveRetryBaseMs();
    return switch (t.retryReason) {
      _RetryReason.polling => base,
      _RetryReason.rateLimited => _backoffDelayMs(
        base: base,
        minimum: _kRateLimitBackoffStartMs,
        cap: _kRateLimitBackoffCapMs,
        streak: t.backoffStreak,
      ),
      _RetryReason.networkError => _backoffDelayMs(
        base: base,
        minimum: _kNetworkBackoffStartMs,
        cap: _kNetworkBackoffCapMs,
        streak: t.backoffStreak,
      ),
    };
  }

  int _backoffDelayMs({
    required int base,
    required int minimum,
    required int cap,
    required int streak,
  }) {
    var delay = base > minimum ? base : minimum;
    final effectiveCap = base > cap ? base : cap;
    final exponent = streak <= 1 ? 0 : (streak - 1 > 6 ? 6 : streak - 1);
    for (var i = 0; i < exponent && delay < effectiveCap; i++) {
      delay = delay > effectiveCap ~/ 2 ? effectiveCap : delay * 2;
    }
    return delay > effectiveCap ? effectiveCap : delay;
  }

  Future<void> _delay(_RunCancellation run, int milliseconds) async {
    if (!_isActive(run)) return;
    await Future.any<void>([
      Future<void>.delayed(Duration(milliseconds: milliseconds)),
      run.whenCancelled,
    ]);
  }

  /// Match teaching classes against filter criteria.
  ///
  /// Return only teaching classes matching the requested teacher and schedule
  /// filters.  A non-empty filter must never silently select another class.
  List<Jxb> _matchJxbs(Course course, _KeywordTask t) {
    if (course.jxb.isEmpty) return [];

    final tf = t.teacherFilter ?? '';
    final st = t.timeFilter ?? '';

    if (tf.isEmpty && st.isEmpty) return course.jxb;

    final matched = course.jxb.where((jxb) {
      final teacherOk = tf.isEmpty || jxb.jsxx.contains(tf);
      final timeOk = st.isEmpty || jxb.sksj.contains(st);
      return teacherOk && timeOk;
    }).toList();

    return matched;
  }

  Future<_RetryReason?> _attempt(_KeywordTask t, _RunCancellation run) async {
    if (!_isActive(run)) return null;
    _update(t, KeywordStatus.running, '查询中...', run: run);
    t.attempts++;

    try {
      // Bridge requests cannot be cancelled. Await the in-flight operation so
      // a stopped run cannot overlap a newly started run.
      final course = await session.fetchCourses(t.keyword);
      if (!_isActive(run)) return null;
      logStore.info(
        'Course fetched: keyword="${t.keyword}", kchId=${course.kchId}, jxb_count=${course.jxb.length}',
      );

      final jxbs = _matchJxbs(course, t);
      if (jxbs.isEmpty) {
        if (t.hasFilters) {
          _update(t, KeywordStatus.giveUp, '未找到符合筛选条件的教学班，已停止', run: run);
          return null;
        } else {
          _update(
            t,
            KeywordStatus.running,
            '暂无教学班，重试中（第 ${t.attempts} 次）',
            run: run,
          );
        }
        return _RetryReason.polling;
      }

      for (final jxb in jxbs) {
        if (!_isActive(run)) return null;
        final result = await _tryJxb(t, course, jxb, run);
        switch (result) {
          case _JxbAttemptResult.success:
          case _JxbAttemptResult.giveUp:
          case _JxbAttemptResult.cancelled:
            return null;
          case _JxbAttemptResult.notOpen:
            _update(
              t,
              KeywordStatus.running,
              '选课尚未开放，继续轮询（第 ${t.attempts} 次）',
              run: run,
            );
            return _RetryReason.polling;
          case _JxbAttemptResult.rateLimited:
            _update(
              t,
              KeywordStatus.running,
              '服务器限流，短暂退避后重试（第 ${t.attempts} 次）',
              run: run,
            );
            return _RetryReason.rateLimited;
          case _JxbAttemptResult.networkError:
            _update(
              t,
              KeywordStatus.failed,
              '网络异常，短暂退避后重试（第 ${t.attempts} 次）',
              run: run,
            );
            return _RetryReason.networkError;
          case _JxbAttemptResult.retry:
            break;
        }
      }
      if (!_isSettled(t)) {
        _update(
          t,
          KeywordStatus.running,
          '匹配 ${jxbs.length} 个教学班，重试中（第 ${t.attempts} 次）',
          run: run,
        );
      }
      return _RetryReason.polling;
    } on FError catch (e) {
      final disposition = classifyGrabError(e.kind);
      if (disposition == GrabErrorDisposition.loginExpired) {
        _markLoginExpired(run);
        return null;
      }
      if (!_isActive(run)) return null;
      logStore.error('Auto-grab error: keyword="${t.keyword}", ${e.error}');
      switch (disposition) {
        case GrabErrorDisposition.loginExpired:
          _markLoginExpired(run);
          return null;
        case GrabErrorDisposition.notOpen:
          return _handleNotOpenError(t, run);
        case GrabErrorDisposition.networkError:
          return _handleNetworkError(t, e, run);
        case GrabErrorDisposition.noMatch:
          return _stopAfterError(t, '未找到对应课程或教学班，已停止', run);
        case GrabErrorDisposition.fatal:
          return _stopAfterError(t, '无法继续：${e.error}（已停止）', run);
      }
    } catch (e) {
      if (!_isActive(run)) return null;
      logStore.error('Exception during grab: keyword="${t.keyword}", error=$e');
      _update(
        t,
        KeywordStatus.failed,
        '错误：$e（第 ${t.attempts} 次，将重试）',
        run: run,
      );
      return _RetryReason.networkError;
    }
  }

  Future<_JxbAttemptResult> _tryJxb(
    _KeywordTask t,
    Course course,
    Jxb jxb,
    _RunCancellation run,
  ) async {
    try {
      final resp = await session.selectCourse(
        courseId: course.kchId,
        courseDoId: jxb.doId,
      );
      logStore.info(
        'SelectCourseResponse: keyword="${t.keyword}", jxbId=${jxb.jxbId}, flag=${resp.flag}, msg=${resp.msg}',
      );
      final outcome = classifyResponse(resp);
      if (isAlreadySelectedResponse(resp) && t.hasFilters) {
        _update(
          t,
          KeywordStatus.giveUp,
          '课程已有教学班，无法确认是否符合筛选条件，已停止',
          run: run,
          allowCancelled: true,
        );
        return _JxbAttemptResult.giveUp;
      }
      if (outcome == GrabOutcome.success) {
        final msg = resp.flag == '1' ? '选课成功' : (resp.msg ?? '未知结果');
        _update(
          t,
          KeywordStatus.success,
          '${jxb.jsxx} - $msg',
          run: run,
          allowCancelled: true,
        );
      }
      if (outcome == GrabOutcome.giveUp) {
        _update(
          t,
          KeywordStatus.giveUp,
          '${jxb.jsxx} - 无法选择（第 ${t.attempts} 次）',
          run: run,
          allowCancelled: true,
        );
      }
      if (!_isActive(run) &&
          outcome != GrabOutcome.success &&
          outcome != GrabOutcome.giveUp) {
        return _JxbAttemptResult.cancelled;
      }
      return switch (outcome) {
        GrabOutcome.success => _JxbAttemptResult.success,
        GrabOutcome.giveUp => _JxbAttemptResult.giveUp,
        GrabOutcome.notOpen => _JxbAttemptResult.notOpen,
        GrabOutcome.rateLimited => _JxbAttemptResult.rateLimited,
        GrabOutcome.retry => _JxbAttemptResult.retry,
      };
    } on FError catch (e) {
      final disposition = classifyGrabError(e.kind);
      if (disposition == GrabErrorDisposition.loginExpired) {
        _markLoginExpired(run);
        return _JxbAttemptResult.cancelled;
      }
      if (!_isActive(run)) return _JxbAttemptResult.cancelled;
      logStore.error(
        'SelectCourse error: keyword="${t.keyword}", jxbId=${jxb.jxbId}, ${e.error}',
      );
      switch (disposition) {
        case GrabErrorDisposition.loginExpired:
          _markLoginExpired(run);
          return _JxbAttemptResult.cancelled;
        case GrabErrorDisposition.notOpen:
          return _JxbAttemptResult.notOpen;
        case GrabErrorDisposition.networkError:
          return _JxbAttemptResult.networkError;
        case GrabErrorDisposition.noMatch:
        case GrabErrorDisposition.fatal:
          return _stopJxbAfterError(t, e, run);
      }
    } catch (e) {
      if (!_isActive(run)) return _JxbAttemptResult.cancelled;
      logStore.error(
        'SelectCourse exception: keyword="${t.keyword}", jxbId=${jxb.jxbId}, error=$e',
      );
      return _JxbAttemptResult.networkError;
    }
  }

  void _markLoginExpired(_RunCancellation run) {
    if (!run.loginExpired) {
      logStore.error('检测到登录失效，等待已发送的请求结束后退出登录...');
    }
    run.loginExpired = true;
    _cancelRequested = true;
    run.cancel();
  }

  _RetryReason _handleNotOpenError(_KeywordTask t, _RunCancellation run) {
    _update(
      t,
      KeywordStatus.running,
      '选课尚未开放，继续轮询（第 ${t.attempts} 次）',
      run: run,
    );
    return _RetryReason.polling;
  }

  _RetryReason _handleNetworkError(
    _KeywordTask t,
    FError error,
    _RunCancellation run,
  ) {
    _update(
      t,
      KeywordStatus.failed,
      '网络错误：${error.error}（第 ${t.attempts} 次，将重试）',
      run: run,
    );
    return _RetryReason.networkError;
  }

  _RetryReason? _stopAfterError(
    _KeywordTask t,
    String message,
    _RunCancellation run,
  ) {
    _update(t, KeywordStatus.giveUp, message, run: run);
    return null;
  }

  _JxbAttemptResult _stopJxbAfterError(
    _KeywordTask t,
    FError error,
    _RunCancellation run,
  ) {
    _update(t, KeywordStatus.giveUp, '无法继续：${error.error}（已停止）', run: run);
    return _JxbAttemptResult.giveUp;
  }

  void _update(
    _KeywordTask t,
    KeywordStatus status,
    String note, {
    _RunCancellation? run,
    bool allowCancelled = false,
  }) {
    if (run != null) {
      final canUpdate = allowCancelled
          ? mounted && identical(_activeRun, run)
          : _isActive(run);
      if (!canUpdate) return;
    }
    t.status = status;
    t.note = note;
    if (mounted) _taskNotifier.notify();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    return Column(
      children: [
        _buildControls(),
        const Divider(height: 1),
        Expanded(
          child: ListenableBuilder(
            listenable: _taskNotifier,
            builder: (context, _) => _buildList(),
          ),
        ),
      ],
    );
  }

  Widget _buildControls() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 300),
            sizeCurve: Curves.easeInOut,
            crossFadeState: _strategyExpanded
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            firstChild: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildInputRow(),
                const SizedBox(height: 12),
                _buildFilterSection(),
                const SizedBox(height: 16),
                _buildStrategyPanel(),
              ],
            ),
            secondChild: const SizedBox(width: double.infinity),
          ),
          TextButton.icon(
            onPressed: _running
                ? null
                : () => setState(() => _strategyExpanded = !_strategyExpanded),
            icon: Icon(
              _strategyExpanded ? Icons.expand_less : Icons.expand_more,
            ),
            label: Text(_strategyExpanded ? '收起' : '展开'),
          ),
          const SizedBox(height: 12),
          _buildActionButtons(),
          if (_running)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '任务运行中',
                style: TextStyle(color: Colors.orange, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildInputRow() {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _inputCtrl,
            enabled: !_running,
            decoration: const InputDecoration(
              labelText: '输入课程号或精确教学班',
              hintText: '建议使用精确教学班',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.add_task),
            ),
            onSubmitted: (_) {
              if (!_running) _addKeyword();
            },
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 56,
          width: 56,
          child: FilledButton(
            onPressed: _running ? null : _addKeyword,
            style: _kAddStyle,
            child: const Icon(Icons.add),
          ),
        ),
      ],
    );
  }

  Widget _buildFilterSection() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.tune,
              size: 14,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              '筛选条件',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            final teacher = _buildTeacherFilterInput();
            final time = _buildTimeFilterInput();
            if (constraints.maxWidth < 520) {
              return Column(
                children: [teacher, const SizedBox(height: 8), time],
              );
            }
            return Row(
              children: [
                Expanded(child: teacher),
                const SizedBox(width: 8),
                Expanded(child: time),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildTeacherFilterInput() {
    return TextField(
      controller: _teacherFilterCtrl,
      enabled: !_running,
      decoration: const InputDecoration(
        labelText: '教师（jsxx）',
        hintText: '可选，如：张三',
        border: OutlineInputBorder(),
        isDense: true,
        prefixIcon: Icon(Icons.person_outline, size: 20),
      ),
    );
  }

  Widget _buildTimeFilterInput() {
    return TextField(
      controller: _timeFilterCtrl,
      enabled: !_running,
      decoration: const InputDecoration(
        labelText: '时间（sksj）',
        hintText: '可选，如：星期四第9-10节{9-16周}',
        border: OutlineInputBorder(),
        isDense: true,
        prefixIcon: Icon(Icons.schedule, size: 20),
      ),
    );
  }

  Widget _buildStrategyPanel() {
    return Column(
      children: [
        _buildKeywordStrategySelector(),
        const SizedBox(height: 12),
        _buildRetryIntervalInput(),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _buildKeywordStrategySelector() {
    return Row(
      children: [
        const Text('课程策略：'),
        const SizedBox(width: 8),
        Expanded(
          child: SegmentedButton<GrabStrategy>(
            segments: const [
              ButtonSegment(value: GrabStrategy.parallel, label: Text('并行')),
              ButtonSegment(value: GrabStrategy.sequential, label: Text('按顺序')),
            ],
            selected: {_strategy},
            onSelectionChanged: _running
                ? null
                : (s) => setState(() => _strategy = s.first),
          ),
        ),
      ],
    );
  }

  Widget _buildRetryIntervalInput() {
    return Row(
      children: [
        const Text('重试间隔(ms)：'),
        const SizedBox(width: 8),
        SizedBox(
          width: 120,
          child: TextField(
            enabled: !_running,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              isDense: true,
            ),
            controller: _retryIntervalCtrl,
            onChanged: (v) {
              final val = int.tryParse(v);
              if (val != null && val >= 0) {
                setState(() => _retryIntervalMs = val);
              }
            },
          ),
        ),
      ],
    );
  }

  Widget _buildActionButtons() {
    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            onPressed: (_running || _tasks.isEmpty) ? null : _start,
            style: _kFilledStyle,
            icon: _running
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.play_arrow),
            label: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_running ? '抢课中...' : '启动任务'),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: (_running && !_cancelRequested) ? _cancel : null,
            style: _kOutlinedStyle,
            icon: const Icon(Icons.stop),
            label: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_cancelRequested ? '停止中...' : '取消任务'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildList() {
    if (_tasks.isEmpty) {
      return const Center(
        child: Text('添加一个或多个关键字，然后启动任务', style: TextStyle(color: Colors.grey)),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _tasks.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) => _buildTaskTile(i, _tasks[i]),
    );
  }

  Widget _buildTaskTile(int i, _KeywordTask t) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: _buildStatusIcon(t.status),
      title: Text(t.keyword),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (t.hasFilters) _buildFilterChips(t),
          if (t.note.isNotEmpty) Text(t.note),
        ],
      ),
      trailing: _running
          ? null
          : IconButton(
              icon: const Icon(Icons.close, size: 18),
              tooltip: '移除',
              onPressed: () => _removeAt(i),
            ),
    );
  }

  Widget _buildFilterChips(_KeywordTask t) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(
        spacing: 4,
        runSpacing: 2,
        children: [
          if (t.teacherFilter != null)
            _chip(Icons.person_outline, t.teacherFilter!),
          if (t.timeFilter != null) _chip(Icons.schedule, t.timeFilter!),
        ],
      ),
    );
  }

  Widget _chip(IconData icon, String label) {
    return Chip(
      avatar: Icon(icon, size: 14),
      label: Text(label, style: const TextStyle(fontSize: 11)),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      labelPadding: const EdgeInsets.only(right: 4),
    );
  }

  Widget _buildStatusIcon(KeywordStatus s) {
    switch (s) {
      case KeywordStatus.pending:
        return const Icon(Icons.schedule, color: Colors.grey);
      case KeywordStatus.running:
        return const SizedBox(
          height: 20,
          width: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
      case KeywordStatus.success:
        return const Icon(Icons.check_circle, color: Colors.green);
      case KeywordStatus.giveUp:
        return const Icon(Icons.do_not_disturb_on, color: Colors.redAccent);
      case KeywordStatus.failed:
        return const Icon(Icons.error_outline, color: Colors.orange);
    }
  }
}
