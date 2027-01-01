import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../models/grab_outcome.dart';
import '../../../models/grab_queue_config.dart';
import '../../../services/log_store.dart';
import '../../../services/session.dart';
import '../../../src/rust/third_party/lnu_elytra.dart';
import '../../../src/rust/third_party/lnu_elytra/flutter.dart';

export '../../../models/grab_queue_config.dart';

/// Runtime status of a single keyword.
enum KeywordStatus {
  pending,
  running,
  success,
  quotaReached,
  giveUp,
  failed,
  skipped,
}

enum TaskValidationState { unknown, checking, valid, notFound, notOpen }

enum _RetryReason { polling, rateLimited, networkError }

typedef RunProgress = ({int finished, int succeeded, int total});

/// A row listens only to its own status, independently of other requests.
class KeywordTask extends ChangeNotifier {
  KeywordTask._(this.keyword, this.teacherFilter, this.timeFilter);

  final String keyword;
  final String? teacherFilter;
  final String? timeFilter;
  // Once identified as a class ID, never fall back to another class on retry.
  bool _targetsClass = false;
  TaskCourseInfo? _courseInfo;
  TaskValidationState _validationState = TaskValidationState.unknown;
  String _validationNote = '';
  TaskCourseInfo? get courseInfo => _courseInfo;
  TaskValidationState get validationState => _validationState;
  String get validationNote => _validationNote;
  bool get isInvalid => validationState == TaskValidationState.notFound;

  void _setValidation(
    TaskValidationState state, [
    String note = '',
    TaskCourseInfo? info,
  ]) {
    final next = info ?? _courseInfo;
    if (state == _validationState &&
        note == _validationNote &&
        next == _courseInfo) {
      return;
    }
    _validationState = state;
    _validationNote = note;
    _courseInfo = next;
    notifyListeners();
  }

  List<Jxb> _applyCourse(Course course) {
    _targetsClass = _targetsClass || course.jxb.any((j) => j.jxbId == keyword);
    final matches = course.jxb.where(_matches).toList(growable: false);
    final preferred = matches.firstOrNull;
    final name = course.kcmc.trim();
    final info = TaskCourseInfo(
      courseName: name.isEmpty ? null : name,
      courseId: course.kchId,
      jxbId: preferred?.jxbId,
      teacher: preferred?.jsxx,
      schedule: preferred?.sksj,
      matchedClassCount: matches.length,
    );
    if (matches.isEmpty) {
      _setValidation(
        TaskValidationState.notFound,
        course.jxb.isEmpty ? '未找到该教学班' : '无匹配教学班',
        info,
      );
    } else {
      _setValidation(TaskValidationState.valid, '', info);
    }
    return matches;
  }

  KeywordStatus _status = KeywordStatus.pending;
  String _note = '';
  int _attempts = 0;

  KeywordStatus get status => _status;
  String get note => _note;
  int get attempts => _attempts;
  bool get hasFilters =>
      _targetsClass || teacherFilter != null || timeFilter != null;
  bool get canRetry =>
      status == KeywordStatus.failed ||
      status == KeywordStatus.giveUp ||
      status == KeywordStatus.skipped;
  // Quota exhaustion satisfies a branch without claiming an enrollment.
  bool get _goalMet =>
      status == KeywordStatus.success || status == KeywordStatus.quotaReached;
  bool get _settled => _goalMet || canRetry;

  void _update(KeywordStatus status, String note) {
    if (_status == status && _note == note) return;
    _status = status;
    _note = note;
    notifyListeners();
  }

  bool _matches(Jxb jxb) =>
      (!_targetsClass || jxb.jxbId == keyword) &&
      (teacherFilter == null || jxb.jsxx.contains(teacherFilter!)) &&
      (timeFilter == null || jxb.sksj.contains(timeFilter!));
}

/// A stage in the grab pipeline. Tasks within a stage run in parallel; stages
/// execute sequentially according to [trigger], [completionRule], and [maxAttempts].
class GrabStage extends ChangeNotifier {
  GrabStage._({required this.id});

  final int id;
  final _tasks = <KeywordTask>[];
  late final List<KeywordTask> tasks = UnmodifiableListView(_tasks);

  StageTrigger _trigger = StageTrigger.always;
  StageTrigger get trigger => _trigger;

  StageCompletionRule _completionRule = StageCompletionRule.all;
  StageCompletionRule get completionRule => _completionRule;

  /// Optional cap on attempts while waiting for a definitive reply.
  int? _maxAttempts;
  int? get maxAttempts => _maxAttempts;

  void _applyTemplate(PipelineTemplate template, {required bool first}) {
    _trigger = first ? StageTrigger.always : template.trigger;
    _completionRule = template.completionRule;
    _maxAttempts = null;
  }

  bool _active = false;
  bool get active => _active;

  void _setActive(bool value) {
    if (_active == value) return;
    _active = value;
    notifyListeners();
  }
}

class _StageScope {
  bool cancelled = false;
  final _onCancel = Completer<void>();
  final _timers = <Timer, Completer<void>>{};

  Future<void> get onCancel => _onCancel.future;

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    if (!_onCancel.isCompleted) _onCancel.complete();
    for (final entry in _timers.entries) {
      entry.key.cancel();
      if (!entry.value.isCompleted) entry.value.complete();
    }
    _timers.clear();
  }
}

/// Owns waits for a single batch. Bridge calls cannot be aborted, so we
/// interrupt timers immediately and let in-flight requests finish.
class _Run {
  _Run(this.sessionToken, this.tasks, this.intervalMs);

  final Object? sessionToken;
  final List<KeywordTask> tasks;
  final int intervalMs;
  final elapsed = Stopwatch()..start();
  bool cancelled = false;
  bool loginExpired = false;
  final _timers = <Timer, Completer<void>>{};
  final _rateLimits = <Future<void>>{};

  void cancel() {
    cancelled = true;
    for (final entry in _timers.entries) {
      entry.key.cancel();
      if (!entry.value.isCompleted) entry.value.complete();
    }
    _timers.clear();
  }

  // Concurrent rate limits overlap. Every worker waits for the longest one.
  Future<void> waitForRateLimit({_StageScope? scope}) async {
    while (!cancelled &&
        !(scope?.cancelled ?? false) &&
        _rateLimits.isNotEmpty) {
      final first = _rateLimits.first;
      if (scope != null) {
        await Future.any<void>([first, scope.onCancel]);
      } else {
        await first;
      }
    }
  }

  Future<void> delay(
    _RetryReason reason,
    int streak, {
    _StageScope? scope,
  }) async {
    if (cancelled || (scope?.cancelled ?? false)) return;
    final millis = switch (reason) {
      _RetryReason.polling => intervalMs,
      _RetryReason.rateLimited => _backoff(streak, 500, 5000),
      _RetryReason.networkError => _backoff(streak, 1000, 8000),
    };
    final done = Completer<void>();
    final timer = Timer(Duration(milliseconds: millis), () {
      if (!done.isCompleted) done.complete();
    });
    _timers[timer] = done;
    if (scope != null) scope._timers[timer] = done;
    if (reason == _RetryReason.rateLimited) _rateLimits.add(done.future);
    await done.future;
    _timers.remove(timer);
    scope?._timers.remove(timer);
    _rateLimits.remove(done.future);
  }

  int _backoff(int streak, int minimum, int cap) {
    final base = math.max(intervalMs, minimum);
    final exponent = math.min(streak - 1, 6);
    return math.min(base << exponent, math.max(cap, intervalMs));
  }
}

/// Only task/stage structure edits and changes to the run lifecycle notify the
/// page. Individual attempts update [KeywordTask] and completions update [progress].
class AutoGrabController extends ChangeNotifier {
  AutoGrabController(this._session, {VoidCallback? onConfigChanged})
    : _onConfigChanged = onConfigChanged {
    _stages.add(GrabStage._(id: _nextStageId++));
  }

  final AppSession _session;
  final VoidCallback? _onConfigChanged;
  int _nextStageId = 1;
  final _stages = <GrabStage>[];
  late final List<GrabStage> stages = UnmodifiableListView(_stages);
  GrabStage? _targetStage;
  PipelineTemplate? _pipelineTemplate = PipelineTemplate.byResult;
  PipelineTemplate? get pipelineTemplate => _pipelineTemplate;

  GrabStrategy _strategy = GrabStrategy.parallel;
  GrabStrategy get strategy => _strategy;

  int _retryIntervalMs = minRetryIntervalMs;
  int get retryIntervalMs => _retryIntervalMs;

  int _restoreVersion = 0;
  int get restoreVersion => _restoreVersion;

  void setExecutionConfig({GrabStrategy? strategy, int? retryIntervalMs}) {
    var changed = false;
    if (strategy != null &&
        strategy != GrabStrategy.pipeline &&
        _strategy != strategy) {
      _strategy = strategy;
      changed = true;
    }
    if (retryIntervalMs != null &&
        retryIntervalMs >= minRetryIntervalMs &&
        retryIntervalMs <= maxRetryIntervalMs &&
        _retryIntervalMs != retryIntervalMs) {
      _retryIntervalMs = retryIntervalMs;
      changed = true;
    }
    if (changed) {
      _notifyConfigChanged();
      notifyListeners();
    }
  }

  void _notifyConfigChanged() => _onConfigChanged?.call();

  /// Exports a serializable snapshot of user-configured tasks, stages, and
  /// execution settings (excluding transient runtime status).
  SavedQueueState exportSnapshot({DateTime? scheduledOpenAt}) {
    return SavedQueueState(
      stages: [
        for (final stage in _stages)
          SavedStageEntry(
            trigger: stage._trigger,
            completionRule: stage._completionRule,
            maxAttempts: stage._maxAttempts,
            tasks: [
              for (final task in stage._tasks)
                SavedTaskEntry(
                  keyword: task.keyword,
                  teacherFilter: task.teacherFilter,
                  timeFilter: task.timeFilter,
                  targetsClass: task._targetsClass,
                  courseInfo: task._courseInfo,
                ),
            ],
          ),
      ],
      pipelineTemplate: _pipelineTemplate,
      strategy: _strategy,
      retryIntervalMs: _retryIntervalMs,
      scheduledOpenAt: scheduledOpenAt,
    );
  }

  /// Replaces the current configuration from a persisted [SavedQueueState].
  void restoreSnapshot(SavedQueueState snapshot, {required bool staged}) {
    if (locked) return;
    for (final stage in _stages) {
      for (final task in stage._tasks) {
        task.dispose();
      }
      stage.dispose();
    }
    _stages.clear();
    _targetStage = null;
    _tasksCache = null;

    final seen = <String>{};
    final sourceStages = staged ? snapshot.stages : [snapshot.stages.first];
    for (final (index, savedStage) in sourceStages.indexed) {
      final stage = GrabStage._(id: _nextStageId++)
        .._trigger = index == 0 ? StageTrigger.always : savedStage.trigger
        .._completionRule = savedStage.completionRule
        .._maxAttempts = savedStage.maxAttempts;
      for (final savedTask in savedStage.tasks) {
        final key =
            '${savedTask.keyword}\u0000${savedTask.teacherFilter ?? ''}\u0000${savedTask.timeFilter ?? ''}';
        if (!seen.add(key)) continue;
        final task = KeywordTask._(
          savedTask.keyword,
          savedTask.teacherFilter,
          savedTask.timeFilter,
        );
        task._targetsClass =
            savedTask.targetsClass ||
            savedTask.courseInfo?.jxbId == savedTask.keyword;
        if (savedTask.courseInfo != null) {
          task._setValidation(
            TaskValidationState.valid,
            '',
            savedTask.courseInfo,
          );
        }
        stage._tasks.add(task);
      }
      _stages.add(stage);
    }

    if (_stages.isEmpty) {
      _stages.add(GrabStage._(id: _nextStageId++));
    }
    if (staged && _stages.length == 1) {
      final extra = GrabStage._(id: _nextStageId++);
      if (snapshot.pipelineTemplate != null) {
        extra._applyTemplate(snapshot.pipelineTemplate!, first: false);
      }
      _stages.add(extra);
    }
    if (staged && _stages.first._tasks.isEmpty) {
      _targetStage = _stages.first;
    }

    _pipelineTemplate = snapshot.pipelineTemplate;
    _strategy = snapshot.strategy == GrabStrategy.sequential
        ? GrabStrategy.sequential
        : GrabStrategy.parallel;
    _retryIntervalMs = snapshot.retryIntervalMs.clamp(
      minRetryIntervalMs,
      maxRetryIntervalMs,
    );
    _restoreVersion++;
    notifyListeners();
  }

  /// Active stage receiving newly added tasks (defaults to the last stage).
  GrabStage get targetStage =>
      (_targetStage != null && _stages.contains(_targetStage))
      ? _targetStage!
      : _stages.last;

  void selectTargetStage(GrabStage? stage) {
    if (locked) return;
    final next = (stage != null && _stages.contains(stage)) ? stage : null;
    if (_targetStage == next) return;
    _targetStage = next;
    notifyListeners();
  }

  List<KeywordTask>? _tasksCache;
  List<KeywordTask> get tasks => _tasksCache ??= UnmodifiableListView(
    _stages.expand((s) => s._tasks).toList(growable: false),
  );

  final _progress = ValueNotifier<RunProgress>((
    finished: 0,
    succeeded: 0,
    total: 0,
  ));
  ValueListenable<RunProgress> get progress => _progress;
  final _totalRequests = ValueNotifier<int>(0);
  ValueListenable<int> get totalRequests => _totalRequests;
  DateTime? _scheduledStartAt;
  Timer? _scheduleTimer;
  DateTime? get scheduledStartAt => _scheduledStartAt;
  bool get waitingForSchedule => _scheduleTimer != null;
  Duration get remainingUntilStart {
    final remaining =
        _scheduledStartAt?.difference(DateTime.now()) ?? Duration.zero;
    return remaining.isNegative ? Duration.zero : remaining;
  }

  _Run? _run;

  bool get running => _run != null;
  bool get locked => running || waitingForSchedule;
  bool get cancelRequested => _run?.cancelled ?? false;
  Duration get elapsed => _run?.elapsed.elapsed ?? Duration.zero;

  /// Whether the user has configured multi-stage orchestration or custom
  /// per-stage rules (attempt caps or race-stop).
  bool get hasPipelineConfig =>
      _stages.length > 1 ||
      _stages.first.maxAttempts != null ||
      _stages.first.completionRule != StageCompletionRule.all;

  bool containsKeyword(
    String keyword, {
    String? teacherFilter,
    String? timeFilter,
  }) =>
      findTask(keyword, teacherFilter: teacherFilter, timeFilter: timeFilter) !=
      null;

  KeywordTask? findTask(
    String keyword, {
    String? teacherFilter,
    String? timeFilter,
  }) {
    final query = keyword.trim();
    final teacher = teacherFilter?.trim() ?? '';
    final time = timeFilter?.trim() ?? '';
    return tasks
        .where(
          (t) =>
              t.keyword == query &&
              (t.teacherFilter ?? '') == teacher &&
              (t.timeFilter ?? '') == time,
        )
        .firstOrNull;
  }

  GrabStage? stageOf(KeywordTask task) {
    for (final stage in _stages) {
      if (stage._tasks.contains(task)) return stage;
    }
    return null;
  }

  bool add(
    String keyword, {
    String? teacherFilter,
    String? timeFilter,
    GrabStage? stage,
    TaskCourseInfo? courseInfo,
  }) {
    final query = keyword.trim();
    if (locked || query.isEmpty) return false;
    final teacher = teacherFilter?.trim() ?? '';
    final time = timeFilter?.trim() ?? '';
    if (containsKeyword(query, teacherFilter: teacher, timeFilter: time)) {
      return false;
    }
    final target = (stage != null && _stages.contains(stage))
        ? stage
        : targetStage;
    final task = KeywordTask._(
      query,
      teacher.isEmpty ? null : teacher,
      time.isEmpty ? null : time,
    );
    if (courseInfo != null) {
      task._targetsClass = courseInfo.jxbId == query;
      task._setValidation(TaskValidationState.valid, '', courseInfo);
    }
    target._tasks.add(task);
    _tasksCache = null;
    _notifyConfigChanged();
    notifyListeners();
    return true;
  }

  /// Both quick entry and inline entry validate only the task they just added.
  bool addFromInput(
    String keyword, {
    required GrabStage stage,
    String? teacherFilter,
    String? timeFilter,
  }) {
    if (!_stages.contains(stage)) return false;
    final added = add(
      keyword,
      stage: stage,
      teacherFilter: teacherFilter,
      timeFilter: timeFilter,
    );
    if (!added) return false;
    if (_session.isLoggedIn && !_session.selectionNotOpen) {
      unawaited(validateTask(stage.tasks.last));
    }
    return true;
  }

  void hydrateFromCourse(Course course) {
    final ids = {course.kchId, ...course.jxb.map((j) => j.jxbId)};
    var updated = false;
    for (final task in tasks) {
      if (ids.contains(task.keyword)) {
        final before = task._courseInfo;
        final beforeTarget = task._targetsClass;
        task._applyCourse(course);
        if (task._courseInfo != before || task._targetsClass != beforeTarget) {
          updated = true;
        }
      }
    }
    if (updated) _notifyConfigChanged();
  }

  Future<void> validateTask(KeywordTask task) async {
    if (locked ||
        !tasks.contains(task) ||
        task.validationState == TaskValidationState.checking) {
      return;
    }
    final token = _session.sessionToken;
    task._setValidation(TaskValidationState.checking);
    bool pending() =>
        tasks.contains(task) &&
        task.validationState == TaskValidationState.checking;
    try {
      final course = await _session.fetchCourses(task.keyword);
      if (!pending()) return;
      if (!identical(token, _session.sessionToken)) {
        return task._setValidation(TaskValidationState.unknown);
      }
      final before = task._courseInfo;
      final beforeTarget = task._targetsClass;
      task._applyCourse(course);
      if (task._courseInfo != before || task._targetsClass != beforeTarget) {
        _notifyConfigChanged();
      }
      _session.markSelectionOpen();
    } on FError catch (e) {
      if (!identical(token, _session.sessionToken)) {
        if (pending()) task._setValidation(TaskValidationState.unknown);
        return;
      }
      if (e.kind == FErrorKind.loginFailed) {
        if (pending()) task._setValidation(TaskValidationState.unknown);
        _session.markExpired();
        return;
      }
      if (!pending()) return;
      switch (e.kind) {
        case FErrorKind.jxbNotFound:
          task._setValidation(TaskValidationState.notFound, '未找到该教学班');
        case FErrorKind.notyetStarted:
          _session.markSelectionNotOpen();
          task._setValidation(TaskValidationState.notOpen, '选课尚未开放');
        default:
          task._setValidation(TaskValidationState.unknown);
      }
    } catch (_) {
      if (pending()) task._setValidation(TaskValidationState.unknown);
    }
  }

  Future<void> validateAllTasks() async {
    final token = _session.sessionToken;
    for (final task in tasks) {
      if (locked || !identical(_session.sessionToken, token)) break;
      if (task.validationState == TaskValidationState.unknown ||
          task.validationState == TaskValidationState.notOpen) {
        await validateTask(task);
        if (_session.selectionNotOpen || _session.sessionExpired) break;
      }
    }
  }

  void enterStagedMode() {
    if (locked || _stages.length != 1) return;
    final firstEmpty = _stages.first.tasks.isEmpty;
    addStage();
    if (firstEmpty) selectTargetStage(_stages.first);
  }

  /// Update rules in place so drafts, course filters and stage membership survive.
  void applyTemplate(PipelineTemplate template) {
    if (locked) return;
    _pipelineTemplate = template;
    if (_stages.length == 1 && template.trigger != StageTrigger.always) {
      _stages.add(GrabStage._(id: _nextStageId++));
      _targetStage = _stages.first.tasks.isEmpty ? _stages.first : _stages.last;
    }
    for (final (index, stage) in _stages.indexed) {
      stage._applyTemplate(template, first: index == 0);
    }
    _notifyConfigChanged();
    notifyListeners();
  }

  void remove(KeywordTask task) {
    if (locked) return;
    for (final stage in _stages) {
      if (stage._tasks.remove(task)) {
        task.dispose();
        _tasksCache = null;
        _notifyConfigChanged();
        notifyListeners();
        return;
      }
    }
  }

  GrabStage addStage({
    StageTrigger? trigger,
    StageCompletionRule? completionRule,
    int? maxAttempts,
  }) {
    if (locked) return _stages.last;
    final stage = GrabStage._(id: _nextStageId++);
    final template = _pipelineTemplate;
    if (template != null) stage._applyTemplate(template, first: false);
    if (trigger != null) stage._trigger = trigger;
    if (completionRule != null) stage._completionRule = completionRule;
    if (maxAttempts != null && maxAttempts > 0) {
      stage._maxAttempts = maxAttempts;
    }
    if (trigger != null || completionRule != null || maxAttempts != null) {
      _pipelineTemplate = null;
    }
    _stages.add(stage);
    _targetStage = stage;
    _notifyConfigChanged();
    notifyListeners();
    return stage;
  }

  void removeStage(GrabStage stage) {
    if (locked || _stages.length <= 1 || !_stages.contains(stage)) return;
    _stages.remove(stage);
    if (_targetStage == stage) _targetStage = null;
    for (final task in stage._tasks) {
      task.dispose();
    }
    stage.dispose();
    _stages.first._trigger = StageTrigger.always;
    _tasksCache = null;
    _notifyConfigChanged();
    notifyListeners();
  }

  void updateStage(
    GrabStage stage, {
    StageTrigger? trigger,
    StageCompletionRule? completionRule,
    int? maxAttempts,
    bool clearMaxAttempts = false,
  }) {
    if (locked || !_stages.contains(stage)) return;
    var changed = false;
    if (trigger != null &&
        stage != _stages.first &&
        stage._trigger != trigger) {
      stage._trigger = trigger;
      changed = true;
    }
    if (completionRule != null && stage._completionRule != completionRule) {
      stage._completionRule = completionRule;
      changed = true;
    }
    if (clearMaxAttempts && stage._maxAttempts != null) {
      stage._maxAttempts = null;
      changed = true;
    } else if (maxAttempts != null &&
        maxAttempts > 0 &&
        stage._maxAttempts != maxAttempts) {
      stage._maxAttempts = maxAttempts;
      changed = true;
    }
    if (changed) {
      _pipelineTemplate = null;
      _notifyConfigChanged();
      notifyListeners();
    }
  }

  void reorderTaskInStage(GrabStage stage, int oldIndex, int newIndex) {
    if (locked ||
        !_stages.contains(stage) ||
        oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= stage.tasks.length ||
        newIndex < 0 ||
        newIndex >= stage.tasks.length) {
      return;
    }
    final moved = stage._tasks.removeAt(oldIndex);
    stage._tasks.insert(newIndex, moved);
    _tasksCache = null;
    _notifyConfigChanged();
    notifyListeners();
  }

  /// [insertIndex] is the task's final index after removing it from its source.
  void moveTaskToStage(
    KeywordTask task,
    GrabStage targetStage, {
    int? insertIndex,
  }) {
    if (locked || !_stages.contains(targetStage)) return;
    final source = stageOf(task);
    if (source == null) return;
    if (source == targetStage) {
      if (insertIndex != null) {
        reorderTaskInStage(
          source,
          source.tasks.indexOf(task),
          insertIndex.clamp(0, source.tasks.length - 1),
        );
      }
      return;
    }
    source._tasks.remove(task);
    final length = targetStage.tasks.length;
    targetStage._tasks.insert((insertIndex ?? length).clamp(0, length), task);
    _tasksCache = null;
    _notifyConfigChanged();
    notifyListeners();
  }

  void moveStage(int oldIndex, int newIndex) {
    if (locked ||
        oldIndex < 0 ||
        oldIndex >= _stages.length ||
        newIndex < 0 ||
        newIndex >= _stages.length ||
        oldIndex == newIndex) {
      return;
    }
    final previousFirst = _stages.first;
    final moved = _stages.removeAt(oldIndex);
    _stages.insert(newIndex, moved);
    previousFirst._trigger = _pipelineTemplate?.trigger ?? StageTrigger.always;
    _stages.first._trigger = StageTrigger.always;
    _tasksCache = null;
    _notifyConfigChanged();
    notifyListeners();
  }

  /// Collapses all tasks into a single parallel stage with default rules.
  void resetToSingleStage() {
    if (locked) return;
    final all = tasks.toList();
    final first = _stages.first;
    for (final extra in _stages.skip(1)) {
      extra._tasks.clear();
      extra.dispose();
    }
    _stages.removeRange(1, _stages.length);
    first._tasks
      ..clear()
      ..addAll(all);
    _pipelineTemplate = PipelineTemplate.byResult;
    first._applyTemplate(PipelineTemplate.byResult, first: true);
    _targetStage = null;
    _tasksCache = null;
    _notifyConfigChanged();
    notifyListeners();
  }

  void scheduleStart({
    required DateTime startAt,
    required GrabStrategy strategy,
    required int retryIntervalMs,
  }) {
    if (running || tasks.isEmpty) return;
    if (_session.sessionExpired) {
      _session.promptReLogin();
      return;
    }
    RangeError.checkValueInInterval(
      retryIntervalMs,
      minRetryIntervalMs,
      maxRetryIntervalMs,
      'retryIntervalMs',
    );
    cancelSchedule();
    final token = _session.sessionToken;
    void launch() {
      if (identical(_session.sessionToken, token) && !_session.sessionExpired) {
        unawaited(start(strategy: strategy, retryIntervalMs: retryIntervalMs));
      }
    }

    final delay = startAt.difference(DateTime.now());
    if (delay <= Duration.zero) return launch();
    _scheduledStartAt = startAt;
    _scheduleTimer = Timer(delay, () {
      _scheduleTimer = null;
      _scheduledStartAt = null;
      notifyListeners();
      launch();
    });
    notifyListeners();
  }

  void cancelSchedule() {
    if (!waitingForSchedule) return;
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    _scheduledStartAt = null;
    notifyListeners();
  }

  Future<void> start({
    required GrabStrategy strategy,
    required int retryIntervalMs,
    KeywordTask? only,
  }) async {
    final allTasks = tasks;
    if (locked || allTasks.isEmpty) return;
    if (_session.sessionExpired) {
      _session.promptReLogin();
      return;
    }
    if (only != null && (!allTasks.contains(only) || !only.canRetry)) return;
    RangeError.checkValueInInterval(
      retryIntervalMs,
      minRetryIntervalMs,
      maxRetryIntervalMs,
      'retryIntervalMs',
    );
    final targets = only == null ? allTasks : [only];
    final run = _run = _Run(_session.sessionToken, targets, retryIntervalMs);
    _totalRequests.value = 0;
    _progress.value = (finished: 0, succeeded: 0, total: targets.length);
    for (final task in targets) {
      task._attempts = 0;
      task._update(KeywordStatus.pending, '');
    }
    notifyListeners();
    try {
      if (only != null) {
        await _runTask(
          only,
          run,
          stage: strategy == GrabStrategy.pipeline ? stageOf(only) : null,
        );
      } else if (strategy == GrabStrategy.pipeline) {
        await _runPipeline(run);
      } else if (strategy == GrabStrategy.parallel) {
        await Future.wait(targets.map((task) => _runTask(task, run)));
      } else {
        for (final task in targets) {
          if (!_active(run)) break;
          await _runTask(task, run);
        }
      }
    } finally {
      run.cancel();
      for (final stage in _stages) {
        stage._setActive(false);
      }
      if (_run == run) {
        _run = null;
        for (final task in targets) {
          if (!task._settled) task._update(KeywordStatus.pending, '');
        }
        notifyListeners();
      }
      if (run.loginExpired &&
          identical(_session.sessionToken, run.sessionToken)) {
        _session.markExpired();
      }
    }
  }

  Future<void> _runPipeline(_Run run) async {
    GrabStage? previous;
    for (final stage in _stages) {
      if (!_active(run)) break;
      final skipReason = _skipReason(stage.trigger, previous);
      previous = null;
      if (stage.tasks.isEmpty) continue;
      if (skipReason != null) {
        for (final task in stage._tasks) {
          _finish(task, KeywordStatus.skipped, skipReason);
        }
        continue;
      }

      stage._setActive(true);
      final scope = _StageScope();
      var raceCancelled = false;
      try {
        await Future.wait(
          stage._tasks.map(
            (task) => _runTask(task, run, scope: scope, stage: stage),
          ),
        );
        raceCancelled = scope.cancelled;
      } finally {
        scope.cancel();
        stage._setActive(false);
      }

      if (!_active(run)) break;

      for (final task in stage._tasks) {
        if (!task._settled && raceCancelled) {
          _finish(task, KeywordStatus.skipped, '同阶段已选中课程或达到选课上限，已跳过');
        }
      }

      previous = stage;
    }
  }

  String? _skipReason(StageTrigger trigger, GrabStage? previous) {
    if (trigger == StageTrigger.always) return null;
    if (previous == null) return '上一阶段未执行，已跳过';
    final successes = previous.tasks.where((t) => t._goalMet).length;
    final any = successes > 0;
    final all = successes == previous.tasks.length;
    final multiAll =
        previous.tasks.length >= 2 &&
        previous.completionRule == StageCompletionRule.all;
    final goalMet = previous.completionRule == StageCompletionRule.anySuccess
        ? any
        : all;
    return switch (trigger) {
      StageTrigger.always => null,
      StageTrigger.onPreviousFailed =>
        goalMet
            ? (multiAll ? '上一阶段已全部抢到，已跳过' : '上一阶段已抢到或已达选课上限，已跳过')
            : null,
      StageTrigger.onPreviousSucceeded =>
        goalMet ? null : (multiAll ? '上一阶段未全部抢到，已跳过' : '上一阶段未抢到，已跳过'),
    };
  }

  void cancel() {
    final run = _run;
    if (run == null || run.cancelled) return;
    run.cancel();
    for (final task in run.tasks) {
      if (task.status == KeywordStatus.running) {
        task._update(KeywordStatus.running, '正在停止…');
      }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _run?.cancel();
    _run = null;
    for (final stage in _stages) {
      for (final task in stage._tasks) {
        task.dispose();
      }
      stage.dispose();
    }
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    _scheduledStartAt = null;
    _totalRequests.dispose();
    _stages.clear();
    _tasksCache = null;
    _progress.dispose();
    super.dispose();
  }

  bool _current(_Run run) =>
      _run == run && identical(_session.sessionToken, run.sessionToken);
  bool _active(_Run run, [_StageScope? scope]) =>
      _current(run) && !run.cancelled && !(scope?.cancelled ?? false);

  Future<void> _runTask(
    KeywordTask task,
    _Run run, {
    _StageScope? scope,
    GrabStage? stage,
  }) async {
    final maxAttempts = stage?.maxAttempts;
    _RetryReason? previous;
    var streak = 0;
    while (_active(run, scope)) {
      await run.waitForRateLimit(scope: scope);
      if (!_active(run, scope)) return;
      final reason = await _attempt(task, run, scope: scope, stage: stage);
      if (reason == null || !_active(run, scope)) return;
      if (maxAttempts != null && task.attempts >= maxAttempts) {
        _finish(task, KeywordStatus.giveUp, '已达上限（$maxAttempts 次），未抢到');
        return;
      }
      streak = previous == reason ? streak + 1 : 1;
      previous = reason;
      await run.delay(reason, streak, scope: scope);
    }
  }

  void _finish(KeywordTask task, KeywordStatus status, String note) {
    task._update(status, note);
    final counts = _progress.value;
    _progress.value = (
      finished: counts.finished + 1,
      succeeded: counts.succeeded + (status == KeywordStatus.success ? 1 : 0),
      total: counts.total,
    );
  }

  Future<_RetryReason?> _attempt(
    KeywordTask task,
    _Run run, {
    _StageScope? scope,
    GrabStage? stage,
  }) async {
    task._attempts++;
    task._update(KeywordStatus.running, '查询中…');
    final attempt = '第 ${task.attempts} 次';
    final keyword = task.keyword;
    Jxb? submitting;

    _RetryReason retry(_RetryReason reason, String message) {
      task._update(KeywordStatus.running, '$message（$attempt）');
      return reason;
    }

    try {
      _totalRequests.value++;
      final course = await _session.fetchCourses(keyword);
      if (!_active(run, scope)) return null;
      final beforeInfo = task._courseInfo;
      final beforeTarget = task._targetsClass;
      final matches = task._applyCourse(course);
      if (task._courseInfo != beforeInfo ||
          task._targetsClass != beforeTarget) {
        _notifyConfigChanged();
      }
      _session.markSelectionOpen();
      logStore.info(
        'Course fetched: keyword="$keyword", kchId=${course.kchId}, jxb_count=${course.jxb.length}',
      );
      if (matches.isEmpty) {
        if (!task.hasFilters || (task._targetsClass && course.jxb.isEmpty)) {
          return retry(_RetryReason.polling, '暂无教学班，重试中');
        }
        _finish(task, KeywordStatus.giveUp, '无匹配教学班');
        return null;
      }

      for (final jxb in matches) {
        if (!_active(run, scope)) return null;
        submitting = jxb;
        _totalRequests.value++;
        final response = await _session.selectCourse(
          course: course,
          courseDoId: jxb.doId,
        );
        if (!_current(run)) return null;
        logStore.info(
          'SelectCourseResponse: keyword="$keyword", jxbId=${jxb.jxbId}, flag=${response.flag}, msg=${response.msg}',
        );
        // A submitted choice may have succeeded even after stop or race cancel.
        final outcome = classifyResponse(response);
        switch (outcome) {
          case GrabOutcome.success:
          case GrabOutcome.quotaReached:
            if (outcome == GrabOutcome.quotaReached) {
              _finish(
                task,
                stage == null
                    ? KeywordStatus.giveUp
                    : KeywordStatus.quotaReached,
                response.msg ?? '已达选课门次上限',
              );
            } else {
              _finish(task, KeywordStatus.success, '${jxb.jsxx}：选课成功');
            }
            if (stage?.completionRule == StageCompletionRule.anySuccess) {
              scope?.cancel();
            }
            return null;
          case GrabOutcome.alreadySelected:
            if (task.hasFilters) {
              _finish(task, KeywordStatus.giveUp, '该课程已有选班，无法确认是否符合要求');
            } else {
              // Flat queues accept an existing selection. A branch requires
              // confirmation of this submission.
              _finish(
                task,
                stage == null ? KeywordStatus.success : KeywordStatus.giveUp,
                response.msg!,
              );
            }
            return null;
          case GrabOutcome.networkError:
            if (!_active(run, scope)) return null;
            return retry(_RetryReason.networkError, '网络异常，稍后重试');
          case GrabOutcome.notOpen:
            _session.markSelectionNotOpen();
            if (!_active(run, scope)) return null;
            return retry(_RetryReason.polling, '选课未开放，重试中');
          case GrabOutcome.rateLimited:
            if (!_active(run, scope)) return null;
            return retry(_RetryReason.rateLimited, '请求限流，稍后重试');
          case GrabOutcome.rejected:
            if (!_active(run, scope)) return null;
            if (stage != null) {
              final message = response.msg?.trim();
              _finish(
                task,
                KeywordStatus.failed,
                message == null || message.isEmpty ? '选课未成功' : message,
              );
              return null;
            }
            break;
        }
      }
      if (!_active(run, scope)) return null;
      return retry(_RetryReason.polling, '已尝试 ${matches.length} 个班，重试中');
    } on FError catch (e) {
      if (!_current(run)) return null;
      final disposition = classifyGrabError(e.kind);
      if (disposition != GrabErrorDisposition.loginExpired) {
        if (!_active(run, scope)) return null;
        logStore.error(
          'Auto-grab error: keyword="$keyword", jxbId=${submitting?.jxbId}, ${e.error}',
        );
      }
      switch (disposition) {
        case GrabErrorDisposition.loginExpired:
          if (!run.loginExpired) {
            logStore.error('${_session.expiredMessage}，等待请求结束后停止抢课…');
            run.loginExpired = true;
            cancel();
          }
          return null;
        case GrabErrorDisposition.notOpen:
          _session.markSelectionNotOpen();
          return retry(_RetryReason.polling, '选课未开放，重试中');
        case GrabErrorDisposition.networkError:
          return retry(_RetryReason.networkError, '网络异常，稍后重试');
        case GrabErrorDisposition.noMatch:
          task._setValidation(TaskValidationState.notFound, '未找到该教学班');
          _finish(task, KeywordStatus.giveUp, '未找到该课程或教学班');
          return null;
        case GrabErrorDisposition.fatal:
          _finish(task, KeywordStatus.failed, '请求失败：${e.error}');
          return null;
      }
    } catch (e) {
      if (!_active(run, scope)) return null;
      logStore.error('Exception during grab: keyword="$keyword", error=$e');
      return retry(_RetryReason.networkError, '请求异常，稍后重试');
    }
  }
}
