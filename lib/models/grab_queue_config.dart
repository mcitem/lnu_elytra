import 'package:flutter/foundation.dart';

/// Processing strategy for the keyword list.
///
/// - [parallel]: runs all tasks concurrently.
/// - [sequential]: runs all tasks one by one.
/// - [pipeline]: runs stages sequentially, with tasks inside each stage
///   executing concurrently according to stage rules and branch triggers.
enum GrabStrategy { parallel, sequential, pipeline }

/// When a stage (after the first) should run based on whether the previous
/// stage met its goal ([StageCompletionRule]).
enum StageTrigger {
  /// Always run once the preceding stage finishes.
  always,

  /// Fallback branch: run only if the preceding stage did not meet its goal.
  onPreviousFailed,

  /// Dependency branch: run only if the preceding stage met its goal.
  onPreviousSucceeded,
}

/// Completion rule for a stage containing multiple tasks.
enum StageCompletionRule {
  /// Wait for every task in the stage to settle.
  all,

  /// Race mode: cancel remaining tasks in the stage as soon as any task succeeds.
  anySuccess,
}

/// A reusable set of rules for each stage and the links between them.
enum PipelineTemplate {
  byResult(),
  fallback(
    trigger: StageTrigger.onPreviousFailed,
    completionRule: StageCompletionRule.anySuccess,
  ),
  dependent(
    trigger: StageTrigger.onPreviousSucceeded,
    completionRule: StageCompletionRule.all,
  );

  const PipelineTemplate({
    this.trigger = StageTrigger.always,
    this.completionRule = StageCompletionRule.all,
  });

  final StageTrigger trigger;
  final StageCompletionRule completionRule;
}

const minRetryIntervalMs = 100;
const maxRetryIntervalMs = 30000;

@immutable
class TaskCourseInfo {
  const TaskCourseInfo({
    this.courseName,
    this.courseId,
    this.jxbId,
    this.teacher,
    this.schedule,
    this.matchedClassCount,
  });

  final String? courseName;
  final String? courseId;
  final String? jxbId;
  final String? teacher;
  final String? schedule;
  final int? matchedClassCount;

  Map<String, dynamic> toJson() => {
    if (courseName != null) 'courseName': courseName,
    if (courseId != null) 'courseId': courseId,
    if (jxbId != null) 'jxbId': jxbId,
    if (teacher != null) 'teacher': teacher,
    if (schedule != null) 'schedule': schedule,
    if (matchedClassCount != null) 'matchedClassCount': matchedClassCount,
  };

  static TaskCourseInfo? tryFromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final courseName = _optionalString(raw['courseName']);
    final courseId = _optionalString(raw['courseId']);
    final jxbId = _optionalString(raw['jxbId']);
    final teacher = _optionalString(raw['teacher']);
    final schedule = _optionalString(raw['schedule']);
    final count = raw['matchedClassCount'];
    final matchedClassCount = count is int && count >= 0 ? count : null;
    if (courseName == null &&
        courseId == null &&
        jxbId == null &&
        teacher == null &&
        schedule == null &&
        matchedClassCount == null) {
      return null;
    }
    return TaskCourseInfo(
      courseName: courseName,
      courseId: courseId,
      jxbId: jxbId,
      teacher: teacher,
      schedule: schedule,
      matchedClassCount: matchedClassCount,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TaskCourseInfo &&
      courseName == other.courseName &&
      courseId == other.courseId &&
      jxbId == other.jxbId &&
      teacher == other.teacher &&
      schedule == other.schedule &&
      matchedClassCount == other.matchedClassCount;

  @override
  int get hashCode => Object.hash(
    courseName,
    courseId,
    jxbId,
    teacher,
    schedule,
    matchedClassCount,
  );
}

@immutable
class SavedTaskEntry {
  const SavedTaskEntry({
    required this.keyword,
    this.teacherFilter,
    this.timeFilter,
    this.targetsClass = false,
    this.courseInfo,
  });

  final String keyword;
  final String? teacherFilter;
  final String? timeFilter;
  final bool targetsClass;
  final TaskCourseInfo? courseInfo;

  Map<String, dynamic> toJson() => {
    'keyword': keyword,
    if (teacherFilter != null) 'teacherFilter': teacherFilter,
    if (timeFilter != null) 'timeFilter': timeFilter,
    if (targetsClass) 'targetsClass': true,
    if (courseInfo != null) 'courseInfo': courseInfo!.toJson(),
  };

  static SavedTaskEntry? tryFromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final keyword = _optionalString(raw['keyword'])?.trim();
    if (keyword == null || keyword.isEmpty) return null;
    final teacher = _optionalString(raw['teacherFilter'])?.trim();
    final time = _optionalString(raw['timeFilter'])?.trim();
    final targetsClass = raw['targetsClass'] == true;
    final courseInfo = TaskCourseInfo.tryFromJson(raw['courseInfo']);
    return SavedTaskEntry(
      keyword: keyword,
      teacherFilter: teacher == null || teacher.isEmpty ? null : teacher,
      timeFilter: time == null || time.isEmpty ? null : time,
      targetsClass: targetsClass,
      courseInfo: courseInfo,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SavedTaskEntry &&
      keyword == other.keyword &&
      teacherFilter == other.teacherFilter &&
      timeFilter == other.timeFilter &&
      targetsClass == other.targetsClass &&
      courseInfo == other.courseInfo;

  @override
  int get hashCode =>
      Object.hash(keyword, teacherFilter, timeFilter, targetsClass, courseInfo);
}

@immutable
class SavedStageEntry {
  SavedStageEntry({
    this.trigger = StageTrigger.always,
    this.completionRule = StageCompletionRule.all,
    this.maxAttempts,
    List<SavedTaskEntry> tasks = const [],
  }) : tasks = List.unmodifiable(tasks);

  final StageTrigger trigger;
  final StageCompletionRule completionRule;
  final int? maxAttempts;
  final List<SavedTaskEntry> tasks;

  Map<String, dynamic> toJson() => {
    'trigger': trigger.name,
    'completionRule': completionRule.name,
    if (maxAttempts != null) 'maxAttempts': maxAttempts,
    'tasks': [for (final task in tasks) task.toJson()],
  };

  static SavedStageEntry? tryFromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final trigger =
        _enumByName(StageTrigger.values, raw['trigger']) ?? StageTrigger.always;
    final completionRule =
        _enumByName(StageCompletionRule.values, raw['completionRule']) ??
        StageCompletionRule.all;
    final maxRaw = raw['maxAttempts'];
    final maxAttempts = maxRaw is int && maxRaw > 0 ? maxRaw : null;
    final tasksRaw = raw['tasks'];
    final tasks = <SavedTaskEntry>[];
    if (tasksRaw is List) {
      for (final item in tasksRaw) {
        final parsed = SavedTaskEntry.tryFromJson(item);
        if (parsed != null) tasks.add(parsed);
      }
    }
    return SavedStageEntry(
      trigger: trigger,
      completionRule: completionRule,
      maxAttempts: maxAttempts,
      tasks: tasks,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SavedStageEntry &&
      trigger == other.trigger &&
      completionRule == other.completionRule &&
      maxAttempts == other.maxAttempts &&
      listEquals(tasks, other.tasks);

  @override
  int get hashCode => Object.hash(
    trigger,
    completionRule,
    maxAttempts,
    Object.hashAll(tasks),
  );
}

@immutable
class SavedQueueState {
  SavedQueueState({
    required List<SavedStageEntry> stages,
    this.pipelineTemplate,
    this.strategy = GrabStrategy.parallel,
    this.retryIntervalMs = minRetryIntervalMs,
    this.scheduledOpenAt,
  }) : stages = List.unmodifiable(stages);

  final List<SavedStageEntry> stages;
  final PipelineTemplate? pipelineTemplate;
  final GrabStrategy strategy;
  final int retryIntervalMs;
  final DateTime? scheduledOpenAt;

  Map<String, dynamic> toJson() => {
    'stages': [for (final stage in stages) stage.toJson()],
    if (pipelineTemplate != null) 'pipelineTemplate': pipelineTemplate!.name,
    'strategy': strategy.name,
    'retryIntervalMs': retryIntervalMs,
    if (scheduledOpenAt != null)
      'scheduledOpenAt': scheduledOpenAt!.toIso8601String(),
  };

  static SavedQueueState? tryFromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final stagesRaw = raw['stages'];
    if (stagesRaw is! List) return null;
    final stages = <SavedStageEntry>[];
    for (final item in stagesRaw) {
      final parsed = SavedStageEntry.tryFromJson(item);
      if (parsed != null) stages.add(parsed);
    }
    if (stages.isEmpty) return null;
    final template = _enumByName(
      PipelineTemplate.values,
      raw['pipelineTemplate'],
    );
    final strategy =
        _enumByName(GrabStrategy.values, raw['strategy']) ??
        GrabStrategy.parallel;
    final intervalRaw = raw['retryIntervalMs'];
    final retryIntervalMs =
        intervalRaw is int &&
            intervalRaw >= minRetryIntervalMs &&
            intervalRaw <= maxRetryIntervalMs
        ? intervalRaw
        : minRetryIntervalMs;
    final scheduledRaw = _optionalString(raw['scheduledOpenAt']);
    final scheduledOpenAt = scheduledRaw == null
        ? null
        : DateTime.tryParse(scheduledRaw);
    return SavedQueueState(
      stages: stages,
      pipelineTemplate: template,
      strategy: strategy,
      retryIntervalMs: retryIntervalMs,
      scheduledOpenAt: scheduledOpenAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SavedQueueState &&
      listEquals(stages, other.stages) &&
      pipelineTemplate == other.pipelineTemplate &&
      strategy == other.strategy &&
      retryIntervalMs == other.retryIntervalMs &&
      scheduledOpenAt == other.scheduledOpenAt;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(stages),
    pipelineTemplate,
    strategy,
    retryIntervalMs,
    scheduledOpenAt,
  );
}

String? _optionalString(Object? value) => value is String ? value : null;

T? _enumByName<T extends Enum>(List<T> values, Object? raw) {
  if (raw is! String) return null;
  for (final value in values) {
    if (value.name == raw) return value;
  }
  return null;
}
