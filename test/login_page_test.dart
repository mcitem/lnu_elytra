import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lnu_elytra/app_theme.dart';
import 'package:lnu_elytra/components/step_transition.dart';
import 'package:lnu_elytra/models/endpoint.dart';
import 'package:lnu_elytra/services/login_memory.dart';
import 'package:lnu_elytra/services/session.dart';
import 'package:lnu_elytra/services/web_login.dart';
import 'package:lnu_elytra/src/rust/third_party/lnu_elytra/flutter.dart';
import 'package:lnu_elytra/views/login/login_page.dart';

class _FakeClient extends Fake implements FClient {
  _FakeClient({this.account = '20260001', this.error});

  final String account;
  final FError? error;
  String? insertedCookies;

  @override
  Future<void> insertCookies({required String cookies}) async {
    insertedCookies = cookies;
  }

  @override
  Future<String> checkLogin() async {
    if (error != null) throw error!;
    return account;
  }
}

class _StubWebLogin extends WebLogin {
  _StubWebLogin({this.openResult});

  WebAccount? restoreResult;
  WebAccount? openResult;
  int restoreCalls = 0;
  int openCalls = 0;

  @override
  bool get supported => true;

  @override
  Future<WebAccount?> restore(
    Endpoint endpoint, {
    required String cookies,
  }) async {
    restoreCalls++;
    return restoreResult;
  }

  @override
  Future<WebAccount?> open(Endpoint endpoint, {bool remember = false}) async {
    openCalls++;
    return openResult;
  }

  @override
  Future<void> close() async {}
}

Future<void> showLogin(
  WidgetTester tester, {
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  WebLogin? webLoginService,
  Size size = const Size(420, 740),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final login = LoginPage(key: UniqueKey(), webLoginService: webLoginService);
  await tester.pumpWidget(
    MaterialApp(
      theme: appTheme(brightness),
      home: Scaffold(
        body: disableAnimations
            ? MediaQuery(
                data: MediaQueryData(size: size, disableAnimations: true),
                child: login,
              )
            : login,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

extension on WidgetTester {
  Future<void> choose(String label) async {
    final target = find.text(label);
    await ensureVisible(target);
    await tap(target);
    await pumpAndSettle();
  }

  Future<void> previousStep() async {
    final target = find.byTooltip('返回上一步');
    await ensureVisible(target);
    await tap(target);
    await pumpAndSettle();
  }

  TextField get firstInput => widget<TextField>(find.byType(TextField).first);
  TextField get lastInput => widget<TextField>(find.byType(TextField).last);
  bool get remembered => widget<Checkbox>(find.byType(Checkbox)).value!;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('login slides in navigation order and ignores exiting steps', (
    tester,
  ) async {
    await showLogin(tester, webLoginService: _StubWebLogin());
    final steps = find.byType(StepTransition);
    final school = find.text('选择学校');
    final method = find.text('选择登录方式');
    double height() => tester.getSize(steps).height;
    double dx(Finder title) {
      final slide = find.ancestor(
        of: title,
        matching: find.byType(SlideTransition),
      );
      return tester.widget<SlideTransition>(slide.first).position.value.dx;
    }

    Finder ignored(Finder title) => find.ancestor(
      of: title,
      matching: find.byWidgetPredicate((w) => w is IgnorePointer && w.ignoring),
    );

    final initialHeight = height();
    await tester.tap(find.text('岭南师范学院'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(dx(method), greaterThan(0));
    expect(dx(school), lessThan(0));
    expect(ignored(school), findsWidgets);
    expect(ignored(method), findsNothing);
    final expanding = height();
    await tester.pumpAndSettle();
    expect(dx(method), 0);
    expect(school, findsNothing);
    final methodHeight = height();
    expect(expanding, inExclusiveRange(initialHeight, methodHeight));

    await tester.tap(find.byTooltip('返回上一步'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(dx(school), lessThan(0));
    expect(dx(method), greaterThan(0));
    expect(ignored(method), findsWidgets);
    expect(ignored(school), findsNothing);
    expect(height(), inExclusiveRange(initialHeight, methodHeight));
    await tester.pumpAndSettle();
    expect(dx(school), 0);
    expect(method, findsNothing);
    expect(height(), initialHeight);
  });

  testWidgets('reduced motion replaces the login step in one frame', (
    tester,
  ) async {
    await showLogin(tester, disableAnimations: true);
    await tester.tap(find.text('岭南师范学院'));
    await tester.pump();
    expect(find.text('选择学校'), findsNothing);
    expect(find.text('选择登录方式').hitTestable(), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(StepTransition),
        matching: find.byType(SlideTransition),
      ),
      findsNothing,
    );
    final height = tester.getSize(find.byType(StepTransition)).height;
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(StepTransition)).height, height);
  });

  testWidgets('small login keeps inputs reachable above the keyboard', (
    tester,
  ) async {
    await showLogin(tester, size: const Size(320, 330));
    await tester.choose('岭南师范学院');
    await tester.choose('账号密码登录');
    final password = find.byType(TextField).last;
    await tester.enterText(password, 'draft');
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    for (final target in [password, find.text('登录')]) {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      expect(target.hitTestable(), findsOneWidget);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('选择登录方式'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('choose a school and method before showing credentials', (
    tester,
  ) async {
    await showLogin(tester);
    expect(find.text('选择学校'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('账号密码登录'), findsNothing);
    await tester.choose('岭南师范学院');
    expect(find.text('选择登录方式'), findsOneWidget);
    expect(find.text('岭南师范学院'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Cookie 登录'), findsOneWidget);
    expect(
      find.text('网页登录'),
      webLogin.supported ? findsOneWidget : findsNothing,
    );
    expect(
      find.text('CSVPN 登录'),
      webLogin.supported ? findsOneWidget : findsNothing,
    );

    await tester.choose('账号密码登录');
    expect(find.text('账号密码登录'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(
      tester.getSize(find.byType(TextField).first).width,
      inInclusiveRange(360, 400),
    );
    expect(tester.lastInput.obscureText, isTrue);
    await tester.choose('登录');
    expect(find.text('请输入账号'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('选择登录方式'), findsOneWidget);
    expect(find.text('请输入账号'), findsNothing);
    await tester.choose('Cookie 登录');
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    await tester.choose('登录');
    expect(find.text('请输入 Cookie'), findsOneWidget);
  });

  testWidgets(
    'drafts survive method changes but never transfer to another school',
    (tester) async {
      await showLogin(tester);
      await tester.choose('岭南师范学院');
      await tester.choose('账号密码登录');
      await tester.enterText(find.byType(TextField).first, 'draft-user');
      await tester.enterText(find.byType(TextField).last, 'draft-password');
      await tester.tap(find.byTooltip('显示密码'));
      await tester.pumpAndSettle();
      expect(tester.lastInput.obscureText, isFalse);
      await tester.previousStep();
      await tester.choose('Cookie 登录');
      await tester.enterText(find.byType(TextField), 'test=draft');
      await tester.previousStep();
      await tester.choose('账号密码登录');
      expect(tester.firstInput.controller!.text, 'draft-user');
      expect(tester.lastInput.controller!.text, 'draft-password');
      expect(tester.lastInput.obscureText, isTrue);
      await tester.previousStep();
      await tester.previousStep();
      await tester.choose('广州商学院');
      expect(find.text('CSVPN 登录'), findsNothing);
      await tester.choose('账号密码登录');
      expect(tester.firstInput.controller!.text, isEmpty);
      expect(tester.lastInput.controller!.text, isEmpty);
      await tester.previousStep();
      await tester.choose('Cookie 登录');
      expect(tester.firstInput.controller!.text, isEmpty);
    },
  );

  testWidgets(
    'saved credentials and browser preferences are isolated by site and method',
    (tester) async {
      final first = LoginMemory(kPresetEndpoints.first);
      final second = LoginMemory(kPresetEndpoints.last);
      await first.save('first-user', 'first-password');
      await second.save('second-user', 'second-password');
      await showLogin(tester);
      await tester.choose('岭南师范学院');
      if (webLogin.supported) {
        await tester.choose('网页登录');
        expect(find.byType(TextField), findsNothing);
        expect(find.text('打开网页登录'), findsOneWidget);
        expect(find.textContaining('将在新窗口打开'), findsNothing);
        expect(tester.remembered, isTrue);
        await tester.choose('记住我');
        expect(await first.rememberBrowser(), isFalse);
        await tester.previousStep();
        await tester.choose('CSVPN 登录');
        expect(find.text('打开 CSVPN 登录'), findsOneWidget);
        expect(find.textContaining('将在新窗口打开'), findsNothing);
        expect(tester.remembered, isTrue);
        await tester.previousStep();
      }
      await tester.choose('账号密码登录');
      expect(tester.remembered, isTrue);
      expect(tester.firstInput.controller!.text, 'first-user');
      await tester.enterText(find.byType(TextField).first, 'other-user');
      expect(tester.lastInput.controller!.text, isEmpty);
      await tester.choose('记住我');
      expect(await first.read(), isNull);
      if (webLogin.supported) expect(await first.rememberBrowser(), isFalse);
      await tester.previousStep();
      await tester.previousStep();
      await tester.choose('广州商学院');
      if (webLogin.supported) {
        await tester.choose('网页登录');
        expect(tester.remembered, isTrue);
        await tester.previousStep();
      }
      await tester.choose('账号密码登录');
      expect(tester.remembered, isTrue);
      expect(tester.firstInput.controller!.text, 'second-user');
      expect(tester.lastInput.controller!.text, 'second-password');
    },
  );

  testWidgets('cancel and confirm a custom server without invoking login', (
    tester,
  ) async {
    await showLogin(tester);
    await tester.choose('自定义地址');
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.choose('取消');
    expect(find.text('选择学校'), findsOneWidget);
    await tester.choose('自定义地址');
    await tester.enterText(find.byType(TextFormField), 'invalid');
    await tester.choose('确认');
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.enterText(
      find.byType(TextFormField),
      'https://example.invalid',
    );
    await tester.choose('确认');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('选择登录方式'), findsOneWidget);
    expect(find.text('CSVPN 登录'), findsNothing);
  });

  testWidgets('cookie login supports default and CSVPN modes without extra entry', (
    tester,
  ) async {
    await showLogin(tester);
    await tester.choose('岭南师范学院');
    expect(find.text('Cookie 登录'), findsOneWidget);
    await tester.choose('Cookie 登录');
    expect(find.text('默认'), findsOneWidget);
    expect(find.text('CSVPN'), findsOneWidget);
    expect(find.text('岭南师范学院（jw.lingnan.edu.cn）'), findsOneWidget);
    await tester.choose('CSVPN');
    expect(find.text('CSVPN（csvpn.lingnan.edu.cn）'), findsOneWidget);
    await tester.previousStep();
    await tester.previousStep();
    await tester.choose('广州商学院');
    await tester.choose('Cookie 登录');
    expect(find.text('默认'), findsNothing);
    expect(find.text('CSVPN'), findsNothing);
  });

  testWidgets('small dark screen scrolls through all three steps', (
    tester,
  ) async {
    await showLogin(
      tester,
      brightness: Brightness.dark,
      size: const Size(320, 330),
    );
    await tester.choose('广州商学院');
    await tester.choose('账号密码登录');
    await tester.choose('登录');
    expect(find.text('请输入账号'), findsOneWidget);
    await tester.previousStep();
    await tester.previousStep();
    expect(find.text('选择学校'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('WebLogin.restore validates cookies and handles expiration', () async {
    final validClient = _FakeClient(account: '20260001');
    final ok = WebLogin(createClient: ({required backend}) async => validClient);
    final restored = await ok.restore(
      lnuEndpoint,
      cookies: 'JSESSIONID=abc; X-LB=1',
    );
    expect(restored?.account, '20260001');
    expect(restored?.cookies, 'JSESSIONID=abc; X-LB=1');
    expect(validClient.insertedCookies, 'JSESSIONID=abc; X-LB=1');

    final expired = WebLogin(
      createClient: ({required backend}) async => _FakeClient(
        error: const FError(kind: FErrorKind.loginFailed, error: 'expired'),
      ),
    );
    expect(
      await expired.restore(lnuEndpoint, cookies: 'JSESSIONID=old'),
      isNull,
    );
  });

  testWidgets(
    'remembered web login saves cookies, restores silently, falls back on expiry, and clears on uncheck',
    (tester) async {
      addTearDown(session.logout);
      const memory = LoginMemory(lnuEndpoint);
      final stub = _StubWebLogin(
        openResult: (
          client: _FakeClient(),
          account: '20260001',
          cookies: 'JSESSIONID=fresh1',
        ),
      );

      // 1. Default-checked remember saves cookie after web login.
      await showLogin(tester, webLoginService: stub);
      await tester.choose('岭南师范学院');
      await tester.choose('网页登录');
      expect(tester.remembered, isTrue);
      await tester.choose('打开网页登录');
      expect(stub.openCalls, 1);
      expect(stub.restoreCalls, 0);
      await tester.choose('确认');
      expect(session.isLoggedIn, isTrue);
      expect(await memory.readWebCookie(), 'JSESSIONID=fresh1');
      session.logout();

      // 2. Re-enter login page -> offers quick restore without launching WebView.
      stub.restoreResult = (
        client: _FakeClient(),
        account: '20260001',
        cookies: 'JSESSIONID=fresh1',
      );
      await showLogin(tester, webLoginService: stub);
      await tester.choose('岭南师范学院');
      await tester.choose('网页登录');
      expect(find.text('继续登录'), findsOneWidget);
      expect(find.text('重新网页登录'), findsOneWidget);
      await tester.choose('继续登录');
      expect(stub.restoreCalls, 1);
      expect(stub.openCalls, 1);
      await tester.choose('确认');
      expect(session.isLoggedIn, isTrue);
      session.logout();

      // 3. Expired cookie falls back to open() and replaces stored cookie.
      stub.restoreResult = null;
      stub.openResult = (
        client: _FakeClient(),
        account: '20260002',
        cookies: 'JSESSIONID=fresh2',
      );
      await showLogin(tester, webLoginService: stub);
      await tester.choose('岭南师范学院');
      await tester.choose('网页登录');
      await tester.choose('继续登录');
      expect(stub.restoreCalls, 2);
      expect(stub.openCalls, 2);
      await tester.choose('确认');
      expect(await memory.readWebCookie(), 'JSESSIONID=fresh2');
      session.logout();

      // 4. Unchecking "记住我" clears both preference and stored web cookie.
      await showLogin(tester, webLoginService: stub);
      await tester.choose('岭南师范学院');
      await tester.choose('网页登录');
      await tester.choose('记住我');
      expect(await memory.rememberBrowser(), isFalse);
      expect(await memory.readWebCookie(), isNull);
      expect(find.text('打开网页登录'), findsOneWidget);
    },
  );

  testWidgets(
    'desktop login uses the same school-then-method step flow',
    (tester) async {
      final lnu = LoginMemory(kPresetEndpoints.first);
      final gcc = LoginMemory(kPresetEndpoints.last);
      await lnu.save('lnu-user', 'lnu-pass');
      await gcc.save('gcc-user', 'gcc-pass');

      await showLogin(tester, size: const Size(1000, 700));
      // Step 1: choose school first (no inline dropdown or credential fields).
      expect(find.text('选择学校'), findsOneWidget);
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(find.byType(TextField), findsNothing);

      // Step 2: choose login method for the selected school.
      await tester.choose('岭南师范学院');
      expect(find.text('选择登录方式'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);

      // Step 3: credentials load saved values for that school.
      await tester.choose('账号密码登录');
      expect(tester.firstInput.controller!.text, 'lnu-user');
      expect(tester.lastInput.controller!.text, 'lnu-pass');
      expect(tester.remembered, isTrue);

      // Going back to switch schools hides CSVPN and loads that school's credentials.
      await tester.previousStep();
      await tester.previousStep();
      await tester.choose('广州商学院');
      expect(find.text('CSVPN 登录'), findsNothing);
      await tester.choose('账号密码登录');
      expect(tester.firstInput.controller!.text, 'gcc-user');
      expect(tester.lastInput.controller!.text, 'gcc-pass');
      expect(tester.takeException(), isNull);
    },
  );
}
