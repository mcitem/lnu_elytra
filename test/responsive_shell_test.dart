import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:lnu_elytra/models/endpoint.dart';
import 'package:lnu_elytra/services/course_library.dart';
import 'package:lnu_elytra/services/grab_queue_store.dart';
import 'package:lnu_elytra/services/login_memory.dart';
import 'package:lnu_elytra/services/selection_settings.dart';
import 'package:lnu_elytra/services/session_check_settings.dart';
import 'package:lnu_elytra/services/theme_settings.dart';
import 'package:lnu_elytra/services/web_login.dart';
import 'package:lnu_elytra/src/rust/third_party/lnu_elytra.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lnu_elytra/components/log_panel.dart';
import 'package:lnu_elytra/main.dart';
import 'package:lnu_elytra/services/log_store.dart';
import 'package:lnu_elytra/services/session.dart';
import 'package:lnu_elytra/src/rust/third_party/lnu_elytra/flutter.dart';
import 'package:lnu_elytra/views/home/auto_grab/auto_grab_controller.dart';
import 'package:lnu_elytra/views/home/auto_grab/auto_grab_tab.dart';
import 'package:lnu_elytra/views/home/manual_grab/manual_grab_tab.dart';
import 'package:lnu_elytra/views/home/schedule_time_dialog.dart';

class _OfflineClient extends Fake implements FClient {}

class _CourseClient extends Fake implements FClient {
  bool closed = true;
  final queries = <String>[];
  @override
  Future<void> init() async {
    if (closed) {
      throw const FError(kind: FErrorKind.notyetStarted, error: 'closed');
    }
  }

  @override
  Future<Course> fetchCourse({required String q}) async {
    queries.add(q);
    return const Course(
      xkkzId: '',
      kchId: '123',
      kcmc: '物理',
      cxbj: '',
      xxkbj: '',
      jxb: [Jxb(jxbId: '123-1', doId: '1', jsxx: '陈老师', sksj: '星期五')],
    );
  }

  @override
  Future<SelectCourseResponse> selectCourseJk({
    required Course course,
    required String courseDoId,
  }) async => const SelectCourseResponse(flag: '0', msg: '选课未开放');
}

class _ExpiringCheckClient extends Fake implements FClient {
  _ExpiringCheckClient({this.account = '20260001'});

  final String account;
  bool expired = false;
  int checkCalls = 0;

  @override
  Future<String> checkLogin() async {
    checkCalls++;
    if (expired) {
      throw const FError(kind: FErrorKind.loginFailed, error: 'expired');
    }
    return account;
  }
}

class _ManualReloginClient extends Fake implements FClient {
  bool expired = false;
  int selectCalls = 0;

  @override
  Future<String> login({
    required String username,
    required String password,
  }) async {
    expired = false;
    return username;
  }

  @override
  Future<String> checkLogin() async {
    if (expired) {
      throw const FError(kind: FErrorKind.loginFailed, error: 'expired');
    }
    return '20260001';
  }

  @override
  Future<void> init() async {
    if (expired) {
      throw const FError(kind: FErrorKind.loginFailed, error: 'expired');
    }
  }

  @override
  Future<Course> fetchCourse({required String q}) async {
    if (expired) {
      throw const FError(kind: FErrorKind.loginFailed, error: 'expired');
    }
    return const Course(
      xkkzId: 'round',
      kchId: '123',
      kcmc: '物理',
      cxbj: '0',
      xxkbj: '0',
      jxb: [Jxb(jxbId: '123-1', doId: 'do-1', jsxx: '陈老师', sksj: '星期五')],
    );
  }

  @override
  Future<SelectCourseResponse> selectCourseJk({
    required Course course,
    required String courseDoId,
  }) async {
    selectCalls++;
    if (expired) {
      throw const FError(kind: FErrorKind.loginFailed, error: 'expired');
    }
    return const SelectCourseResponse(flag: '1');
  }
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    grabQueueStore.clear(persist: false);
    session.attachClient('offline', _OfflineClient());
  });
  tearDown(() {
    session.logout();
    grabQueueStore.clear(persist: false);
  });

  final timeFields = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextField),
  );

  Future<void> openPicker(
    WidgetTester tester,
    DateTime Function() clock,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    unawaited(
      showScheduleTimeDialog(
        tester.element(find.byType(Scaffold)),
        clock: clock,
      ),
    );
    await tester.pumpAndSettle();
  }

  test(
    'schedule labels follow calendar dates and countdowns use whole days',
    () {
      final now = DateTime(2026, 12, 31, 23, 59);
      expect(formatScheduleTime(now, now: now), '今天 23:59');
      expect(
        formatScheduleTime(DateTime(2027, 1, 1, 0, 1, 2), now: now),
        '明天 00:01:02',
      );
      expect(formatScheduleTime(DateTime(2027, 1, 2), now: now), '后天 00:00');
      expect(
        formatScheduleTime(DateTime(2027, 1, 3), now: now),
        '2027-01-03 00:00',
      );
      expect(
        formatScheduleTime(now, now: DateTime(2026, 12, 1)),
        '12月31日 23:59',
      );
      expect(formatCountdown(const Duration(seconds: -1)), '00:00:00');
      expect(formatCountdown(const Duration(seconds: 86399)), '23:59:59');
      expect(formatCountdown(const Duration(days: 1)), '1 天 00:00:00');
      expect(
        formatCountdown(const Duration(hours: 50, minutes: 3, seconds: 4)),
        '2 天 02:03:04',
      );
    },
  );

  testWidgets('picker validates times, previews multiple days and clears', (
    tester,
  ) async {
    final now = DateTime(2026, 6, 10, 13, 49);
    await openPicker(tester, () => now);
    final confirm = find.widgetWithText(FilledButton, '确定');
    expect(find.text('将于 今天 14:00 开放'), findsOneWidget);
    expect(find.byType(ActionChip), findsNothing);
    await tester.enterText(timeFields.at(0), '24');
    await tester.pump();
    expect(find.textContaining('请输入有效时刻'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.tap(find.text('今天'));
    await tester.enterText(timeFields.at(0), '09');
    await tester.enterText(timeFields.at(1), '00');
    await tester.enterText(timeFields.at(2), '00');
    await tester.pumpAndSettle();
    expect(find.textContaining('所选时间已过'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.tap(find.text('后天'));
    await tester.enterText(timeFields.at(1), '40');
    await tester.pumpAndSettle();
    expect(find.text('将于 后天 09:40 开放'), findsOneWidget);
    expect(find.text('距离开放还有 1 天 19:51:00'), findsOneWidget);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(session.scheduledOpenAt, DateTime(2026, 6, 12, 9, 40));

    await openPicker(tester, () => now);
    expect(find.text('将于 后天 09:40 开放'), findsOneWidget);
    await tester.tap(find.text('清除定时'));
    await tester.pumpAndSettle();
    expect(session.scheduledOpenAt, isNull);
  });

  testWidgets('calendar, 24-hour clock and seconds set an exact custom date', (
    tester,
  ) async {
    await openPicker(tester, () => DateTime(2026, 6, 10, 13, 49));
    await tester.tap(find.text('其他日期'));
    await tester.pumpAndSettle();
    expect(find.text('选择开放日期'), findsOneWidget);
    await tester.tap(find.text('18'));
    await tester.pump();
    await tester.tap(find.text('确定').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('6月18日'), findsOneWidget);
    expect(find.text('2026年6月18日 周四'), findsOneWidget);
    await tester.tap(find.text('时钟选择'));
    await tester.pumpAndSettle();
    final clock = find.text('选择开放时刻');
    expect(MediaQuery.of(tester.element(clock)).alwaysUse24HourFormat, isTrue);
    await tester.tap(find.text('确定').hitTestable());
    await tester.pumpAndSettle();
    await tester.enterText(timeFields.at(2), '15');
    await tester.pumpAndSettle();
    expect(find.text('将于 6月18日 14:00:15 开放'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(session.scheduledOpenAt, DateTime(2026, 6, 18, 14, 0, 15));
  });

  testWidgets(
    'picker revalidates on a clock tick and ignores account switches',
    (tester) async {
      var now = DateTime(2026, 12, 31, 23, 59, 59);
      await openPicker(tester, () => now);
      expect(find.text('将于 明天 00:00 开放'), findsOneWidget);
      now = DateTime(2027);
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('所选时间已过'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '确定'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('明天'));
      await tester.pumpAndSettle();
      session.attachClient('another', _OfflineClient());
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(session.scheduledOpenAt, isNull);
    },
  );

  testWidgets('narrow picker keeps actions usable with the keyboard open', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 560);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    final existing = DateTime(2027, 1, 3, 12, 30, 15);
    session.setScheduledOpenAt(existing);
    await openPicker(tester, () => DateTime(2026, 12, 30));
    await tester.enterText(timeFields.last, '45');
    tester.view.viewInsets = const FakeViewPadding(bottom: 310);
    await tester.pumpAndSettle();
    expect(find.text('确定').hitTestable(), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(session.scheduledOpenAt, existing);
  });

  Future<void> enterMode(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  Future<void> openMobileLogs(WidgetTester tester) async {
    expect(find.byType(NavigationBar, skipOffstage: false), findsNothing);
    expect(find.byIcon(Icons.terminal), findsNothing);
    await tester.tap(
      find.descendant(of: find.byType(AppBar), matching: find.byTooltip('更多')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('日志'));
    await tester.pumpAndSettle();
    expect(find.byType(ImprovedLogPanel), findsOneWidget);
  }

  testWidgets(
    'mobile opens logs on demand without tabs and returns to the active mode',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(logStore.clear);
      session.logout();
      logStore.clear();
      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();

      void expectNoTabs() {
        expect(find.byType(NavigationBar, skipOffstage: false), findsNothing);
        expect(
          find.byType(ImprovedLogPanel, skipOffstage: false),
          findsNothing,
        );
      }

      expectNoTabs();
      await tester.tap(find.text('岭南师范学院'));
      await tester.pumpAndSettle();
      expectNoTabs();
      await tester.tap(find.text('账号密码登录'));
      await tester.pumpAndSettle();
      expectNoTabs();
      await tester.enterText(find.byType(TextField).first, 'draft');
      logStore.error('connection failed');
      await tester.pumpAndSettle();
      final logBadge = find.descendant(
        of: find.widgetWithText(TextButton, '日志'),
        matching: find.byType(Badge),
      );
      expect(tester.widget<Badge>(logBadge).isLabelVisible, isTrue);
      await tester.tap(find.text('日志'));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byTooltip('复制').hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('draft'), findsOneWidget);
      expect(tester.widget<Badge>(logBadge).isLabelVisible, isFalse);

      session.attachClient('offline', _OfflineClient());
      await tester.pumpAndSettle();
      expect(find.text('选择抢课方式'), findsOneWidget);
      expectNoTabs();
      logStore.error('session error');
      await tester.pumpAndSettle();
      final moreBadge = find.ancestor(
        of: find.byIcon(Icons.more_vert),
        matching: find.byType(Badge),
      );
      expect(tester.widget<Badge>(moreBadge).isLabelVisible, isTrue);
      await openMobileLogs(tester);
      await tester.tap(find.byTooltip('收起日志'));
      await tester.pumpAndSettle();
      expect(tester.widget<Badge>(moreBadge).isLabelVisible, isFalse);
      expectNoTabs();

      for (final mode in ['手动抢课', '自动抢课', '编排模式']) {
        await enterMode(tester, mode);
        expectNoTabs();
        await openMobileLogs(tester);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text(mode), findsOneWidget);
        expectNoTabs();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('选择抢课方式'), findsOneWidget);
        expectNoTabs();
      }
      await enterMode(tester, '自动抢课');
      await openMobileLogs(tester);
      session.logout();
      await tester.pumpAndSettle();
      expect(find.text('选择学校'), findsOneWidget);
      expectNoTabs();
    },
  );

  testWidgets(
    'post-login landing picker chooses manual, simple, or pipeline mode and back preserves tasks',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();

      // Lands on the 3-mode selector with no search toggle clutter in toolbar.
      expect(find.text('选择抢课方式'), findsOneWidget);
      expect(find.text('手动抢课'), findsOneWidget);
      expect(find.text('自动抢课'), findsOneWidget);
      expect(find.text('编排模式'), findsOneWidget);
      expect(find.byTooltip('打开查课'), findsNothing);

      // Enter manual mode and return.
      await enterMode(tester, '手动抢课');
      expect(find.byType(ManualGrabTab), findsOneWidget);
      expect(find.byTooltip('打开查课'), findsNothing);
      await tester.tap(find.byTooltip('切换抢课方式'));
      await tester.pumpAndSettle();
      expect(find.text('选择抢课方式'), findsOneWidget);

      // Enter simple auto-grab mode, add a task inline, and return to picker.
      await enterMode(tester, '自动抢课');
      expect(find.byType(AutoGrabTab), findsOneWidget);
      expect(find.text('分阶段'), findsNothing);
      expect(find.byTooltip('打开查课'), findsNothing);
      await tester.tap(find.text('添加课程'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '课程号或教学班号（如 77101504）'),
        '77101504',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换抢课方式'));
      await tester.pumpAndSettle();
      expect(find.text('1 项'), findsNothing);

      // The pipeline has its own empty queue.
      await enterMode(tester, '编排模式');
      expect(find.text('编排模式'), findsOneWidget);
      expect(find.text('单阶段'), findsNothing);
      expect(find.text('阶段 1'), findsOneWidget);
      expect(find.text('阶段 2'), findsOneWidget);
      expect(find.text('77101504'), findsNothing);
      await tester.tap(find.text('添加课程').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '课程号或教学班号（如 77101504）'),
        '77101505',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换抢课方式'));
      await tester.pumpAndSettle();
      expect(find.text('2 阶段 · 1 项'), findsNothing);
      expect(find.text('1 项'), findsNothing);

      // Each mode restores only its own tasks.
      await enterMode(tester, '自动抢课');
      expect(find.text('阶段 1'), findsNothing);
      expect(find.text('77101504'), findsOneWidget);
      expect(find.text('77101505'), findsNothing);
      await tester.tap(find.byTooltip('切换抢课方式'));
      await tester.pumpAndSettle();
      await enterMode(tester, '编排模式');
      expect(find.text('阶段 1'), findsOneWidget);
      expect(find.text('阶段 2'), findsOneWidget);
      expect(find.text('77101505'), findsOneWidget);

      // Back button locks while scheduled waiting is active.
      session.setScheduledOpenAt(
        DateTime.now().add(const Duration(minutes: 30)),
        pipeline: true,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('定时开始'));
      await tester.pump();
      expect(find.byTooltip('抢课进行中，停止后可切换模式'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.arrow_back),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('取消定时'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'manual search, bookmarks and submission work without queue actions',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final client = _CourseClient();
      session.attachClient('tester', client);
      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      await enterMode(tester, '手动抢课');
      final search = find.widgetWithText(OutlinedButton, '搜索');
      await tester.enterText(find.widgetWithText(TextField, '课程号或教学班号'), '123');
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(find.text('重新检测'), findsOneWidget);
      expect(find.text('选课尚未开放，请稍后重试'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ManualGrabTab),
          matching: find.text('选课尚未开放'),
        ),
        findsOneWidget,
      );
      expect(find.text('搜索教学班'), findsNothing);
      client.closed = false;
      await tester.tap(find.text('重新检测'));
      await tester.pumpAndSettle();
      expect(session.selectionNotOpen, isFalse);
      expect(find.text('搜索教学班'), findsOneWidget);
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(client.queries, ['123']);
      await tester.tap(find.byTooltip('收藏课程'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('清除搜索'));
      await tester.pumpAndSettle();
      expect(find.text('已收藏课程'), findsOneWidget);
      expect(find.text('最近搜索'), findsOneWidget);
      expect(find.byTooltip('加入队列'), findsNothing);
      await tester.tap(find.byTooltip('取消收藏'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, '123'));
      await tester.pumpAndSettle();
      expect(client.queries, ['123', '123']);
      expect(find.text('加入队列'), findsNothing);
      expect(find.byTooltip('复制班号'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '抢课'));
      await tester.pumpAndSettle();
      expect(session.selectionNotOpen, isTrue);
      expect(find.text('开始抢课'), findsNothing);
      courseLibrary.clearRecentSearches();
      await tester.pumpAndSettle();
    },
  );

  testWidgets('desktop queues have no embedded manual search or shortcuts', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    await enterMode(tester, '自动抢课');

    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('自动抢课'), findsOneWidget);
    expect(find.text('手动抢课'), findsNothing);

    expect(find.text('去查课'), findsNothing);
    expect(find.byTooltip('打开查课'), findsNothing);
    await tester.tap(find.byTooltip('切换抢课方式'));
    await tester.pumpAndSettle();
    await enterMode(tester, '编排模式');
    expect(find.byType(ManualGrabTab), findsNothing);
    expect(find.byTooltip('打开查课'), findsNothing);
    expect(find.text('快捷方案'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'tasks and drafts survive desktop/mobile transitions and viewing logs',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      await enterMode(tester, '自动抢课');
      await tester.tap(find.text('添加课程'));
      await tester.pumpAndSettle();

      final course = find.descendant(
        of: find.byType(AutoGrabTab),
        matching: find.widgetWithText(TextField, '课程号或教学班号（如 77101504）'),
      );
      await tester.enterText(course, '77101505');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '添加'));
      await tester.pumpAndSettle();
      await tester.enterText(course, '77101506');
      await tester.tap(find.byTooltip('按教师或上课时间筛选教学班'));
      await tester.pumpAndSettle();
      final teacher = find.widgetWithText(TextField, '教师（可选）');
      final time = find.widgetWithText(TextField, '上课时间（可选）');
      await tester.enterText(teacher, '陈老师');
      await tester.enterText(time, '星期五');
      void expectWorkspace() {
        expect(find.text('77101505'), findsOneWidget);
        expect(tester.widget<TextField>(course).controller!.text, '77101506');
        expect(tester.widget<TextField>(teacher).controller!.text, '陈老师');
        expect(tester.widget<TextField>(time).controller!.text, '星期五');
        expect(find.byTooltip('收起教师与时间筛选'), findsOneWidget);
      }

      tester.view.physicalSize = const Size(799, 740);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(NavigationDestination), findsNothing);
      expectWorkspace();

      tester.view.physicalSize = const Size(360, 740);
      await tester.pumpAndSettle();
      await openMobileLogs(tester);
      expect(find.byTooltip('复制').hitTestable(), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expectWorkspace();

      tester.view.physicalSize = const Size(800, 740);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expectWorkspace();
    },
  );

  testWidgets(
    'mobile account menu opens settings as a page and returns to the active mode',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      await enterMode(tester, '自动抢课');
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      for (final label in ['设置', '日志', '帮助', 'GitHub', '退出登录']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('选课接口'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AutoGrabTab), findsOneWidget);
    },
  );

  testWidgets(
    'desktop toolbar keeps primary toggles concise and groups account actions in menu',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.more_vert), findsNothing);
      expect(find.byTooltip('已登录 · 会话有效'), findsOneWidget);
      expect(find.widgetWithText(TextButton, '查课'), findsNothing);
      for (final label in ['日志', '设置']) {
        expect(find.widgetWithText(TextButton, label), findsOneWidget);
      }
      await enterMode(tester, '自动抢课');
      expect(find.widgetWithText(TextButton, '查课'), findsNothing);

      // Settings opens a centered modal AlertDialog with a single close action.
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byTooltip('关闭'), findsNothing);
      expect(find.text('外观'), findsOneWidget);
      expect(find.text('选课接口'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);

      // Desktop toolbar actions stay pinned flush-right instead of mid-bar.
      final settingsRight = tester
          .getTopRight(find.widgetWithText(TextButton, '设置'))
          .dx;
      expect(settingsRight, greaterThan(960));

      // Account menu holds check session, docs, GitHub, and logout.
      await tester.tap(find.byTooltip('已登录 · 会话有效'));
      await tester.pumpAndSettle();
      expect(find.text('检查会话'), findsOneWidget);
      expect(find.text('使用文档'), findsOneWidget);
      expect(find.text('GitHub'), findsOneWidget);
      expect(find.text('退出登录'), findsOneWidget);
    },
  );

  testWidgets(
    'mobile widths below 800 fill full width without an intermediate card wrapper',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(760, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      await enterMode(tester, '自动抢课');

      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('执行设置'), findsOneWidget);
      expect(find.byType(SegmentedButton<GrabStrategy>), findsNothing);
      // Edge-to-edge mobile padding (16px left), not centered inside a 760px card.
      expect(tester.getTopLeft(find.text('执行设置')).dx, 16);

      await tester.tap(find.byTooltip('切换抢课方式'));
      await tester.pumpAndSettle();
      await enterMode(tester, '手动抢课');
      final searchInput = find.widgetWithText(TextField, '课程号或教学班号');
      expect(tester.getTopLeft(searchInput).dx, 16);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('mobile search error remains accessible above the keyboard', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 560);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    await enterMode(tester, '手动抢课');
    await tester.tap(find.widgetWithText(OutlinedButton, '搜索'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 310);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final error = find.text('请输入课程号或教学班号');
    await tester.ensureVisible(error);
    await tester.pumpAndSettle();
    expect(error.hitTestable(), findsOneWidget);
    // Submitting an empty query does not show a phantom clear icon.
    expect(find.byTooltip('清除搜索'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, '课程号或教学班号'), '1');
    await tester.pumpAndSettle();
    expect(find.text('请输入课程号或教学班号'), findsNothing);
    expect(find.byTooltip('清除搜索'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'not-open state stays banner-free outside manual mode while schedules stay isolated',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      await enterMode(tester, '自动抢课');
      expect(
        tester.getSize(find.widgetWithText(FilledButton, '开始抢课')).height,
        38,
      );
      session.markSelectionNotOpen();
      await tester.pumpAndSettle();
      // No redundant top warning banner on auto-grab or pipeline modes.
      expect(find.text('选课尚未开放'), findsNothing);
      expect(find.text('重新检测'), findsNothing);
      expect(find.byType(ManualGrabTab), findsNothing);
      // Unscheduled empty single-stage queue stays calm without nested start card.
      expect(
        find.descendant(
          of: find.byType(AutoGrabTab),
          matching: find.text('立即开始'),
        ),
        findsNothing,
      );
      await tester.tap(find.text('定时开抢'));
      await tester.pumpAndSettle();
      final today = DateTime.now();
      await tester.tap(find.text('明天'));
      await tester.enterText(timeFields.at(0), '09');
      await tester.enterText(timeFields.at(1), '40');
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(
        session.scheduledOpenAt,
        DateTime(today.year, today.month, today.day + 1, 9, 40),
      );
      expect(
        find.descendant(
          of: find.byType(AutoGrabTab),
          matching: find.text('定时 · 明天 09:40'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('切换抢课方式'));
      await tester.pumpAndSettle();
      expect(find.text('选课尚未开放'), findsNothing);
      await enterMode(tester, '编排模式');
      expect(find.text('选课尚未开放'), findsNothing);
      expect(find.text('定时 · 明天 09:40'), findsNothing);
      expect(find.text('立即开始'), findsOneWidget);
      await tester.tap(find.text('设置定时'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('明天'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(session.pipelineScheduledOpenAt, isNotNull);
      await tester.tap(find.byTooltip('清除定时'));
      await tester.pumpAndSettle();
      expect(session.pipelineScheduledOpenAt, isNull);
      expect(
        session.scheduledOpenAt,
        DateTime(today.year, today.month, today.day + 1, 9, 40),
      );
      expect(find.text('立即开始'), findsOneWidget);
      expect(find.text('待开放'), findsNothing);

      // Manual mode keeps its own inline not-open state and recheck action.
      await tester.tap(find.byTooltip('切换抢课方式'));
      await tester.pumpAndSettle();
      await enterMode(tester, '手动抢课');
      expect(
        find.descendant(
          of: find.byType(ManualGrabTab),
          matching: find.text('选课尚未开放'),
        ),
        findsOneWidget,
      );
      expect(find.text('重新检测'), findsOneWidget);
      expect(find.text('设置开放时间'), findsNothing);
      expect(find.text('修改开放时间'), findsNothing);
    },
  );

  testWidgets('窄屏快捷方案可预览、取消和套用，返回后保留分支和草稿', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 560);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    await enterMode(tester, '编排模式');
    await tester.tap(find.text('添加课程').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '课程号或教学班号（如 77101504）'),
      '123',
    );
    await tester.pumpAndSettle();
    Future<void> choose(String option, String action) async {
      await tester.tap(find.text('快捷方案'));
      await tester.pumpAndSettle();
      final entry = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(option),
      );
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(action),
        ),
      );
      await tester.pumpAndSettle();
    }

    await choose('首选与备选', '取消');
    expect(find.text('分批按顺序'), findsOneWidget);
    await choose('首选与备选', '套用方案');
    expect(find.text('前面没抢到，再抢'), findsOneWidget);
    expect(find.text('按结果'), findsNothing);
    expect(find.text('抢到 1 门就行'), findsNothing);
    expect(find.text('123'), findsOneWidget);
    await tester.tap(find.byTooltip('切换抢课方式'));
    await tester.pumpAndSettle();
    await enterMode(tester, '编排模式');
    expect(find.text('首选与备选'), findsOneWidget);
    expect(find.text('前面没抢到，再抢'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'small staged workspace remains scrollable with the banner and keyboard',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 560);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      session.markSelectionNotOpen();
      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      await enterMode(tester, '编排模式');
      expect(find.text('执行设置'), findsNothing);
      expect(find.text('100 ms'), findsOneWidget);
      await tester.tap(find.text('添加课程').first);
      await tester.pumpAndSettle();
      for (final id in ['101', '102']) {
        await tester.enterText(
          find.widgetWithText(TextField, '课程号或教学班号（如 77101504）'),
          id,
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('全都要抢'), findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 310);
      await tester.pumpAndSettle();
      final action = find.text('开始抢课');
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the app follows system brightness changes', (tester) async {
    final platform = tester.platformDispatcher;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    platform.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(const MyApp());
    Brightness brightness() =>
        Theme.of(tester.element(find.byType(Scaffold))).brightness;
    expect(brightness(), Brightness.light);
    platform.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);
  });

  testWidgets(
    'desktop log panel starts collapsed, toggles cleanly, and shows error badge',
    (tester) async {
      addTearDown(logStore.clear);
      logStore.clear();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();

      // Collapsed by default on desktop.
      expect(find.byType(ImprovedLogPanel), findsNothing);
      final toggle = find.byTooltip('展开日志');
      expect(toggle, findsOneWidget);
      final logBadge = find.descendant(
        of: toggle,
        matching: find.byType(Badge),
      );
      expect(tester.widget<Badge>(logBadge).isLabelVisible, isFalse);

      // An ERROR entry while collapsed reveals the badge dot.
      logStore.error('boom');
      await tester.pumpAndSettle();
      expect(tester.widget<Badge>(logBadge).isLabelVisible, isTrue);

      // Opening the log panel clears the badge and displays the panel.
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byType(ImprovedLogPanel), findsOneWidget);
      expect(find.byTooltip('收起日志'), findsNWidgets(2));

      // Closing from the panel header collapses it again without a stale badge.
      await tester.tap(find.byTooltip('收起日志').last);
      await tester.pumpAndSettle();
      expect(find.byType(ImprovedLogPanel), findsNothing);
      expect(tester.widget<Badge>(logBadge).isLabelVisible, isFalse);
    },
  );

  testWidgets(
    'desktop falls back cleanly when log sidebar squeezes workspace',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(820, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      await enterMode(tester, '自动抢课');
      await tester.tap(find.byTooltip('展开日志'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('设置'), findsOneWidget);
      expect(find.byType(SegmentedButton<int>), findsNothing);
      expect(find.byType(ManualGrabTab), findsNothing);
      expect(find.text('暂无任务'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop login page starts without log panel and toggles it from footer',
    (tester) async {
      session.logout();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();

      expect(find.byType(ImprovedLogPanel), findsNothing);
      expect(find.text('日志'), findsOneWidget);

      await tester.tap(find.text('日志'));
      await tester.pumpAndSettle();
      expect(find.byType(ImprovedLogPanel), findsOneWidget);
      expect(find.text('收起日志'), findsOneWidget);
    },
  );

  testWidgets('mobile switches modes only through the picker', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    session.attachClient('tester', _CourseClient()..closed = false);
    addTearDown(courseLibrary.clearRecentSearches);
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    await enterMode(tester, '手动抢课');
    await tester.enterText(find.widgetWithText(TextField, '课程号或教学班号'), '123');
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('加入队列'), findsNothing);
    expect(find.text('抢课'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    for (final mode in ['自动抢课', '编排模式']) {
      expect(find.text('选择抢课方式'), findsOneWidget);
      await enterMode(tester, mode);
      expect(find.text('去查课'), findsNothing);
      expect(find.byTooltip('打开查课'), findsNothing);
      expect(find.byType(ManualGrabTab), findsNothing);
      expect(find.text('123-1'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    await enterMode(tester, '手动抢课');
    expect(find.text('最近搜索'), findsOneWidget);
  });

  testWidgets('settings switches and persists appearance theme mode', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('elytra-theme-');
    final previousDir = themeSettings.directory;
    themeSettings.directory = () async => dir;
    addTearDown(() async {
      await themeSettings.save(ThemeMode.system);
      themeSettings.directory = previousDir;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    Future<void> waitForSave() async {
      for (var i = 0; i < 50 && themeSettings.saving; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(themeSettings.saving, isFalse);
      await tester.pumpAndSettle();
    }

    final platform = tester.platformDispatcher;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    platform.platformBrightnessTestValue = Brightness.dark;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    Brightness brightness() =>
        Theme.of(tester.element(find.byType(Scaffold))).brightness;
    expect(brightness(), Brightness.dark);

    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('浅色'));
    await waitForSave();
    expect(brightness(), Brightness.light);
    expect(themeSettings.mode, ThemeMode.light);

    final restored = ThemeSettings(directory: () async => dir);
    addTearDown(restored.dispose);
    await tester.runAsync(restored.load);
    expect(restored.mode, ThemeMode.light);

    await tester.tap(find.text('跟随系统'));
    await waitForSave();
    expect(brightness(), Brightness.dark);
  });

  testWidgets('ultra-narrow manual mode shows recheck without top banner', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(300, 620);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    session.markSelectionNotOpen();

    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();

    expect(find.text('选课尚未开放'), findsNothing);
    expect(find.text('重新检测'), findsNothing);

    await enterMode(tester, '手动抢课');
    expect(find.text('选课尚未开放'), findsOneWidget);
    expect(find.text('重新检测'), findsOneWidget);
    expect(find.text('设置开放时间'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android landscape log panel header fits without overflow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1097, 617);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    for (final width in [350.0, 280.0]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: width,
                child: ImprovedLogPanel(showDivider: false, onClose: () {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('分享'), findsOneWidget);
      expect(find.byTooltip('导出'), findsNothing);
      expect(find.byTooltip('收起日志'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('mobile AppBar shows web window shortcut when webLogin is open', (
    tester,
  ) async {
    addTearDown(() => webLogin.isOpen.value = false);
    webLogin.isOpen.value = false;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 820);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    expect(find.byTooltip('显示教务窗口'), findsNothing);

    webLogin.isOpen.value = true;
    await tester.pumpAndSettle();
    expect(find.byTooltip('显示教务窗口'), findsOneWidget);

    webLogin.isOpen.value = false;
    await tester.pumpAndSettle();
    expect(find.byTooltip('显示教务窗口'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile AppBar renders compact CSVPN badge and scoped account updates', (
    tester,
  ) async {
    addTearDown(session.logout);
    session.attachClient('202311294460', _OfflineClient(), csvpn: true);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(384, 820);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    var accountNotifications = 0;
    void onAccount() => accountNotifications++;
    session.accountListenable.addListener(onAccount);
    addTearDown(() => session.accountListenable.removeListener(onAccount));

    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();

    expect(find.text('CSVPN'), findsOneWidget);
    expect(find.text('202311294460'), findsOneWidget);
    expect(find.textContaining('（CSVPN）'), findsNothing);

    // Non-account session updates must not trigger shell-level account rebuilds.
    session.markSelectionNotOpen();
    session.setScheduledOpenAt(DateTime.now().add(const Duration(hours: 1)));
    session.markSelectionOpen();
    expect(accountNotifications, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'CSVPN 后台定时检测到过期后弹窗提示，用户重登后完整恢复自动抢课与编排队列',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final client = _ExpiringCheckClient(account: '20260001');
      session.attachClient('20260001', client, csvpn: true);

      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();

      // Configure auto-grab queue: add course with teacher filter, switch strategy/interval & schedule.
      await enterMode(tester, '自动抢课');
      await tester.tap(find.text('并行 · 100 ms'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('顺序'));
      await tester.enterText(find.widgetWithText(TextField, '重试间隔'), '300');
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加课程'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '课程号或教学班号（如 77101504）'),
        '77101504',
      );
      await tester.tap(find.byTooltip('按教师或上课时间筛选教学班'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '教师（可选）'), '张老师');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '添加'));
      await tester.pumpAndSettle();

      final targetTime = DateTime.now().add(const Duration(hours: 2));
      session.setScheduledOpenAt(targetTime);
      await tester.pumpAndSettle();

      // Configure pipeline queue: fallback template + tasks across 2 stages.
      await tester.tap(find.byTooltip('切换抢课方式'));
      await tester.pumpAndSettle();
      await enterMode(tester, '编排模式');
      await tester.tap(find.text('添加课程').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '课程号或教学班号（如 77101504）'),
        '88001',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加课程').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '课程号或教学班号（如 77101504）'),
        '88002',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.text('无论结果，接着抢'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('前面没抢到，再抢'));
      await tester.pumpAndSettle();

      // Background expiry check runs after 3 minutes and detects expired CSVPN session.
      final checksBefore = client.checkCalls;
      client.expired = true;
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();

      expect(client.checkCalls, checksBefore + 1);
      expect(session.sessionExpired, isTrue);
      expect(find.text('登录已过期'), findsOneWidget);
      expect(find.text('CSVPN 或教务登录已失效，请重新登录'), findsOneWidget);
      expect(find.textContaining('已保存当前的抢课队列与编排'), findsOneWidget);

      // Dismissing with "稍后" keeps workspace visible and shows persistent expiry banner.
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
      expect(find.text('登录已过期'), findsNothing);
      expect(find.textContaining('CSVPN 或教务登录已失效'), findsOneWidget);
      expect(find.text('88001'), findsOneWidget);
      expect(find.byTooltip('会话已过期 · 请重新登录'), findsOneWidget);

      // Clicking "重新登录" in banner returns to LoginPage.
      await tester.tap(find.text('重新登录'));
      await tester.pumpAndSettle();
      expect(find.text('选择学校'), findsOneWidget);
      expect(session.isLoggedIn, isFalse);

      // After re-login, both auto-grab queue and pipeline编排 are restored intact.
      session.attachClient(
        '20260001',
        _ExpiringCheckClient(account: '20260001'),
        csvpn: true,
      );
      await tester.pumpAndSettle();
      expect(find.text('选择抢课方式'), findsOneWidget);

      await enterMode(tester, '自动抢课');
      expect(find.text('77101504'), findsOneWidget);
      expect(find.text('筛教师：张老师'), findsOneWidget);
      expect(find.text('顺序 · 300 ms'), findsOneWidget);
      expect(session.scheduledOpenAt, targetTime);

      await tester.tap(find.byTooltip('切换抢课方式'));
      await tester.pumpAndSettle();
      await enterMode(tester, '编排模式');
      expect(find.text('88001'), findsOneWidget);
      expect(find.text('88002'), findsOneWidget);
      expect(find.text('前面没抢到，再抢'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('窄屏过期弹窗与顶部横幅无溢出，点击弹窗重新登录直接回到登录页', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 620);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final client = _ExpiringCheckClient(account: '20260001');
    session.attachClient('20260001', client);
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();

    // Background expiry check expires non-password session on mobile.
    client.expired = true;
    await tester.pump(const Duration(minutes: 3));
    await tester.pumpAndSettle();

    expect(find.text('登录已过期'), findsOneWidget);
    expect(find.text('登录已失效，请重新登录'), findsOneWidget);

    // Dismissing shows compact top banner cleanly without overflow on 320px width.
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(find.textContaining('队列与编排已保存'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Triggering promptReLogin re-opens dialog; tapping "重新登录" logs out to LoginPage.
    session.promptReLogin();
    await tester.pumpAndSettle();
    expect(find.text('登录已过期'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('重新登录'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('选择学校'), findsOneWidget);
    expect(session.isLoggedIn, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页可切换并持久化后台会话检测间隔，实时生效并在日志中体现', (tester) async {
    final dir = Directory.systemTemp.createTempSync('elytra-session-check-');
    final previousDir = sessionCheckSettings.directory;
    sessionCheckSettings.directory = () async => dir;
    addTearDown(() async {
      await sessionCheckSettings.save(kDefaultSessionCheckMinutes);
      sessionCheckSettings.directory = previousDir;
      logStore.clear();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    logStore.clear();

    Future<void> waitForSave() async {
      for (var i = 0; i < 50 && sessionCheckSettings.saving; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(sessionCheckSettings.saving, isFalse);
      await tester.pumpAndSettle();
    }

    final client = _ExpiringCheckClient(account: '20260001');
    session.attachClient('20260001', client);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('会话自动检测'), findsOneWidget);
    for (final minutes in kSessionCheckIntervalMinutes) {
      expect(find.text('$minutes 分钟'), findsOneWidget);
    }

    await tester.tap(find.text('1 分钟'));
    await waitForSave();
    expect(sessionCheckSettings.minutes, 1);
    expect(session.monitorInterval, const Duration(minutes: 1));

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    // Wait 1 minute and verify check executes and appears in the log panel.
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(client.checkCalls, 1);

    await tester.tap(find.byTooltip('展开日志'));
    await tester.pumpAndSettle();
    expect(
      logStore.visible.any(
        (e) =>
            e.target == 'session' &&
            e.message.contains('后台会话检测间隔已更新：每 1 分钟一次'),
      ),
      isTrue,
    );
    expect(
      logStore.visible.any(
        (e) =>
            e.target == 'session' &&
            e.message.contains('后台会话检测：登录有效（账号 20260001）'),
      ),
      isTrue,
    );

    // Narrow mobile settings page renders all 4 interval chips without overflow.
    tester.view.physicalSize = const Size(320, 560);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('10 分钟'));
    await tester.pumpAndSettle();
    expect(find.text('10 分钟').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手动抢课在后台自动重登或提交触发自动重登后清空旧结果，避免跨会话提交', (
    tester,
  ) async {
    final initial = _ManualReloginClient();
    final created = <_ManualReloginClient>[];
    final api = AppSession(
      SelectionSettings(),
      createClient: ({required backend}) async {
        final next = _ManualReloginClient();
        created.add(next);
        return next;
      },
      keepAliveInterval: Duration.zero,
      expiryCheckInterval: Duration.zero,
    );
    addTearDown(api.dispose);
    const creds = (
      backendUrl: 'http://jw.lingnan.edu.cn',
      username: '20260001',
      password: 'secret',
    );
    api.attachClient(creds.username, initial, passwordCredentials: creds);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ManualGrabTab(appSession: api)),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Search course in initial session.
    await tester.enterText(find.widgetWithText(TextField, '课程号或教学班号'), '123');
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('陈老师'), findsOneWidget);

    // 2. Background auto-relogin replaces session -> stale list clears immediately while keeping input.
    initial.expired = true;
    await api.checkBackgroundSession();
    await tester.pumpAndSettle();
    expect(created, hasLength(1));
    expect(find.text('陈老师'), findsNothing);
    expect(find.textContaining('旧搜索结果已清空，请重新搜索'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.widgetWithText(TextField, '课程号或教学班号')).controller!.text,
      '123',
    );

    // 3. Re-search on new session, then expire right before tapping "抢课".
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('陈老师'), findsOneWidget);

    created.last.expired = true;
    await tester.tap(find.widgetWithText(FilledButton, '抢课'));
    await tester.pumpAndSettle();

    // Auto-relogin succeeded with a 2nd fresh client, did NOT submit stale doId, and cleared results.
    expect(created, hasLength(2));
    expect(created.last.selectCalls, 0);
    expect(find.text('陈老师'), findsNothing);
    expect(find.textContaining('旧搜索结果已清空，请重新搜索'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CSVPN 过期后自动清理已保存旧 Cookie，重登时不再试探过期会话', (
    tester,
  ) async {
    const memory = LoginMemory(csvpnEndpoint);
    await memory.setRememberBrowser(true);
    await memory.saveWebCookie('wengine_vpn_ticketcsvpn_lingnan_edu_cn=stale');
    expect(await memory.readWebCookie(), isNotNull);

    final client = _ExpiringCheckClient(account: '20260001')..expired = true;
    session.attachClient(
      '20260001',
      client,
      csvpn: true,
      webCookieEndpoint: csvpnEndpoint,
    );

    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();

    await tester.pump(const Duration(minutes: 3));
    await tester.pumpAndSettle();

    expect(session.sessionExpired, isTrue);
    expect(await memory.readWebCookie(), isNull);
    expect(await memory.rememberBrowser(), isTrue);
  });
}
