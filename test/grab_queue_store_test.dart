import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lnu_elytra/services/grab_queue_store.dart';
import 'package:lnu_elytra/services/selection_settings.dart';
import 'package:lnu_elytra/services/session.dart';
import 'package:lnu_elytra/views/home/auto_grab/auto_grab_controller.dart';

void main() {
  late Directory directory;
  late GrabQueueStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('elytra-queues-');
    store = GrabQueueStore(directory: () async => directory);
  });

  tearDown(() async {
    store.dispose();
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  test('持久化和恢复自动抢课队列、编排阶段、筛选条件、执行设置与定时时间', () async {
    final simpleTime = DateTime(2027, 6, 1, 9, 30, 0);
    final pipelineTime = DateTime(2027, 6, 2, 10, 0, 15);
    final simple = SavedQueueState(
      stages: [
        SavedStageEntry(
          tasks: const [
            SavedTaskEntry(
              keyword: '77101504',
              teacherFilter: '张老师',
              timeFilter: '星期一',
              targetsClass: true,
              courseInfo: TaskCourseInfo(
                courseName: '数据结构',
                courseId: '77101504',
                jxbId: '77101504',
                teacher: '张老师',
                schedule: '星期一第1节',
                matchedClassCount: 1,
              ),
            ),
          ],
        ),
      ],
      pipelineTemplate: PipelineTemplate.byResult,
      strategy: GrabStrategy.sequential,
      retryIntervalMs: 350,
      scheduledOpenAt: simpleTime,
    );
    final pipeline = SavedQueueState(
      stages: [
        SavedStageEntry(
          trigger: StageTrigger.always,
          completionRule: StageCompletionRule.anySuccess,
          maxAttempts: 5,
          tasks: const [SavedTaskEntry(keyword: 'A')],
        ),
        SavedStageEntry(
          trigger: StageTrigger.onPreviousFailed,
          completionRule: StageCompletionRule.all,
          tasks: const [
            SavedTaskEntry(keyword: 'B', teacherFilter: '李老师'),
            SavedTaskEntry(keyword: 'C', timeFilter: '星期四'),
          ],
        ),
      ],
      pipelineTemplate: null,
      strategy: GrabStrategy.parallel,
      retryIntervalMs: 200,
      scheduledOpenAt: pipelineTime,
    );

    store.saveSimple(simple);
    store.savePipeline(pipeline);
    await store.flush();

    final restored = GrabQueueStore(directory: () async => directory);
    addTearDown(restored.dispose);
    await restored.load();

    expect(restored.loaded, isTrue);
    expect(restored.simple, simple);
    expect(restored.pipeline, pipeline);

    // Controller round-trip preserves all invariants.
    final api = AppSession(
      SelectionSettings(),
      keepAliveInterval: Duration.zero,
      expiryCheckInterval: Duration.zero,
    );
    final simpleCtrl = AutoGrabController(api);
    final pipelineCtrl = AutoGrabController(api)..enterStagedMode();
    addTearDown(() {
      simpleCtrl.dispose();
      pipelineCtrl.dispose();
      api.dispose();
    });

    simpleCtrl.restoreSnapshot(restored.simple!, staged: false);
    expect(simpleCtrl.strategy, GrabStrategy.sequential);
    expect(simpleCtrl.retryIntervalMs, 350);
    expect(simpleCtrl.tasks.single.keyword, '77101504');
    expect(simpleCtrl.tasks.single.teacherFilter, '张老师');
    expect(simpleCtrl.tasks.single.timeFilter, '星期一');
    expect(simpleCtrl.tasks.single.courseInfo?.courseName, '数据结构');
    expect(simpleCtrl.tasks.single.hasFilters, isTrue);

    pipelineCtrl.restoreSnapshot(restored.pipeline!, staged: true);
    expect(pipelineCtrl.stages, hasLength(2));
    expect(pipelineCtrl.stages.first.trigger, StageTrigger.always);
    expect(
      pipelineCtrl.stages.first.completionRule,
      StageCompletionRule.anySuccess,
    );
    expect(pipelineCtrl.stages.first.maxAttempts, 5);
    expect(pipelineCtrl.stages.last.trigger, StageTrigger.onPreviousFailed);
    expect(pipelineCtrl.stages.last.tasks.map((t) => t.keyword), ['B', 'C']);
    expect(pipelineCtrl.retryIntervalMs, 200);
    expect(pipelineCtrl.pipelineTemplate, isNull);
  });

  test('损坏或异常字段会被安全跳过并修正，不影响有效任务恢复', () async {
    final file = File('${directory.path}/grab-queues.json');
    await file.writeAsString('''
      {
        "version": 1,
        "simple": {
          "strategy": "unknown",
          "retryIntervalMs": 10,
          "scheduledOpenAt": "not-a-date",
          "stages": [
            {
              "trigger": "onPreviousFailed",
              "completionRule": "invalid",
              "maxAttempts": -5,
              "tasks": [
                {"keyword": "   "},
                {"keyword": 123},
                {"keyword": "A", "teacherFilter": "  张  "},
                {"keyword": "A", "teacherFilter": "张"}
              ]
            }
          ]
        },
        "pipeline": "corrupted"
      }
    ''');

    await store.load();
    expect(store.pipeline, isNull);
    expect(store.simple, isNotNull);
    expect(store.simple!.strategy, GrabStrategy.parallel);
    expect(store.simple!.retryIntervalMs, minRetryIntervalMs);
    expect(store.simple!.scheduledOpenAt, isNull);

    final api = AppSession(
      SelectionSettings(),
      keepAliveInterval: Duration.zero,
      expiryCheckInterval: Duration.zero,
    );
    final ctrl = AutoGrabController(api);
    addTearDown(() {
      ctrl.dispose();
      api.dispose();
    });

    ctrl.restoreSnapshot(store.simple!, staged: false);
    // Stage 0 trigger normalized to always; duplicate task deduplicated.
    expect(ctrl.stages.single.trigger, StageTrigger.always);
    expect(ctrl.tasks, hasLength(1));
    expect(ctrl.tasks.single.keyword, 'A');
    expect(ctrl.tasks.single.teacherFilter, '张');
  });

  test('相同快照不重复写盘，连续修改合并写入', () async {
    var accesses = 0;
    final counted = GrabQueueStore(
      directory: () async {
        accesses++;
        return directory;
      },
    );
    addTearDown(counted.dispose);

    final snap1 = SavedQueueState(
      stages: [SavedStageEntry(tasks: const [SavedTaskEntry(keyword: 'A')])],
    );
    final snap2 = SavedQueueState(
      stages: [
        SavedStageEntry(
          tasks: const [SavedTaskEntry(keyword: 'A'), SavedTaskEntry(keyword: 'B')],
        ),
      ],
    );

    counted.saveSimple(snap1);
    counted.saveSimple(snap2);
    await counted.flush();
    expect(accesses, 1);

    counted.saveSimple(snap2);
    await counted.flush();
    expect(accesses, 1);
  });
}
