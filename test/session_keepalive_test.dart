import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lnu_elytra/models/endpoint.dart';
import 'package:lnu_elytra/services/background_keep_alive.dart';
import 'package:lnu_elytra/services/log_store.dart';
import 'package:lnu_elytra/services/power_events.dart';
import 'package:lnu_elytra/services/selection_settings.dart';
import 'package:lnu_elytra/services/session.dart';
import 'package:lnu_elytra/services/session_check_settings.dart';
import 'package:lnu_elytra/src/rust/third_party/lnu_elytra.dart';
import 'package:lnu_elytra/src/rust/third_party/lnu_elytra/flutter.dart';
import 'package:lnu_elytra/views/home/auto_grab/auto_grab_controller.dart';

const _sampleCourse = Course(
  xkkzId: 'round-1',
  kchId: '77101504',
  kcmc: '数据结构',
  cxbj: '0',
  xxkbj: '0',
  jxb: [Jxb(jxbId: '01', doId: 'do-1', jsxx: '张老师', sksj: '星期一第1节')],
);

const _okResponse = SelectCourseResponse(flag: '1');

class _MockClient extends Fake implements FClient {
  _MockClient({
    this.account = '20260001',
    this.expired = false,
    this.loginError,
    this.checkError,
    this.initError,
  });

  final String account;
  bool expired;
  Object? loginError;
  Object? checkError;
  Object? initError;

  int loginCalls = 0;
  int checkCalls = 0;
  int initCalls = 0;
  final fetchCalls = <String>[];
  final selectCalls = <String>[];
  Completer<void>? loginGate;

  @override
  Future<String> login({
    required String username,
    required String password,
  }) async {
    loginCalls++;
    if (loginGate != null) await loginGate!.future;
    if (loginError != null) throw loginError!;
    expired = false;
    return username;
  }

  @override
  Future<String> checkLogin() async {
    checkCalls++;
    if (checkError != null) throw checkError!;
    if (expired) {
      throw const FError(kind: FErrorKind.loginFailed, error: 'expired');
    }
    return account;
  }

  @override
  Future<void> init() async {
    initCalls++;
    if (initError != null) throw initError!;
    if (expired) {
      throw const FError(kind: FErrorKind.loginFailed, error: 'expired');
    }
  }

  @override
  Future<Course> fetchCourse({required String q}) async {
    fetchCalls.add(q);
    if (expired) {
      throw const FError(kind: FErrorKind.loginFailed, error: 'expired');
    }
    return _sampleCourse;
  }

  @override
  Future<SelectCourseResponse> selectCourseJk({
    required Course course,
    required String courseDoId,
  }) async {
    selectCalls.add(courseDoId);
    if (expired) {
      throw const FError(kind: FErrorKind.loginFailed, error: 'expired');
    }
    return _okResponse;
  }
}

void main() {
  const creds = (
    backendUrl: 'http://jw.lingnan.edu.cn',
    username: '20260001',
    password: 'secret',
  );

  testWidgets('账号密码登录后台定时保活，发现过期自动重登且不改变会话标识', (tester) async {
    final initial = _MockClient();
    final created = <_MockClient>[];
    final backends = <String>[];
    final api = AppSession(
      SelectionSettings(),
      createClient: ({required backend}) async {
        backends.add(backend);
        final next = _MockClient();
        created.add(next);
        return next;
      },
      keepAliveInterval: const Duration(minutes: 3),
    );
    addTearDown(api.dispose);

    api.retainMonitor();
    api.attachClient(creds.username, initial, passwordCredentials: creds);
    final originalToken = api.sessionToken;
    expect(api.canAutoRelogin, isTrue);

    // First tick: session still alive -> keep-alive check succeeds without relogin.
    await tester.pump(const Duration(minutes: 3));
    expect(initial.checkCalls, 1);
    expect(created, isEmpty);
    expect(api.sessionExpired, isFalse);

    // Second tick: session expired -> silently re-logins with a fresh client.
    initial.expired = true;
    await tester.pump(const Duration(minutes: 3));
    await tester.pump();
    expect(initial.checkCalls, 2);
    expect(backends, [creds.backendUrl]);
    expect(created, hasLength(1));
    expect(created.single.loginCalls, 1);
    expect(created.single.checkCalls, 1);
    expect(api.client, same(created.single));
    expect(api.sessionToken, same(originalToken));
    expect(api.sessionExpired, isFalse);
    expect(api.expiryNoticeListenable.value, isNull);
    api.releaseMonitor();
  });

  test('并发请求同时触发过期时，账号密码模式只重登一次并透明重试全部请求', () async {
    final initial = _MockClient();
    final created = <_MockClient>[];
    final reloginGate = Completer<void>();
    final api = AppSession(
      SelectionSettings(),
      createClient: ({required backend}) async {
        final next = _MockClient()..loginGate = reloginGate;
        created.add(next);
        return next;
      },
      keepAliveInterval: Duration.zero,
    );
    addTearDown(api.dispose);

    api.attachClient(creds.username, initial, passwordCredentials: creds);
    await api.ensureInit();
    expect(initial.initCalls, 1);

    // Expire client before 3 concurrent course queries.
    initial.expired = true;
    final futures = Future.wait([
      api.fetchCourses('A'),
      api.fetchCourses('B'),
      api.fetchCourses('C'),
    ]);

    // Let all 3 fail on the expired client and coalesce onto the single relogin.
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(created, hasLength(1));
    expect(created.single.loginCalls, 1);

    reloginGate.complete();
    final results = await futures;
    expect(results, hasLength(3));
    expect(created, hasLength(1));
    expect(created.single.initCalls, 1);
    expect(created.single.fetchCalls, containsAll(['A', 'B', 'C']));
    expect(api.sessionExpired, isFalse);
  });

  test('账号密码模式选课提交时失效会自动重登并重新初始化后重试提交', () async {
    final initial = _MockClient();
    final created = <_MockClient>[];
    final api = AppSession(
      SelectionSettings(),
      createClient: ({required backend}) async {
        final next = _MockClient();
        created.add(next);
        return next;
      },
      keepAliveInterval: Duration.zero,
    );
    addTearDown(api.dispose);

    api.attachClient(creds.username, initial, passwordCredentials: creds);
    await api.ensureInit();

    initial.expired = true;
    final response = await api.selectCourse(
      course: _sampleCourse,
      courseDoId: 'do-1',
    );
    expect(response.flag, '1');
    expect(created, hasLength(1));
    expect(created.single.loginCalls, 1);
    expect(created.single.initCalls, 1);
    expect(created.single.selectCalls, ['do-1']);
    expect(api.sessionExpired, isFalse);
  });

  test('自动重登遇到临时网络错误不标记过期，网络恢复后可再次自动重登', () async {
    final initial = _MockClient(expired: true);
    var failNetwork = true;
    final created = <_MockClient>[];
    final api = AppSession(
      SelectionSettings(),
      createClient: ({required backend}) async {
        final next = _MockClient(
          loginError: failNetwork
              ? const FError(kind: FErrorKind.reqwest, error: 'timeout')
              : null,
        );
        created.add(next);
        return next;
      },
      keepAliveInterval: Duration.zero,
    );
    addTearDown(api.dispose);

    api.attachClient(creds.username, initial, passwordCredentials: creds);

    await expectLater(
      api.fetchCourses('A'),
      throwsA(
        isA<FError>().having((e) => e.kind, 'kind', FErrorKind.reqwest),
      ),
    );
    expect(api.sessionExpired, isFalse);
    expect(api.expiryNoticeListenable.value, isNull);

    failNetwork = false;
    final course = await api.fetchCourses('A');
    expect(course.kchId, _sampleCourse.kchId);
    expect(created, hasLength(2));
    expect(api.sessionExpired, isFalse);
  });

  test('自动重登认证失败或重登后仍失效会标记过期并弹出提示，不死循环', () async {
    final initial = _MockClient(expired: true);
    final api = AppSession(
      SelectionSettings(),
      createClient: ({required backend}) async => _MockClient(
        loginError: const FError(
          kind: FErrorKind.loginFailed,
          error: 'password changed',
        ),
      ),
      keepAliveInterval: Duration.zero,
    );
    addTearDown(api.dispose);

    api.attachClient(creds.username, initial, passwordCredentials: creds);

    await expectLater(
      api.fetchCourses('A'),
      throwsA(
        isA<FError>().having((e) => e.kind, 'kind', FErrorKind.loginFailed),
      ),
    );
    expect(api.sessionExpired, isTrue);
    expect(api.expiryNoticeListenable.value?.autoReloginFailed, isTrue);

    // Separate session: login succeeds, but fresh client still gets loginFailed on retry.
    var createdCount = 0;
    final loopGuardApi = AppSession(
      SelectionSettings(),
      createClient: ({required backend}) async {
        createdCount++;
        return _MockClient(
          initError: const FError(
            kind: FErrorKind.loginFailed,
            error: 'still rejected',
          ),
        );
      },
      keepAliveInterval: Duration.zero,
    );
    addTearDown(loopGuardApi.dispose);

    loopGuardApi.attachClient(
      creds.username,
      _MockClient(expired: true),
      passwordCredentials: creds,
    );
    await expectLater(
      loopGuardApi.fetchCourses('A'),
      throwsA(
        isA<FError>().having((e) => e.kind, 'kind', FErrorKind.loginFailed),
      ),
    );
    expect(createdCount, 1);
    expect(loopGuardApi.sessionExpired, isTrue);
    expect(
      loopGuardApi.expiryNoticeListenable.value?.autoReloginFailed,
      isTrue,
    );
  });

  testWidgets('CSVPN 和 Cookie 登录不自动重登，但后台定时检测过期会发出弹窗通知且忽略临时断网', (
    tester,
  ) async {
    var createdCount = 0;
    final api = AppSession(
      SelectionSettings(),
      createClient: ({required backend}) async {
        createdCount++;
        return _MockClient();
      },
      expiryCheckInterval: const Duration(minutes: 2),
    );
    addTearDown(api.dispose);

    // 1. Cookie / non-CSVPN login: transient network error does not expire session.
    api.retainMonitor();
    final cookieClient = _MockClient(
      checkError: const FError(kind: FErrorKind.reqwest, error: 'offline'),
    );
    api.attachClient('20260001', cookieClient);
    expect(api.canAutoRelogin, isFalse);

    await tester.pump(const Duration(minutes: 2));
    expect(cookieClient.checkCalls, 1);
    expect(api.sessionExpired, isFalse);
    expect(createdCount, 0);

    // Next tick: server says loginFailed -> marks expired and stops polling.
    cookieClient.checkError = null;
    cookieClient.expired = true;
    await tester.pump(const Duration(minutes: 2));
    expect(cookieClient.checkCalls, 2);
    expect(api.sessionExpired, isTrue);
    expect(api.expiryNoticeListenable.value?.autoReloginFailed, isFalse);
    expect(api.expiryNoticeListenable.value?.message, '登录已失效，请重新登录');
    expect(createdCount, 0);

    // Monitor timer stopped after expiration.
    await tester.pump(const Duration(minutes: 6));
    expect(cookieClient.checkCalls, 2);

    // 2. CSVPN login: account mismatch in background check triggers CSVPN expiry notice.
    final csvpnClient = _MockClient(account: 'other-account');
    api.attachClient('20260001', csvpnClient, csvpn: true);
    expect(api.canAutoRelogin, isFalse);
    await tester.pump(const Duration(minutes: 2));
    expect(api.sessionExpired, isTrue);
    expect(api.expiryNoticeListenable.value?.message, 'CSVPN 或教务登录已失效，请重新登录');
    expect(createdCount, 0);
    api.releaseMonitor();
  });

  test('恢复前台时仅在距上次检测超过阈值后触发后台检测', () async {
    var now = DateTime(2027, 1, 1, 12, 0, 0);
    final client = _MockClient();
    final api = AppSession(
      SelectionSettings(),
      keepAliveInterval: Duration.zero,
      expiryCheckInterval: Duration.zero,
      resumeCheckMinGap: const Duration(seconds: 30),
      clock: () => now,
    );
    addTearDown(api.dispose);

    api.attachClient('20260001', client);
    now = now.add(const Duration(seconds: 15));
    await api.checkBackgroundSessionIfStale();
    expect(client.checkCalls, 0);

    now = now.add(const Duration(seconds: 20));
    client.expired = true;
    await api.checkBackgroundSessionIfStale();
    expect(client.checkCalls, 1);
    expect(api.sessionExpired, isTrue);
  });

  testWidgets('账号密码模式等待定时开抢期间后台自动重登不会打断定时触发', (tester) async {
    final initial = _MockClient();
    final created = <_MockClient>[];
    final api = AppSession(
      SelectionSettings(),
      createClient: ({required backend}) async {
        final next = _MockClient();
        created.add(next);
        return next;
      },
      keepAliveInterval: const Duration(minutes: 3),
    );
    final controller = AutoGrabController(api);
    addTearDown(() {
      controller.dispose();
      api.dispose();
    });

    api.retainMonitor();
    api.attachClient(creds.username, initial, passwordCredentials: creds);
    controller.add('01');
    controller.scheduleStart(
      startAt: DateTime.now().add(const Duration(minutes: 5)),
      strategy: GrabStrategy.parallel,
      retryIntervalMs: 100,
    );

    // At 3 minutes, background keep-alive detects expiry and swaps to a fresh client.
    initial.expired = true;
    await tester.pump(const Duration(minutes: 3));
    await tester.pump();
    expect(created, hasLength(1));
    expect(controller.waitingForSchedule, isTrue);

    // At 5 minutes, scheduled grab still launches and succeeds on the new client.
    await tester.pump(const Duration(minutes: 2));
    await tester.pump();
    expect(created.single.fetchCalls, ['01']);
    expect(created.single.selectCalls, ['do-1']);
    expect(controller.tasks.single.status, KeywordStatus.success);
    api.releaseMonitor();
  });

  test('SessionCheckSettings 支持持久化、加载与非法值兜底', () async {
    final dir = await Directory.systemTemp.createTemp('elytra-check-interval-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final settings = SessionCheckSettings(directory: () async => dir);
    addTearDown(settings.dispose);
    expect(settings.minutes, kDefaultSessionCheckMinutes);

    await settings.save(1);
    expect(settings.minutes, 1);

    final reloaded = SessionCheckSettings(directory: () async => dir);
    addTearDown(reloaded.dispose);
    await reloaded.load();
    expect(reloaded.minutes, 1);

    // Corrupt setting file is safely ignored on load.
    final file = File('${dir.path}/session-check-interval.txt');
    await file.writeAsString('999');
    final fallback = SessionCheckSettings(directory: () async => dir);
    addTearDown(fallback.dispose);
    await fallback.load();
    expect(fallback.minutes, kDefaultSessionCheckMinutes);
  });

  testWidgets('后台会话检测动态改间隔实时生效，并在日志中完整体现', (tester) async {
    logStore.clear();
    addTearDown(logStore.clear);

    final dir = Directory.systemTemp.createTempSync('elytra-check-live-');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final settings = SessionCheckSettings(directory: () async => dir);
    addTearDown(settings.dispose);

    final client = _MockClient(account: '20260001');
    final api = AppSession(
      SelectionSettings(),
      checkSettings: settings,
      createClient: ({required backend}) async => _MockClient(),
    );
    addTearDown(api.dispose);

    api.retainMonitor();
    api.attachClient(creds.username, client, passwordCredentials: creds);

    expect(
      logStore.visible.any(
        (e) =>
            e.target == 'session' &&
            e.message.contains('已启动后台会话保活与检测（每 3 分钟一次'),
      ),
      isTrue,
    );

    // Switch check interval to 1 minute in FakeAsync zone -> reschedules timer immediately.
    final saveFuture = settings.save(1);
    for (var i = 0; i < 50 && settings.saving; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await saveFuture;
    expect(settings.minutes, 1);
    expect(api.monitorInterval, const Duration(minutes: 1));
    expect(
      logStore.visible.any(
        (e) =>
            e.target == 'session' &&
            e.message.contains('后台会话检测间隔已更新：每 1 分钟一次'),
      ),
      isTrue,
    );

    // After 1 minute, keep-alive check executes and writes INFO log.
    await tester.pump(const Duration(minutes: 1));
    expect(client.checkCalls, 1);
    expect(
      logStore.visible.any(
        (e) =>
            e.target == 'session' &&
            e.level == 2 &&
            e.message.contains('后台会话检测：登录有效（账号 20260001，已保活）'),
      ),
      isTrue,
    );

    // Transient network error logs at WARN without triggering error badge.
    client.checkError = const FError(kind: FErrorKind.reqwest, error: 'timeout');
    await tester.pump(const Duration(minutes: 1));
    expect(
      logStore.visible.any(
        (e) =>
            e.target == 'session' &&
            e.level == 3 &&
            e.message.contains('后台会话检测：网络异常，稍后重试'),
      ),
      isTrue,
    );
    expect(logStore.hasErrors, isFalse);

    api.releaseMonitor();
  });

  test('CSVPN 与网页登录过期时自动清理失效 Cookie，正常退出不清理', () async {
    logStore.clear();
    addTearDown(logStore.clear);
    final forgotten = <Endpoint>[];
    final api = AppSession(
      SelectionSettings(),
      forgetWebCookie: (endpoint) async => forgotten.add(endpoint),
      keepAliveInterval: Duration.zero,
      expiryCheckInterval: Duration.zero,
    );
    addTearDown(api.dispose);

    // Manual logout keeps saved cookie for next quick restore.
    api.attachClient(
      '20260001',
      _MockClient(),
      csvpn: true,
      webCookieEndpoint: csvpnEndpoint,
    );
    api.logout();
    await Future<void>.delayed(Duration.zero);
    expect(forgotten, isEmpty);

    // Expiration clears the saved cookie immediately.
    api.attachClient(
      '20260001',
      _MockClient(expired: true),
      csvpn: true,
      webCookieEndpoint: csvpnEndpoint,
    );
    await api.checkBackgroundSession();
    await Future<void>.delayed(Duration.zero);
    expect(api.sessionExpired, isTrue);
    expect(forgotten, [csvpnEndpoint]);
    expect(
      logStore.visible.any(
        (e) => e.target == 'session' && e.message.contains('已清理失效的网页登录会话缓存'),
      ),
      isTrue,
    );
  });

  testWidgets('系统休眠唤醒立即补检，合并重复唤醒事件，且网络未恢复时短延迟补检一次', (
    tester,
  ) async {
    logStore.clear();
    addTearDown(logStore.clear);
    var now = DateTime(2027, 1, 1, 8, 0, 0);
    final initial = _MockClient(
      checkError: const FError(kind: FErrorKind.reqwest, error: 'wifi waking'),
    );
    final created = <_MockClient>[];
    final api = AppSession(
      SelectionSettings(),
      createClient: ({required backend}) async {
        final next = _MockClient();
        created.add(next);
        return next;
      },
      keepAliveInterval: const Duration(minutes: 10),
      wakeCheckCooldown: const Duration(seconds: 5),
      wakeRetryDelay: const Duration(seconds: 5),
      clock: () => now,
    );
    addTearDown(api.dispose);

    api.retainMonitor();
    api.attachClient(creds.username, initial, passwordCredentials: creds);

    // Two wake events 1 second apart coalesce into one wake check.
    await api.checkBackgroundSessionOnSystemWake();
    now = now.add(const Duration(seconds: 1));
    await api.checkBackgroundSessionOnSystemWake();
    expect(initial.checkCalls, 1);
    expect(
      logStore.visible.any(
        (e) =>
            e.target == 'session' &&
            e.message.contains('后台会话检测（系统唤醒）：网络异常'),
      ),
      isTrue,
    );

    // Wi-Fi reconnects and reports expired session -> 5s wake retry triggers auto-relogin.
    initial.checkError = null;
    initial.expired = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(initial.checkCalls, 2);
    expect(created, hasLength(1));
    expect(api.client, same(created.single));
    expect(api.sessionExpired, isFalse);

    api.releaseMonitor();
  });

  test('selectCourse(retryAfterRelogin: false) 在失效重登后抛出 SessionReloggedInException 且不提交旧班号', () async {
    final initial = _MockClient();
    final created = <_MockClient>[];
    final api = AppSession(
      SelectionSettings(),
      createClient: ({required backend}) async {
        final next = _MockClient();
        created.add(next);
        return next;
      },
      keepAliveInterval: Duration.zero,
    );
    addTearDown(api.dispose);

    api.attachClient(creds.username, initial, passwordCredentials: creds);
    await api.ensureInit();
    final epochBefore = api.clientEpoch;

    initial.expired = true;
    await expectLater(
      api.selectCourse(
        course: _sampleCourse,
        courseDoId: 'stale-do-id',
        retryAfterRelogin: false,
      ),
      throwsA(isA<SessionReloggedInException>()),
    );
    expect(created, hasLength(1));
    expect(created.single.selectCalls, isEmpty);
    expect(api.client, same(created.single));
    expect(api.clientEpoch, greaterThan(epochBefore));
    expect(api.sessionExpired, isFalse);
  });

  testWidgets('BackgroundKeepAlive 在 Android 上按会话、定时和抢课状态同步前台服务并去重', (
    tester,
  ) async {
    const channel = MethodChannel('lnu_elytra/test_keep_alive');
    final calls = <Map<Object?, Object?>>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'sync');
      calls.add(Map<Object?, Object?>.from(call.arguments as Map));
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final keepAlive = BackgroundKeepAlive(
      channel: channel,
      isSupported: () => true,
    );

    keepAlive.updateSession(
      loggedIn: true,
      expired: false,
      autoRelogin: true,
      checkMinutes: 3,
    );
    await keepAlive.flush();
    expect(calls.last['active'], isTrue);
    expect(calls.last['title'], '后台会话保活中');
    expect(calls.last['text'], '每 3 分钟自动保活，失效自动重登');

    // Identical state is deduplicated.
    keepAlive.updateSession(
      loggedIn: true,
      expired: false,
      autoRelogin: true,
      checkMinutes: 3,
    );
    await keepAlive.flush();
    expect(calls, hasLength(1));

    // Scheduled grab upgrades notification copy.
    keepAlive.updateGrabState(running: false, scheduledLabel: '明天 09:00');
    await keepAlive.flush();
    expect(calls.last['title'], '定时抢课等待中');
    expect(calls.last['text'], contains('明天 09:00'));

    // Active grab upgrades copy.
    keepAlive.updateGrabState(running: true, scheduledLabel: null);
    await keepAlive.flush();
    expect(calls.last['title'], '自动抢课进行中');

    // Session expiration stops foreground service & WakeLock immediately.
    keepAlive.updateSession(
      loggedIn: true,
      expired: true,
      autoRelogin: true,
      checkMinutes: 3,
    );
    await keepAlive.flush();
    expect(calls.last['active'], isFalse);
    expect(keepAlive.isActive, isFalse);
  });

  testWidgets('PowerEvents 接收原生系统唤醒回调并正确解绑', (tester) async {
    const channel = MethodChannel('lnu_elytra/test_power');
    final events = PowerEvents(channel: channel, isSupported: () => true);
    var wakes = 0;
    void onWake() => wakes++;

    events.addListener(onWake);
    final messenger = tester.binding.defaultBinaryMessenger;
    final payload = const StandardMethodCodec().encodeMethodCall(
      const MethodCall('resumed'),
    );
    await messenger.handlePlatformMessage(channel.name, payload, (_) {});
    expect(wakes, 1);

    events.removeListener(onWake);
    await messenger.handlePlatformMessage(channel.name, payload, (_) {});
    expect(wakes, 1);
  });
}
