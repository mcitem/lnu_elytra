import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lnu_elytra/services/selection_settings.dart';
import 'package:lnu_elytra/services/session.dart';
import 'package:lnu_elytra/src/rust/third_party/lnu_elytra.dart';
import 'package:lnu_elytra/src/rust/third_party/lnu_elytra/flutter.dart';
import 'package:lnu_elytra/views/home/auto_grab/auto_grab_controller.dart';

const _course = Course(
  xkkzId: 'id',
  kchId: '77101504',
  kcmc: '课程',
  cxbj: '0',
  xxkbj: '0',
  jxb: [
    Jxb(jxbId: '01', doId: 'first', jsxx: '张老师', sksj: '星期一第1节'),
    Jxb(jxbId: '02', doId: 'second', jsxx: '李老师', sksj: '星期四第2节'),
  ],
);
const _success = SelectCourseResponse(flag: '1');

class _Client extends Fake implements FClient {}

class _Session extends AppSession {
  _Session() : super(SelectionSettings());

  final queries = <String>[];
  final submissions = <String>[];
  FutureOr<Course> Function(String) fetch = (_) => _course;
  FutureOr<SelectCourseResponse> Function() submit = () => _success;
  int expirations = 0;

  @override
  Future<Course> fetchCourses(String q) async {
    queries.add(q);
    return fetch(q);
  }

  @override
  Future<SelectCourseResponse> selectCourse({
    required Course course,
    required String courseDoId,
    bool retryAfterRelogin = true,
  }) async {
    submissions.add(courseDoId);
    return submit();
  }

  @override
  void markExpired({
    String? message,
    bool autoReloginFailed = false,
    bool forcePrompt = false,
  }) => expirations++;
}

void main() {
  late _Session api;
  late AutoGrabController controller;

  setUp(() {
    api = _Session();
    controller = AutoGrabController(api);
  });

  tearDown(() {
    controller.dispose();
    api.dispose();
  });

  Future<void> run({
    int interval = 100,
    KeywordTask? only,
    GrabStrategy strategy = GrabStrategy.sequential,
  }) => controller.start(
    strategy: strategy,
    retryIntervalMs: interval,
    only: only,
  );

  test(
    'validation distinguishes a valid class, missing class and unopened selection',
    () async {
      controller.add('02');
      final task = controller.findTask(' 02 ')!;
      expect(api.queries, isEmpty);
      await controller.validateTask(task);
      expect(task.validationState, TaskValidationState.valid);
      expect(task.courseInfo?.teacher, '李老师');
      expect(task.courseInfo?.schedule, '星期四第2节');
      api.fetch = (_) =>
          throw const FError(kind: FErrorKind.jxbNotFound, error: 'missing');
      await controller.validateTask(task);
      expect(task.isInvalid, isTrue);
      expect(task.validationNote, '未找到该教学班');
      api.fetch = (_) =>
          throw const FError(kind: FErrorKind.notyetStarted, error: 'closed');
      await controller.validateTask(task);
      expect(task.validationState, TaskValidationState.notOpen);
      expect(api.selectionNotOpen, isTrue);
      expect(controller.totalRequests.value, 0);
    },
  );

  test(
    'batch validation stops when closed and resumes without querying valid tasks',
    () async {
      controller.add('A', courseInfo: const TaskCourseInfo(courseName: '课程'));
      controller.add('B');
      controller.add('C');
      api.fetch = (_) =>
          throw const FError(kind: FErrorKind.notyetStarted, error: 'closed');
      await controller.validateAllTasks();
      expect(api.queries, ['B']);
      api.fetch = (_) => _course;
      await controller.validateAllTasks();
      expect(api.queries, ['B', 'B', 'C']);
      expect(api.selectionNotOpen, isFalse);
    },
  );

  test('hydrate from search respects filters and ignores unrelated tasks', () {
    controller.add('01');
    controller.add(_course.kchId, teacherFilter: '李');
    controller.add(_course.kchId, teacherFilter: '王');
    controller.add('other');
    controller.hydrateFromCourse(_course);
    expect(controller.tasks.first.courseInfo?.teacher, '张老师');
    expect(controller.tasks[1].courseInfo?.jxbId, '02');
    expect(controller.tasks[1].courseInfo?.matchedClassCount, 1);
    expect(controller.tasks[2].validationNote, '无匹配教学班');
    expect(controller.tasks.last.courseInfo, isNull);
    var changes = 0;
    controller.tasks.first.addListener(() => changes++);
    controller.hydrateFromCourse(_course);
    expect(changes, 0);
  });

  test('指定教学班时预览与提交都只匹配该班，课程号仍可匹配多个班', () async {
    controller.add('02');
    controller.add(_course.kchId);
    controller.hydrateFromCourse(_course);
    final [exact, general] = controller.tasks;
    expect(exact.courseInfo?.matchedClassCount, 1);
    expect(general.courseInfo?.matchedClassCount, 2);
    await run();
    expect(api.submissions, ['second', 'first']);
  });

  test('指定教学班与筛选条件冲突或收藏班号已失效时不提交其他班', () async {
    controller.add('02', teacherFilter: '张');
    controller.add('03', courseInfo: const TaskCourseInfo(jxbId: '03'));
    await run();
    expect(api.submissions, isEmpty);
    for (final task in controller.tasks) {
      expect(task.isInvalid, isTrue);
      expect(task.status, KeywordStatus.giveUp);
    }
  });

  test('已确认的班号在后续查询中消失时不能改选同课其他班', () async {
    controller.add('02');
    await controller.validateTask(controller.tasks.single);
    api.fetch = (_) => Course(
      xkkzId: _course.xkkzId,
      kchId: _course.kchId,
      kcmc: _course.kcmc,
      cxbj: _course.cxbj,
      xxkbj: _course.xxkbj,
      jxb: [_course.jxb.first],
    );
    await run();
    expect(api.submissions, isEmpty);
    expect(controller.tasks.single.status, KeywordStatus.giveUp);
  });

  test('指定班号时不能将已有教学班的提示计为该班成功', () async {
    api.submit = () => const SelectCourseResponse(flag: '0', msg: '只能选一个教学班');
    controller.add('02');
    await run();
    expect(controller.tasks.single.status, KeywordStatus.giveUp);
    expect(controller.progress.value.succeeded, 0);
  });

  test('staged target, task order, cached list and clamped insertions', () {
    controller.enterStagedMode();
    final [first, last] = controller.stages;
    expect(controller.targetStage, first);
    controller.add('A');
    controller.add('B');
    controller.add('C', stage: last);
    final [a, b, c] = controller.tasks;
    controller.reorderTaskInStage(first, 0, 1);
    expect(controller.tasks, [b, a, c]);
    controller.moveTaskToStage(a, last, insertIndex: 0);
    expect(last.tasks, [a, c]);
    controller.moveTaskToStage(a, last, insertIndex: 99);
    expect(controller.tasks, [b, c, a]);
    controller.moveTaskToStage(b, last, insertIndex: -1);
    expect(last.tasks, [b, c, a]);
    controller.resetToSingleStage();
    controller.enterStagedMode();
    expect(controller.targetStage, controller.stages.last);
  });

  test(
    'live request count includes each fetch and submission, resets per run',
    () async {
      controller.add('A');
      final counts = <int>[];
      controller.totalRequests.addListener(
        () => counts.add(controller.totalRequests.value),
      );
      api.submit = () => api.submissions.length == 1
          ? const SelectCourseResponse(flag: '0', msg: '已满')
          : _success;
      await run();
      await run();
      expect(counts, [1, 2, 3, 0, 1, 2]);
    },
  );

  testWidgets('schedule cancellation, delayed and immediate starts', (
    tester,
  ) async {
    controller.add('A');
    void schedule(int seconds) => controller.scheduleStart(
      startAt: DateTime.now().add(Duration(seconds: seconds)),
      strategy: GrabStrategy.parallel,
      retryIntervalMs: 100,
    );
    schedule(5);
    expect(controller.waitingForSchedule, isTrue);
    expect(controller.remainingUntilStart, greaterThan(Duration.zero));
    controller.cancelSchedule();
    await tester.pump(const Duration(seconds: 6));
    expect(api.queries, isEmpty);
    schedule(5);
    await tester.pump(const Duration(seconds: 4));
    expect(api.queries, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    expect(controller.waitingForSchedule, isFalse);
    expect(controller.scheduledStartAt, isNull);
    expect(api.queries, ['A']);
    schedule(-1);
    await tester.pump();
    expect(api.queries, ['A', 'A']);
  });

  testWidgets('等待定时期间禁止修改任务和编排，取消后恢复编辑', (tester) async {
    controller.add('A');
    controller.add('B');
    final next = controller.addStage();
    final first = controller.stages.first;
    final [a, b] = controller.tasks;
    controller.scheduleStart(
      startAt: DateTime.now().add(const Duration(hours: 1)),
      strategy: GrabStrategy.pipeline,
      retryIntervalMs: 100,
    );
    controller.remove(a);
    controller.add('C');
    controller.moveTaskToStage(b, next);
    controller.updateStage(first, maxAttempts: 1);
    controller.applyTemplate(PipelineTemplate.fallback);
    expect(controller.pipelineTemplate, PipelineTemplate.byResult);
    controller.moveStage(0, 1);
    controller.resetToSingleStage();
    controller.addStage();
    expect(controller.stages, [first, next]);
    expect(first.tasks, [a, b]);
    expect(first.maxAttempts, isNull);
    expect(next.tasks, isEmpty);
    controller.cancelSchedule();
    controller.remove(a);
    expect(controller.tasks, [b]);
  });

  test('间隔超出范围时不发请求，两个边界均可启动', () async {
    controller.add('A');
    for (final interval in [99, 30001]) {
      await expectLater(
        () => run(interval: interval),
        throwsA(isA<RangeError>()),
      );
      expect(controller.running, isFalse);
    }
    expect(api.queries, isEmpty);
    await run(interval: 30000);
    expect(api.queries, ['A']);
    controller.add('B');
    await run();
    expect(api.queries.last, 'B');
  });

  test('同一课程可按不同条件添加，教师和时间必须同时匹配', () async {
    controller.add('A', teacherFilter: '张', timeFilter: '星期四');
    expect(controller.add('A', teacherFilter: '张', timeFilter: '星期四'), isFalse);
    expect(controller.add('A', teacherFilter: '李', timeFilter: '星期四'), isTrue);
    await run();
    expect(api.submissions, ['second']);
    expect(controller.tasks.first.status, KeywordStatus.giveUp);
    expect(controller.tasks.last.status, KeywordStatus.success);
  });

  test('已有教学班时不能把未确认的筛选条件算作成功', () async {
    api.submit = () => const SelectCourseResponse(flag: '0', msg: '只能选一个教学班');
    controller.add('A');
    controller.add('B', teacherFilter: '李');
    await run();
    expect(controller.tasks.first.status, KeywordStatus.success);
    expect(controller.tasks.last.status, KeywordStatus.giveUp);
  });

  test('失败和放弃任务可单独重试，其他任务保留结果且不通知', () async {
    controller.add('A');
    controller.add('B');
    controller.add('C', teacherFilter: '李');
    api.fetch = (q) {
      if (q == 'B') throw const FError(kind: FErrorKind.missing, error: '缺少参数');
      return _course;
    };
    api.submit = () => api.submissions.last == 'first'
        ? _success
        : const SelectCourseResponse(flag: '0', msg: '超过通识选修课上限');
    await run();
    final [a, b, c] = controller.tasks;
    expect(b.status, KeywordStatus.failed);
    expect(c.status, KeywordStatus.giveUp);
    var changesA = 0;
    var changesB = 0;
    a.addListener(() => changesA++);
    b.addListener(() => changesB++);
    api.fetch = (_) => _course;
    api.submit = () => _success;
    await run(only: b);
    expect(changesB, greaterThan(0));
    expect(c.status, KeywordStatus.giveUp);
    await run(only: c);
    expect(api.queries, ['A', 'B', 'C', 'B', 'C']);
    expect(api.submissions.last, 'second');
    expect(changesA, 0);
    for (final task in controller.tasks) {
      expect(task.status, KeywordStatus.success);
      expect(task.attempts, 1);
    }
  });

  testWidgets('顺序执行时取消等待中的提交，保留返回的成功且不再查下一门', (tester) async {
    final pending = Completer<SelectCourseResponse>();
    api.submit = () => pending.future;
    controller.add('A');
    controller.add('B');
    final done = run();
    await tester.pump();
    expect(api.submissions, ['first']);
    controller.cancel();
    await tester.pump();
    expect(controller.running, isTrue);
    expect(controller.cancelRequested, isTrue);
    pending.complete(_success);
    await done;
    expect(api.queries, ['A']);
    expect(controller.tasks.first.status, KeywordStatus.success);
    expect(controller.tasks.last.status, KeywordStatus.pending);
    expect(controller.running, isFalse);
  });

  testWidgets('并行查询发现登录过期，等待已发请求结束后只触发一次过期提示', (tester) async {
    final pending = Completer<Course>();
    api.fetch = (q) {
      if (q == 'B') {
        throw const FError(kind: FErrorKind.loginFailed, error: '过期');
      }
      return pending.future;
    };
    controller.add('A');
    controller.add('B');
    final done = run(strategy: GrabStrategy.parallel);
    await tester.pump();
    expect(api.queries, ['A', 'B']);
    expect(api.expirations, 0);
    pending.complete(_course);
    await done;
    expect(api.submissions, isEmpty);
    expect(api.expirations, 1);
  });

  testWidgets('网络退避后恢复普通轮询，取消立即结束等待', (tester) async {
    controller.add('A');
    api.fetch = (_) {
      if (api.queries.length == 1) {
        throw const FError(kind: FErrorKind.reqwest, error: '断网');
      }
      throw const FError(kind: FErrorKind.notyetStarted, error: '未开放');
    };
    final done = run(interval: 250);
    await tester.pump();
    expect(controller.tasks.single.status, KeywordStatus.running);
    await tester.pump(const Duration(milliseconds: 999));
    expect(api.queries, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(api.queries, hasLength(2));
    await tester.pump(const Duration(milliseconds: 249));
    expect(api.queries, hasLength(2));
    await tester.pump(const Duration(milliseconds: 1));
    expect(api.queries, hasLength(3));
    controller.cancel();
    await tester.pump();
    expect(controller.running, isFalse);
    await done;
    await tester.pump(const Duration(seconds: 1));
    expect(api.queries, hasLength(3));
  });

  testWidgets('并行任务共享限流等待，退避时不会刷新全表或重复启动', (tester) async {
    controller.add('A');
    controller.add('B');
    var pageUpdates = 0;
    controller.addListener(() => pageUpdates++);
    api.fetch = (q) {
      if (q == 'B') {
        throw const FError(kind: FErrorKind.notyetStarted, error: '未开放');
      }
      return _course;
    };
    api.submit = () => const SelectCourseResponse(flag: '0', msg: '操作频繁');
    final done = run(strategy: GrabStrategy.parallel);
    await tester.pump();
    await run();
    await tester.pump(const Duration(milliseconds: 499));
    expect(api.queries, ['A', 'B']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(api.queries, hasLength(4));
    await tester.pump(const Duration(milliseconds: 999));
    expect(api.queries, hasLength(4));
    expect(pageUpdates, 1);
    controller.cancel();
    await done;
    expect(controller.running, isFalse);
  });

  testWidgets('旧账号的过期响应不影响新账号', (tester) async {
    controller.add('A');
    final pending = Completer<Course>();
    api.fetch = (_) => pending.future;
    final done = run();
    await tester.pump();
    api.attachClient('other', _Client());
    pending.completeError(
      const FError(kind: FErrorKind.loginFailed, error: '过期'),
    );
    await done;
    expect(api.expirations, 0);
    expect(api.submissions, isEmpty);
    expect(controller.running, isFalse);
  });

  test('切换编排模板保留任务、筛选和分组，新增和移动阶段沿用模板', () {
    controller.enterStagedMode();
    final [a, b] = controller.stages;
    controller.add('A', stage: a, teacherFilter: '张');
    controller.add('B', stage: b, timeFilter: '星期四');
    final original = controller.tasks.toList();
    expect(controller.pipelineTemplate, PipelineTemplate.byResult);
    controller.applyTemplate(PipelineTemplate.fallback);
    expect(controller.targetStage, a);
    final c = controller.addStage();
    controller.moveStage(2, 0);
    expect(controller.stages, [c, a, b]);
    expect(c.trigger, StageTrigger.always);
    expect(a.trigger, StageTrigger.onPreviousFailed);
    for (final stage in controller.stages) {
      expect(stage.maxAttempts, isNull);
      expect(stage.completionRule, StageCompletionRule.anySuccess);
    }
    controller.applyTemplate(PipelineTemplate.dependent);
    expect(c.trigger, StageTrigger.always);
    expect(a.trigger, StageTrigger.onPreviousSucceeded);
    expect(b.trigger, StageTrigger.onPreviousSucceeded);
    for (final stage in controller.stages) {
      expect(stage.completionRule, StageCompletionRule.all);
    }
    controller.applyTemplate(PipelineTemplate.byResult);
    for (final stage in controller.stages) {
      expect(stage.maxAttempts, isNull);
      expect(stage.trigger, StageTrigger.always);
      expect(stage.completionRule, StageCompletionRule.all);
    }
    expect(a.tasks.single, original.first);
    expect(b.tasks.single, original.last);
    expect(a.tasks.single.teacherFilter, '张');
    expect(b.tasks.single.timeFilter, '星期四');
    controller.updateStage(c, maxAttempts: 5);
    expect(controller.pipelineTemplate, isNull);
    controller.resetToSingleStage();
    expect(controller.pipelineTemplate, PipelineTemplate.byResult);
    expect(controller.hasPipelineConfig, isFalse);
  });

  testWidgets('编排模式：未开放和限流先等待，SDK 成功标记触发下一阶段', (tester) async {
    controller.add('01');
    final next = controller.addStage(
      trigger: StageTrigger.onPreviousSucceeded,
    );
    controller.add('02', stage: next);
    api.submit = () => switch (api.submissions.length) {
      1 => const SelectCourseResponse(flag: '3', msg: '当前未开放'),
      2 => const SelectCourseResponse(flag: '0', msg: '频率过高'),
      3 => const SelectCourseResponse(flag: '6'),
      _ => const SelectCourseResponse(flag: '3'),
    };
    final done = run(strategy: GrabStrategy.pipeline);
    await tester.pump();
    expect(api.queries, ['01']);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 499));
    expect(api.queries, ['01', '01']);
    await tester.pump(const Duration(milliseconds: 1));
    await done;
    expect(api.queries, ['01', '01', '01', '02']);
    expect(controller.progress.value, (finished: 2, succeeded: 2, total: 2));
  });

  test('编排模式：满员直接结束当前课程并转备选，成功则跳过备选', () async {
    controller.add('A');
    controller.applyTemplate(PipelineTemplate.fallback);
    final backup = controller.stages.last;
    controller.add('B', stage: backup);
    api.submit = () => api.queries.last == 'A'
        ? const SelectCourseResponse(flag: '0', msg: '名额已满')
        : _success;
    await run(strategy: GrabStrategy.pipeline);
    expect(api.queries, ['A', 'B']);
    expect(api.submissions, ['first', 'first']);
    expect(controller.tasks.first.note, '名额已满');
    expect(controller.tasks.first.status, KeywordStatus.failed);
    api.queries.clear();
    api.submit = () => _success;
    await run(strategy: GrabStrategy.pipeline);
    expect(api.queries, ['A']);
    expect(controller.tasks.first.status, KeywordStatus.success);
    expect(backup.tasks.single.status, KeywordStatus.skipped);
  });

  test('编排模式：已有选班提示不能触发成功分支，跳过的阶段不触发备选', () async {
    controller.add('A');
    final next = controller.addStage(
      trigger: StageTrigger.onPreviousSucceeded,
    );
    controller.add('B', stage: next);
    final backup = controller.addStage(
      trigger: StageTrigger.onPreviousFailed,
    );
    controller.add('C', stage: backup);
    api.submit = () => const SelectCourseResponse(flag: '0', msg: '只能选一个教学班');
    await run(strategy: GrabStrategy.pipeline);
    expect(api.queries, ['A']);
    expect(controller.progress.value, (finished: 3, succeeded: 0, total: 3));
    expect(backup.tasks.single.status, KeywordStatus.skipped);
    controller.remove(controller.tasks.first);
    api.queries.clear();
    await run(strategy: GrabStrategy.pipeline);
    expect(api.queries, isEmpty);
  });

  test('编排模式：部分成功时 3 种阶段间条件按上一阶段目标自动判定', () async {
    controller.add('01');
    controller.add('02');
    final next = controller.addStage();
    controller.add('C', stage: next);
    controller.applyTemplate(PipelineTemplate.byResult);
    api.submit = () => api.submissions.last == 'second'
        ? const SelectCourseResponse(flag: '0', msg: '时间冲突')
        : _success;

    // 上一阶段为「全都要抢」时，只抢到 1 门算未达目标：
    // always / onPreviousFailed 会继续，onPreviousSucceeded 会跳过。
    for (final trigger in StageTrigger.values) {
      api.queries.clear();
      controller.updateStage(next, trigger: trigger);
      await run(strategy: GrabStrategy.pipeline);
      final shouldRun = trigger != StageTrigger.onPreviousSucceeded;
      expect(api.queries.contains('C'), shouldRun, reason: 'all:${trigger.name}');
    }

    // 上一阶段改为「抢到 1 门就行」时，抢到 1 门即达目标：
    // always / onPreviousSucceeded 会继续，onPreviousFailed 会跳过。
    controller.updateStage(
      controller.stages.first,
      completionRule: StageCompletionRule.anySuccess,
    );
    for (final trigger in StageTrigger.values) {
      api.queries.clear();
      controller.updateStage(next, trigger: trigger);
      await run(strategy: GrabStrategy.pipeline);
      final shouldRun = trigger != StageTrigger.onPreviousFailed;
      expect(
        api.queries.contains('C'),
        shouldRun,
        reason: 'anySuccess:${trigger.name}',
      );
    }

    // 上一阶段为「全都要抢」且全部成功时，onPreviousSucceeded 继续，onPreviousFailed 跳过。
    controller.updateStage(
      controller.stages.first,
      completionRule: StageCompletionRule.all,
    );
    api.submit = () => _success;
    controller.updateStage(next, trigger: StageTrigger.onPreviousSucceeded);
    await run(strategy: GrabStrategy.pipeline);
    expect(next.tasks.single.status, KeywordStatus.success);
    controller.updateStage(next, trigger: StageTrigger.onPreviousFailed);
    await run(strategy: GrabStrategy.pipeline);
    expect(next.tasks.single.status, KeywordStatus.skipped);
  });

  test('编排模式：选课门次上限按成功分支处理，但不计入实际选中数', () async {
    controller.add('01');
    controller.applyTemplate(PipelineTemplate.fallback);
    final next = controller.stages.last;
    controller.add('02', stage: next);
    for (final msg in [
      '超过体育分项本学期本专业最高选课门次限制，不可选！',
      '选课门次达到最高限制',
      '超过通识选修课本学期本专业最高选课门次限制，不可选！',
    ]) {
      api.queries.clear();
      api.submit = () => SelectCourseResponse(flag: '0', msg: msg);
      await run(strategy: GrabStrategy.pipeline);
      expect(api.queries, ['01']);
      expect(controller.tasks.first.status, KeywordStatus.quotaReached);
      expect(controller.tasks.first.canRetry, isFalse);
      expect(next.tasks.single.status, KeywordStatus.skipped);
      expect(controller.progress.value, (finished: 2, succeeded: 0, total: 2));
    }
    controller.updateStage(next, trigger: StageTrigger.onPreviousSucceeded);
    await run(strategy: GrabStrategy.pipeline);
    expect(next.tasks.single.status, KeywordStatus.quotaReached);
  });

  testWidgets('编排模式：未开始和网络异常只重试当前课，满员后结束', (tester) async {
    controller.add('01');
    api.submit = () => switch (api.queries.length) {
      1 => const SelectCourseResponse(flag: '0', msg: '选课未开始'),
      2 => const SelectCourseResponse(flag: '0', msg: '网络异常'),
      _ => const SelectCourseResponse(flag: '0', msg: '已满人'),
    };
    final done = run(strategy: GrabStrategy.pipeline);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 999));
    expect(api.queries, hasLength(2));
    await tester.pump(const Duration(milliseconds: 1));
    await done;
    expect(controller.tasks.single.status, KeywordStatus.failed);
    await run(strategy: GrabStrategy.pipeline, only: controller.tasks.single);
    expect(api.queries, hasLength(4));
  });

  testWidgets('编排模式：先单独尝试 A（限次失败），随后并行发包尝试 B 和 C', (tester) async {
    final stage1 = controller.stages.first;
    controller.updateStage(stage1, maxAttempts: 2);
    controller.add('A', stage: stage1);

    final stage2 = controller.addStage(trigger: StageTrigger.always);
    controller.add('B', stage: stage2);
    controller.add('C', stage: stage2);

    final inflightB = Completer<Course>();
    final inflightC = Completer<Course>();
    api.fetch = (q) {
      if (q == 'B') return inflightB.future;
      if (q == 'C') return inflightC.future;
      return _course;
    };
    api.submit = () => api.queries.last == 'A'
        ? const SelectCourseResponse(flag: '0', msg: '未开放')
        : _success;

    final done = run(strategy: GrabStrategy.pipeline, interval: 100);
    await tester.pump();
    // Stage 1 attempt 1 ran; Stage 2 has NOT started yet.
    expect(api.queries, ['A']);
    await tester.pump(const Duration(milliseconds: 100));
    // Stage 1 attempt 2 hits maxAttempts=2 -> Stage 2 starts B and C in parallel.
    expect(api.queries, ['A', 'A', 'B', 'C']);
    expect(stage1.tasks.single.status, KeywordStatus.giveUp);
    expect(stage1.tasks.single.attempts, 2);

    inflightB.complete(_course);
    inflightC.complete(_course);
    await done;
    expect(stage2.tasks[0].status, KeywordStatus.success);
    expect(stage2.tasks[1].status, KeywordStatus.success);
    expect(controller.progress.value, (finished: 3, succeeded: 2, total: 3));
  });

  testWidgets('编排模式：未成功时兜底分支与连锁跳过逻辑', (tester) async {
    final stage1 = controller.stages.first;
    controller.updateStage(stage1, maxAttempts: 1);
    controller.add('A', stage: stage1);
    final stage2 = controller.addStage(
      trigger: StageTrigger.onPreviousFailed,
      maxAttempts: 1,
    );
    controller.add('B', stage: stage2);
    final stage3 = controller.addStage(
      trigger: StageTrigger.onPreviousFailed,
    );
    controller.add('C', stage: stage3);

    // Case 1: Stage 1 succeeds -> Stage 2 and Stage 3 both skipped.
    await run(strategy: GrabStrategy.pipeline);
    expect(api.queries, ['A']);
    expect(stage1.tasks.single.status, KeywordStatus.success);
    expect(stage2.tasks.single.status, KeywordStatus.skipped);
    expect(stage3.tasks.single.status, KeywordStatus.skipped);
    expect(controller.progress.value, (finished: 3, succeeded: 1, total: 3));

    // Case 2: Stage 1 fails, Stage 2 succeeds -> Stage 3 skipped.
    api.queries.clear();
    api.submit = () => api.queries.last == 'A'
        ? const SelectCourseResponse(flag: '0', msg: '已满')
        : _success;
    await run(strategy: GrabStrategy.pipeline);
    expect(api.queries, ['A', 'B']);
    expect(stage1.tasks.single.status, KeywordStatus.failed);
    expect(stage2.tasks.single.status, KeywordStatus.success);
    expect(stage3.tasks.single.status, KeywordStatus.skipped);
  });

  testWidgets('编排模式：前置依赖分支（仅成功时继续）', (tester) async {
    final stage1 = controller.stages.first;
    controller.updateStage(stage1, maxAttempts: 1);
    controller.add('A', stage: stage1);
    final stage2 = controller.addStage(
      trigger: StageTrigger.onPreviousSucceeded,
    );
    controller.add('B', stage: stage2);

    api.submit = () => const SelectCourseResponse(flag: '0', msg: '已满');
    await run(strategy: GrabStrategy.pipeline);
    expect(api.queries, ['A']);
    expect(stage2.tasks.single.status, KeywordStatus.skipped);

    api.queries.clear();
    api.submit = () => _success;
    await run(strategy: GrabStrategy.pipeline);
    expect(api.queries, ['A', 'B']);
    expect(stage2.tasks.single.status, KeywordStatus.success);
  });

  testWidgets('编排模式：阶段内任一成功即停会立即取消同阶段其余任务并视为达成目标', (tester) async {
    final stage1 = controller.stages.first;
    controller.updateStage(
      stage1,
      completionRule: StageCompletionRule.anySuccess,
    );
    controller.add('B', stage: stage1);
    controller.add('C', stage: stage1);
    final stage2 = controller.addStage(
      trigger: StageTrigger.onPreviousFailed,
    );
    controller.add('D', stage: stage2);

    api.fetch = (q) async {
      if (q == 'C') {
        throw const FError(kind: FErrorKind.notyetStarted, error: '未开放');
      }
      return _course;
    };
    api.submit = () => _success;

    final done = run(strategy: GrabStrategy.pipeline, interval: 5000);
    await tester.pump();
    await done;

    // B succeeded immediately; C's 5s retry timer was cancelled instantly and marked skipped.
    expect(stage1.tasks[0].status, KeywordStatus.success);
    expect(stage1.tasks[1].status, KeywordStatus.skipped);
    // Stage 1 met its anySuccess goal, so fallback Stage 2 was skipped.
    expect(stage2.tasks.single.status, KeywordStatus.skipped);
    expect(api.queries, isNot(contains('D')));
  });

  test('阶段管理操作保持结构不变量与任务去重', () {
    final s1 = controller.stages.first;
    final s2 = controller.addStage(trigger: StageTrigger.onPreviousFailed);
    controller.add('A', stage: s1);
    controller.add('B', stage: s2);
    expect(controller.add('A', stage: s2), isFalse);

    controller.moveTaskToStage(s1.tasks.single, s2);
    expect(s1.tasks, isEmpty);
    expect(s2.tasks.map((t) => t.keyword), ['B', 'A']);

    // Moving stage 2 to index 0 resets its trigger to always.
    controller.moveStage(1, 0);
    expect(controller.stages.first, s2);
    expect(s2.trigger, StageTrigger.always);

    controller.resetToSingleStage();
    expect(controller.stages, hasLength(1));
    expect(controller.tasks.map((t) => t.keyword), ['B', 'A']);
  });
}
