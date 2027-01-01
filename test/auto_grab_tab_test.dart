import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lnu_elytra/app_theme.dart';
import 'package:lnu_elytra/services/selection_settings.dart';
import 'package:lnu_elytra/services/session.dart';
import 'package:lnu_elytra/src/rust/third_party/lnu_elytra.dart';
import 'package:lnu_elytra/src/rust/third_party/lnu_elytra/flutter.dart';
import 'package:lnu_elytra/views/home/auto_grab/auto_grab_tab.dart';
import 'package:lnu_elytra/views/home/auto_grab/task_tile.dart';
import 'package:lnu_elytra/views/home/schedule_time_dialog.dart';

class _Session extends AppSession {
  _Session() : super(SelectionSettings());
  final calls = <String>[];
  final query = Completer<Course>();

  @override
  Future<Course> fetchCourses(String q) {
    calls.add(q);
    return query.future;
  }
}

void main() {
  late _Session api;
  final input = find.byWidgetPredicate(
    (w) =>
        w is TextField && (w.decoration?.hintText?.startsWith('课程号') ?? false),
  );

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(500, 700),
    bool pipelineMode = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    api = _Session();
    addTearDown(api.dispose);
    final tab = AutoGrabTab(
      key: ValueKey(pipelineMode),
      appSession: api,
      pipelineMode: pipelineMode,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.dark),
        home: Scaffold(body: tab),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> add(
    WidgetTester tester,
    String keyword, {
    int stageIndex = 0,
    bool close = false,
  }) async {
    if (input.evaluate().isEmpty) {
      await tester.tap(find.text('添加课程').at(stageIndex));
      await tester.pumpAndSettle();
    }
    await tester.enterText(input.last, keyword);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    if (close) {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
  }

  Future<void> shortcut(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'settings start collapsed, invalid input blocks both startup paths',
    (tester) async {
      await show(tester);
      expect(find.text('暂无任务'), findsOneWidget);
      expect(find.text('并行 · 100 ms'), findsOneWidget);
      // No redundant top input box; the inline composer opens on demand.
      expect(find.byType(TextField), findsNothing);
      await add(tester, 'A', close: true);
      await tester.tap(find.text('执行设置'));
      await tester.pumpAndSettle();
      final interval = find.widgetWithText(TextField, '重试间隔');
      for (final value in ['', '99', '30001']) {
        await tester.enterText(interval, value);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(interval).decoration!.errorText,
          isNotNull,
        );
        await tester.tap(find.text('开始抢课'));
        await shortcut(tester);
        expect(api.calls, isEmpty);
      }
      await tester.enterText(interval, '25x0');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(interval).controller!.text, '250');
      await tester.tap(find.text('顺序'));
      await tester.tap(find.text('执行设置'));
      await tester.pumpAndSettle();
      expect(find.text('顺序 · 250 ms'), findsOneWidget);
      await tester.tap(find.text('添加课程'));
      await tester.pumpAndSettle();
      await shortcut(tester);
      expect(api.calls, ['A']);
      expect(find.text('成功 0/1'), findsOneWidget);
      expect(find.textContaining('已用'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.tap(find.text('停止'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续'));
      await tester.pumpAndSettle();
      expect(find.text('抢课中'), findsNWidgets(2));
      expect(find.textContaining('已请求 1 次'), findsOneWidget);
      await tester.tap(find.text('停止'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认停止'));
      await tester.pumpAndSettle();
      expect(find.text('停止中…'), findsOneWidget);
      api.query.completeError(
        const FError(error: '断网', kind: FErrorKind.reqwest),
      );
      await tester.pumpAndSettle();
      expect(find.text('开始抢课'), findsOneWidget);
      expect(api.calls, ['A']);
    },
  );

  testWidgets(
    'removal keeps row identity, copy keeps full detail and retry is scoped',
    (tester) async {
      await show(tester, size: const Size(320, 650));
      await add(tester, 'A');
      await add(tester, 'B');
      final row = tester.element(find.byType(TaskTile).last);
      await tester.tap(find.byTooltip('移除').first);
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(TaskTile)), same(row));
      await tester.tap(find.text('开始抢课'));
      await tester.pump();
      final longError = '异常原因' * 40;
      api.query.completeError(
        FError(error: longError, kind: FErrorKind.missing),
      );
      await tester.pumpAndSettle();
      final note = tester.widget<Text>(find.textContaining(longError));
      expect(note.maxLines, 2);
      // Long truncated note keeps a Tooltip for hover reveal.
      expect(find.byTooltip(note.data!), findsOneWidget);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.longPress(find.text('B'));
      await tester.pumpAndSettle();
      expect(copied, contains(longError));
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      await add(tester, 'C');
      await tester.tap(find.byTooltip('重试'));
      await tester.pumpAndSettle();
      expect(api.calls, ['B', 'B']);
    },
  );

  testWidgets(
    'filters, advanced controls and action stay reachable with keyboard open',
    (tester) async {
      await show(tester, size: const Size(320, 540));
      await tester.tap(find.text('执行设置'));
      await tester.pumpAndSettle();
      await add(tester, 'A');
      await tester.tap(find.byTooltip('按教师或上课时间筛选教学班'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 390);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      for (final target in [
        find.widgetWithText(TextField, '重试间隔'),
        find.widgetWithText(TextField, '教师（可选）'),
        find.text('A'),
        find.text('开始抢课'),
      ]) {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop execution settings dialog updates strategy and interval cleanly',
    (tester) async {
      await show(tester, size: const Size(1000, 700));

      expect(find.text('自动抢课'), findsOneWidget);
      expect(find.text('暂无任务'), findsOneWidget);
      expect(find.text('0 项'), findsNothing);
      expect(find.text('去查课'), findsNothing);
      expect(find.text('并行 · 100 ms'), findsOneWidget);

      await tester.tap(find.text('并行 · 100 ms'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('顺序'));
      await tester.enterText(find.widgetWithText(TextField, '重试间隔'), '250');
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();

      expect(find.text('顺序 · 250 ms'), findsOneWidget);

      await add(tester, '77101504', close: true);
      expect(find.text('1 项'), findsNothing);
      expect(find.text('77101504'), findsOneWidget);
      // Without fetched details or filters, no placeholder subtitle is rendered.
      expect(find.text('选课开放或校验后显示详情'), findsNothing);
      expect(find.text('选课开放后自动匹配'), findsNothing);
      expect(find.byTooltip('77101504'), findsNothing);

      // Hovering reveals the copy button without shifting existing action icons.
      expect(find.byTooltip('复制'), findsNothing);
      final menuBefore = tester.getTopLeft(find.byTooltip('更多操作'));
      final removeBefore = tester.getTopLeft(find.byTooltip('移除'));
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: Offset.zero);
      addTearDown(pointer.removePointer);
      await pointer.moveTo(tester.getCenter(find.text('77101504')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('复制'), findsOneWidget);
      expect(tester.getTopLeft(find.byTooltip('更多操作')), menuBefore);
      expect(tester.getTopLeft(find.byTooltip('移除')), removeBefore);

      await tester.tap(find.byTooltip('移除'));
      await tester.pumpAndSettle();
      expect(find.text('暂无任务'), findsOneWidget);
    },
  );

  testWidgets('live filter badge, task metadata and invalid highlight', (
    tester,
  ) async {
    await show(tester, size: const Size(1000, 740));
    await tester.tap(find.text('添加课程'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('按教师或上课时间筛选教学班'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '教师（可选）'), '张');
    await tester.enterText(find.widgetWithText(TextField, '上课时间（可选）'), '周一');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Badge, '2'), findsOneWidget);
    await tester.tap(find.byTooltip('收起教师与时间筛选'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('已启用 2 项筛选（教师/时间），点击修改'), findsOneWidget);
    await add(tester, 'A', close: true);
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查询课程信息'));
    await tester.pumpAndSettle();
    expect(find.text('正在查询课程信息…'), findsOneWidget);
    api.query.complete(
      const Course(
        xkkzId: '',
        kchId: 'A',
        kcmc: '计算机',
        cxbj: '',
        xxkbj: '',
        jxb: [Jxb(jxbId: 'A1', doId: '1', jsxx: '张老师', sksj: '周一')],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('计算机'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
    expect(find.text('张老师 · 周一 · 筛教师：张 · 筛时间：周一'), findsOneWidget);
  });

  testWidgets('missing class has an error badge, note and border', (
    tester,
  ) async {
    await show(tester);
    await add(tester, 'X');
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查询课程信息'));
    await tester.pumpAndSettle();
    api.query.completeError(
      const FError(kind: FErrorKind.jxbNotFound, error: 'missing'),
    );
    await tester.pumpAndSettle();
    expect(find.text('无效'), findsOneWidget);
    expect(find.text('未找到该教学班'), findsOneWidget);
    final error = Theme.of(
      tester.element(find.byType(TaskTile)),
    ).colorScheme.error;
    expect(
      find.descendant(
        of: find.byType(TaskTile),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color ==
                  error.withValues(alpha: 0.08) &&
              (w.decoration as BoxDecoration).border?.top.color ==
                  error.withValues(alpha: 0.45),
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('就地添加：支持连续添加、筛选条件、重复改筛选可恢复、取消和空回车收起', (tester) async {
    await show(tester, size: const Size(360, 740));
    await tester.tap(find.text('添加课程'));
    await tester.pumpAndSettle();
    expect(find.text('暂无任务'), findsNothing);
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);

    // 连续添加：回车提交后保留编辑框，可直接输入下一门。
    await tester.enterText(input, ' 77101504 ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('77101504'), findsOneWidget);
    expect(input, findsOneWidget);
    expect(find.text('完成'), findsOneWidget);

    // 重复任务提示，补充筛选条件后可作为独立任务添加。
    await tester.enterText(input, '77101504');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();
    expect(find.text('列表中已有相同任务'), findsOneWidget);
    await tester.tap(find.byTooltip('按教师或上课时间筛选教学班'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '教师（可选）'), '张老师');
    await tester.pumpAndSettle();
    expect(find.text('列表中已有相同任务'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();
    expect(find.byType(TaskTile), findsNWidgets(2));
    expect(find.text('筛教师：张老师'), findsOneWidget);

    // 点「完成」收起；再次打开输入未提交内容按 Esc 取消不添加。
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(input, findsNothing);

    await tester.tap(find.text('添加课程'));
    await tester.pumpAndSettle();
    await tester.enterText(input, '77101506');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    expect(find.byType(TaskTile), findsNWidgets(2));
  });

  testWidgets('阶段内就地输入互不串组，无顶部多余输入框，切阶段自动收起空编辑框', (tester) async {
    await show(tester, size: const Size(1000, 860), pipelineMode: true);
    expect(find.byType(TextField), findsNothing);

    // 在阶段 2 中就地添加（带筛选条件）。
    await tester.tap(find.text('添加课程').last);
    await tester.pumpAndSettle();
    await tester.enterText(input, '22');
    await tester.tap(find.byTooltip('按教师或上课时间筛选教学班'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '上课时间（可选）'), '周三');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('22')).dy,
      greaterThan(tester.getTopLeft(find.text('阶段 2')).dy),
    );
    expect(find.text('筛时间：周三'), findsOneWidget);

    // 阶段 2 编辑框已清空，直接点阶段 1 的「添加课程」会收起阶段 2 并打开阶段 1。
    await tester.tap(find.text('添加课程').first);
    await tester.pumpAndSettle();
    expect(input, findsOneWidget);
    await tester.enterText(input, '11');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('11')).dy,
      lessThan(tester.getTopLeft(find.text('阶段 2')).dy),
    );

    // 点阶段 2 添加第二门课。
    await tester.tap(find.text('添加课程').last);
    await tester.pumpAndSettle();
    await tester.enterText(input, '33');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byType(TaskTile), findsNWidgets(3));
    expect(
      tester.getTopLeft(find.text('33')).dy,
      greaterThan(tester.getTopLeft(find.text('22')).dy),
    );
  });

  testWidgets(
    'dragging reorders the queue and moves a task to an empty stage',
    (tester) async {
      Future<void> move(Offset to) async {
        final gesture = await tester.startGesture(
          tester.getCenter(find.byIcon(Icons.drag_indicator).first),
        );
        await gesture.moveBy(const Offset(0, 22));
        await tester.pump();
        await gesture.moveTo(to);
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await show(tester, size: const Size(1000, 760));
      await add(tester, 'A');
      await add(tester, 'B', close: true);
      await move(
        tester.getBottomLeft(find.byType(TaskTile).last) + const Offset(20, -4),
      );
      expect(
        tester.getTopLeft(find.text('B')).dy,
        lessThan(tester.getTopLeft(find.text('A')).dy),
      );

      await show(tester, size: const Size(1000, 760), pipelineMode: true);
      await add(tester, 'A');
      await add(tester, 'B', close: true);
      await move(tester.getCenter(find.text('添加课程').last));
      expect(find.byType(TaskTile), findsNWidgets(2));
      expect(
        tester.getTopLeft(find.text('A')).dy,
        greaterThan(tester.getTopLeft(find.text('阶段 2')).dy),
      );
    },
  );

  testWidgets('scheduled shortcut reveals a collapsed invalid interval', (
    tester,
  ) async {
    await show(tester);
    await add(tester, 'A', close: true);
    api.setScheduledOpenAt(DateTime.now().add(const Duration(minutes: 10)));
    await tester.tap(find.text('执行设置'));
    await tester.pumpAndSettle();
    final interval = find.widgetWithText(TextField, '重试间隔');
    await tester.enterText(interval, '99');
    await tester.pumpAndSettle();
    await tester.tap(find.text('执行设置'));
    await tester.pumpAndSettle();
    expect(interval, findsNothing);
    await tester.tap(find.text('添加课程'));
    await tester.pumpAndSettle();
    await shortcut(tester);
    expect(interval, findsOneWidget);
    expect(
      tester.widget<TextField>(interval).decoration!.errorText,
      '不低于 100 ms',
    );
    expect(find.text('取消定时'), findsNothing);
    expect(api.calls, isEmpty);
  });

  testWidgets('scheduled CTA arms and cancels without fetching', (
    tester,
  ) async {
    await show(tester, size: const Size(1000, 760));
    await add(tester, 'A');
    api.markSelectionNotOpen();
    await tester.pump();
    expect(find.text('开始抢课'), findsOneWidget);
    expect(find.text('等待开放并抢课'), findsNothing);
    final target = DateTime.now().add(const Duration(minutes: 90));
    api.setScheduledOpenAt(target);
    await tester.pump();
    await tester.tap(find.text('定时开始'));
    await tester.pump();
    expect(find.text('定时等待中（${formatScheduleTime(target)}）'), findsOneWidget);
    expect(find.textContaining('距离开始还有'), findsOneWidget);
    expect(
      find.textContaining(RegExp(r'定时等待中 · 距开始 01:\d{2}:\d{2}')),
      findsOneWidget,
    );
    await tester.tap(find.text('取消定时'));
    await tester.pumpAndSettle();
    expect(find.text('定时开始'), findsOneWidget);
    expect(api.calls, isEmpty);
  });

  testWidgets('scheduled status and footer show days and the exact target', (
    tester,
  ) async {
    await show(tester, size: const Size(1000, 760));
    await add(tester, 'A');
    final target = DateTime.now().add(const Duration(hours: 50, minutes: 30));
    api.setScheduledOpenAt(target);
    await tester.pump();
    final label = formatScheduleTime(target);
    expect(find.byTooltip('将于 $label 自动开始抢课'), findsOneWidget);
    await tester.tap(find.text('定时开始'));
    await tester.pump();
    expect(find.text('定时等待中（$label）'), findsOneWidget);
    expect(
      find.textContaining(RegExp(r'^距离开始还有 2 天 02:\d{2}:\d{2}$')),
      findsOneWidget,
    );
    expect(
      find.textContaining(RegExp(r'^定时等待中 · 距开始 2 天 02:\d{2}:\d{2}$')),
      findsOneWidget,
    );
    await tester.tap(find.text('取消定时'));
    await tester.pumpAndSettle();
    expect(api.calls, isEmpty);
  });

  testWidgets('窄屏多门课按阶段目标显示人话条件，并可在阶段菜单中设置和清除重试上限', (tester) async {
    await show(tester, size: const Size(360, 780), pipelineMode: true);
    await add(tester, 'A');
    await add(tester, 'B', close: true);
    expect(find.text('分批按顺序'), findsOneWidget);
    expect(find.text('按结果'), findsNothing);
    expect(find.text('全都要抢'), findsOneWidget);

    // Narrow touch targets meet mobile minimum sizing.
    expect(tester.getSize(find.byTooltip('阶段选项').first).width, 44);
    expect(tester.getSize(find.byTooltip('阶段选项').first).height, 44);
    expect(tester.getSize(find.byTooltip('更多操作').first).width, 44);
    expect(tester.getSize(find.byTooltip('移除').first).height, 44);

    // 通过阶段 ⋯ 菜单设置重试上限，且「删除阶段」使用危险错误色。
    await tester.tap(find.byTooltip('阶段选项').first);
    await tester.pumpAndSettle();
    final deleteText = tester.widget<Text>(find.text('删除阶段'));
    expect(
      deleteText.style?.color,
      Theme.of(tester.element(find.text('删除阶段'))).colorScheme.error,
    );
    await tester.tap(find.text('重试次数上限'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3 次'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('最多重试 3 次'), findsOneWidget);
    expect(find.text('自定义'), findsOneWidget);

    // 点角标可改回不限，角标随之收起。
    await tester.tap(find.text('最多重试 3 次'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不限（默认）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('最多重试 3 次'), findsNothing);

    // 多门课「全都要抢」时，阶段间条件只有 3 个人话选项。
    await tester.ensureVisible(find.text('无论结果，接着抢'));
    await tester.tap(find.text('无论结果，接着抢'));
    await tester.pumpAndSettle();
    expect(find.text('前面没抢全，再抢'), findsOneWidget);
    expect(find.text('前面全抢到了，再抢'), findsOneWidget);
    await tester.tap(find.text('前面全抢到了，再抢'));
    await tester.pumpAndSettle();
    expect(find.text('前面全抢到了，再抢'), findsOneWidget);

    // 切换为「抢到 1 门就行」后，连接线文案自动变为「前面抢到了，再抢」。
    await tester.ensureVisible(find.text('全都要抢'));
    await tester.tap(find.text('全都要抢'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('抢到 1 门就行'));
    await tester.pumpAndSettle();
    expect(find.text('抢到 1 门就行'), findsOneWidget);
    expect(find.text('前面抢到了，再抢'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'staged pipeline UI configures attempt cap, branch trigger, and race stop',
    (tester) async {
      await show(tester, size: const Size(1000, 760), pipelineMode: true);
      await add(tester, 'A', close: true);

      expect(find.text('编排模式'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.text('新任务目标'), findsNothing);
      expect(find.text('按结果'), findsNothing);
      // Single-course stage hides the multi-course completion rule chip.
      expect(find.text('全都要抢'), findsNothing);
      expect(find.text('添加课程'), findsNWidgets(2));
      expect(find.text('等待中'), findsOneWidget);
      expect(find.text('2 阶段 · 1 项'), findsNothing);
      expect(find.text('2 阶段'), findsNothing);

      // Desktop wide retains compact icon target sizing.
      expect(tester.getSize(find.byTooltip('阶段选项').first).width, 32);
      expect(tester.getSize(find.byTooltip('移除').first).width, 30);

      // Set attempt cap on Stage 1 via overflow menu.
      await tester.tap(find.byTooltip('阶段选项').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试次数上限'));
      await tester.pumpAndSettle();
      expect(find.text('5 次'), findsOneWidget);
      await tester.tap(find.text('3 次'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('最多重试 3 次'), findsOneWidget);

      // Add B, C inline into Stage 2.
      await add(tester, 'B', stageIndex: 1);
      await add(tester, 'C', stageIndex: 1, close: true);

      // Configure branch trigger between Stage 1 and Stage 2.
      await tester.tap(find.text('无论结果，接着抢'));
      await tester.pumpAndSettle();
      expect(find.text('前面抢到了，再抢'), findsOneWidget);
      expect(find.text('前面没抢全，再抢'), findsNothing);
      await tester.tap(find.text('前面没抢到，再抢'));
      await tester.pumpAndSettle();
      expect(find.text('前面没抢到，再抢'), findsOneWidget);

      // Configure Stage 2 completion rule to race stop.
      await tester.tap(find.text('全都要抢'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('抢到 1 门就行'));
      await tester.pumpAndSettle();
      expect(find.text('抢到 1 门就行'), findsOneWidget);
      expect(find.text('间隔 100 ms'), findsOneWidget);

      // Starting runs Stage 1 first without launching Stage 2 yet.
      await tester.tap(find.text('开始抢课'));
      await tester.pump();
      expect(api.calls, ['A']);

      // Stop cleanly.
      await tester.tap(find.text('停止'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认停止'));
      await tester.pumpAndSettle();
      api.query.completeError(
        const FError(error: '取消', kind: FErrorKind.reqwest),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
