import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../components/log_panel.dart';
import '../services/log_store.dart';
import '../services/session.dart';
import '../services/toaster.dart';
import '../services/web_login.dart';
import '../src/rust/third_party/lnu_elytra/flutter.dart';
import 'account_menu.dart';
import 'home/grab_workspace.dart';
import 'login/login_page.dart';
import 'settings_page.dart';

/// Responsive layout breakpoint: below this value is mobile, at or above is desktop.
const double kResponsiveBreakpoint = AppMetrics.responsiveBreakpoint;

/// Main responsive shell.
///
/// Logs open on demand as a page on mobile or a side panel on desktop.
class ResponsiveShell extends StatefulWidget {
  const ResponsiveShell({super.key});

  @override
  State<ResponsiveShell> createState() => _ResponsiveShellState();
}

class _ResponsiveShellState extends State<ResponsiveShell> {
  // Moving between desktop and mobile must not discard the form or stop a run.
  final _loginKey = GlobalKey();
  final _workspaceKey = GlobalKey();
  MaterialPageRoute<void>? _workspaceLogRoute;
  bool _checkingLogin = false;
  bool _desktopLogOpen = false;
  int _seenErrorSerial = logStore.errorSerial;

  @override
  void initState() {
    super.initState();
    session.addListener(_onSessionChange);
  }

  void _onSessionChange() {
    if (!session.isLoggedIn) {
      final route = _workspaceLogRoute;
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
    }
  }

  @override
  void dispose() {
    session.removeListener(_onSessionChange);
    super.dispose();
  }

  void _toggleDesktopLog() {
    setState(() {
      _desktopLogOpen = !_desktopLogOpen;
      _seenErrorSerial = logStore.errorSerial;
    });
  }

  bool _hasUnreadErrors({required bool logVisible}) {
    if (logVisible) {
      _seenErrorSerial = logStore.errorSerial;
      return false;
    }
    return logStore.hasErrors && logStore.errorSerial > _seenErrorSerial;
  }

  Future<void> _checkLogin() async {
    final checkedClient = session.client;
    if (checkedClient == null || _checkingLogin) return;

    setState(() => _checkingLogin = true);
    try {
      final info = await session.verifyLogin();
      if (!_isCurrentSession(checkedClient)) return;

      try {
        await session.reinit();
        if (!mounted || !_isCurrentSession(checkedClient)) return;
        toaster.success(session.isCsvpn ? 'CSVPN 会话正常：$info' : '会话正常：$info');
      } on FError catch (e) {
        _handleRefreshError(e, checkedClient, loginVerified: true);
      } catch (_) {
        if (!mounted || !_isCurrentSession(checkedClient)) return;
        toaster.error('登录有效，但初始化失败，请稍后重试');
      }
    } on FError catch (e) {
      _handleRefreshError(e, checkedClient, loginVerified: false);
    } catch (_) {
      if (!mounted || !_isCurrentSession(checkedClient)) return;
      toaster.error('无法检查登录状态，请检查网络');
    } finally {
      if (mounted) setState(() => _checkingLogin = false);
    }
  }

  bool _isCurrentSession(Object checkedClient) {
    return session.isLoggedIn && identical(session.client, checkedClient);
  }

  void _handleRefreshError(
    FError error,
    Object checkedClient, {
    required bool loginVerified,
  }) {
    if (!mounted || !_isCurrentSession(checkedClient)) return;

    if (error.kind == FErrorKind.loginFailed) {
      toaster.error(session.expiredMessage);
      session.logout();
      return;
    }

    final message = switch (error.kind) {
      FErrorKind.notyetStarted when loginVerified => '登录有效，选课尚未开放',
      FErrorKind.reqwest => '网络异常，请稍后重试',
      FErrorKind.urlParseError => '服务地址无效',
      FErrorKind.cookieError => 'Cookie 无效，请重新登录',
      _ when loginVerified => '登录有效，但初始化失败：${error.error}',
      _ => '状态检查失败：${error.error}',
    };
    toaster.error(message);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session.accountListenable,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= kResponsiveBreakpoint;
            final loggedIn = session.isLoggedIn;
            final page = loggedIn
                ? GrabWorkspace(key: _workspaceKey, isMobile: !isWide)
                : LoginPage(
                    key: _loginKey,
                    footerAction: _buildLoginLogAction(desktop: isWide),
                  );
            if (isWide) {
              return Scaffold(
                body: Row(
                  children: [
                    Expanded(
                      child: loggedIn
                          ? Column(
                              children: [
                                _buildDesktopAppBar(),
                                Expanded(child: page),
                              ],
                            )
                          : page,
                    ),
                    if (_desktopLogOpen)
                      ImprovedLogPanel(onClose: _toggleDesktopLog),
                  ],
                ),
              );
            }
            return Scaffold(
              appBar: loggedIn ? _buildMobileAppBar() : null,
              body: page,
            );
          },
        );
      },
    );
  }

  Widget _buildDesktopAppBar() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: scheme.panel,
        border: Border(bottom: BorderSide(color: theme.dividerColor, width: 1)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showLabels = constraints.maxWidth >= 520;
          return Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AccountMenu.desktop(
                    checkingLogin: _checkingLogin,
                    onRefresh: _checkLogin,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ..._buildDesktopActions(showLabels: showLabels),
            ],
          );
        },
      ),
    );
  }

  AppBar _buildMobileAppBar() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AppBar(
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (session.isCsvpn) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: const BorderRadius.all(Radius.circular(4)),
              ),
              child: Text(
                'CSVPN',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              session.username ?? '未登录',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      actions: [
        ValueListenableBuilder<bool>(
          valueListenable: webLogin.isOpen,
          builder: (_, open, _) => open
              ? IconButton(
                  icon: const Icon(Icons.language),
                  tooltip: '显示教务窗口',
                  onPressed: webLogin.focus,
                )
              : const SizedBox.shrink(),
        ),
        _buildRefreshAction(),
        ListenableBuilder(
          listenable: logStore.errorListenable,
          builder: (context, _) => AccountMenu.mobile(
            onSettings: () => _openSettings(desktop: false),
            onLogs: _openMobileLog,
            hasUnreadErrors: _hasUnreadErrors(logVisible: false),
          ),
        ),
      ],
    );
  }

  Widget _buildRefreshAction({bool compact = false}) {
    return IconButton(
      icon: _checkingLogin
          ? SizedBox(
              width: compact ? 16 : 20,
              height: compact ? 16 : 20,
              child: const CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(Icons.refresh, size: compact ? 18 : 22),
      tooltip: '检查会话',
      visualDensity: compact ? VisualDensity.compact : null,
      onPressed: _checkingLogin ? null : _checkLogin,
    );
  }

  void _openSettings({required bool desktop}) {
    if (desktop) {
      showSettingsDialog(context);
      return;
    }
    Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const SettingsPage()));
  }

  Future<void> _openMobileLog() async {
    FocusScope.of(context).unfocus();
    final route = MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        body: SafeArea(
          child: ImprovedLogPanel(
            showDivider: false,
            onClose: () => Navigator.pop(context),
          ),
        ),
      ),
    );
    if (session.isLoggedIn) _workspaceLogRoute = route;
    await Navigator.of(context).push(route);
    _workspaceLogRoute = null;
    if (mounted) setState(() => _seenErrorSerial = logStore.errorSerial);
  }

  Widget _logIcon({required bool visible, double? size}) {
    return ListenableBuilder(
      listenable: logStore.errorListenable,
      builder: (context, _) => Badge(
        isLabelVisible: _hasUnreadErrors(logVisible: visible),
        child: Icon(Icons.terminal, size: size),
      ),
    );
  }

  Widget _buildLoginLogAction({required bool desktop}) {
    final visible = desktop && _desktopLogOpen;
    return TextButton.icon(
      onPressed: desktop ? _toggleDesktopLog : _openMobileLog,
      icon: _logIcon(visible: visible, size: 16),
      label: Text(visible ? '收起日志' : '日志'),
    );
  }

  List<Widget> _buildDesktopActions({required bool showLabels}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final size = showLabels ? 16.0 : 18.0;
    Widget action(
      String label,
      String tooltip,
      Widget icon,
      VoidCallback? tap, {
      bool selected = false,
    }) {
      if (!showLabels) {
        return IconButton(
          icon: icon,
          tooltip: tooltip,
          onPressed: tap,
          isSelected: selected,
          visualDensity: VisualDensity.compact,
        );
      }
      return Tooltip(
        message: tooltip,
        child: SizedBox(
          height: 32,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: theme.textTheme.labelMedium,
              backgroundColor: selected
                  ? scheme.primaryContainer.withValues(alpha: 0.55)
                  : null,
              foregroundColor: selected
                  ? scheme.primary
                  : scheme.onSurfaceVariant,
            ),
            onPressed: tap,
            icon: icon,
            label: Text(label),
          ),
        ),
      );
    }

    return [
      ValueListenableBuilder<bool>(
        valueListenable: webLogin.isOpen,
        builder: (_, open, _) => open
            ? action(
                '教务窗口',
                '显示教务窗口',
                Icon(Icons.language, size: size),
                webLogin.focus,
              )
            : const SizedBox.shrink(),
      ),
      action(
        '日志',
        _desktopLogOpen ? '收起日志' : '展开日志',
        _logIcon(visible: _desktopLogOpen, size: size),
        _toggleDesktopLog,
        selected: _desktopLogOpen,
      ),
      action(
        '设置',
        '设置',
        Icon(Icons.settings_outlined, size: size),
        () => _openSettings(desktop: true),
      ),
    ];
  }
}
