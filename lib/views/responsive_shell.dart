import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../components/log_panel.dart';
import '../services/background_keep_alive.dart';
import '../services/log_store.dart';
import '../services/power_events.dart';
import '../services/session.dart';
import '../services/session_check_settings.dart';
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

class _ResponsiveShellState extends State<ResponsiveShell>
    with WidgetsBindingObserver {
  // Moving between desktop and mobile must not discard the form or stop a run.
  final _loginKey = GlobalKey();
  final _workspaceKey = GlobalKey();
  MaterialPageRoute<void>? _workspaceLogRoute;
  DialogRoute<bool>? _expiryDialogRoute;
  int _handledExpiryNoticeId = 0;
  bool _checkingLogin = false;
  bool _desktopLogOpen = false;
  int _seenErrorSerial = logStore.errorSerial;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    powerEvents.addListener(_onSystemWake);
    session.retainMonitor();
    session.addListener(_onSessionChange);
    sessionCheckSettings.addListener(_syncKeepAliveSession);
    session.expiryNoticeListenable.addListener(_onExpiryNotice);
    _syncKeepAliveSession();
    if (session.expiryNoticeListenable.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onExpiryNotice();
      });
    }
  }

  void _onSystemWake() {
    unawaited(session.checkBackgroundSessionOnSystemWake());
  }

  void _syncKeepAliveSession() {
    backgroundKeepAlive.updateSession(
      loggedIn: session.isLoggedIn,
      expired: session.sessionExpired,
      autoRelogin: session.canAutoRelogin,
      checkMinutes: sessionCheckSettings.minutes,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(session.checkBackgroundSessionIfStale());
    }
  }

  void _onSessionChange() {
    if (!mounted) return;
    _syncKeepAliveSession();
    if (!session.isLoggedIn) {
      final route = _workspaceLogRoute;
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
      final dialog = _expiryDialogRoute;
      if (dialog != null && dialog.isActive) {
        dialog.navigator?.removeRoute(dialog);
      }
      _expiryDialogRoute = null;
    }
  }

  void _onExpiryNotice() {
    final notice = session.expiryNoticeListenable.value;
    if (notice == null || !session.isLoggedIn) return;
    if (notice.id == _handledExpiryNoticeId) return;
    _handledExpiryNoticeId = notice.id;
    if (_expiryDialogRoute != null || !mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !session.isLoggedIn || _expiryDialogRoute != null) {
          return;
        }
        final latest = session.expiryNoticeListenable.value;
        if (latest != null) unawaited(_showExpiryDialog(latest));
      });
      return;
    }
    unawaited(_showExpiryDialog(notice));
  }

  Future<void> _showExpiryDialog(SessionExpiryNotice notice) async {
    if (!mounted || !session.isLoggedIn || _expiryDialogRoute != null) return;
    final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(notice.autoReloginFailed ? '自动重登失败' : '登录已过期'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(notice.message),
              const SizedBox(height: 8),
              Text(
                '已保存当前的抢课队列与编排，重新登录后会自动恢复。',
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('重新登录'),
          ),
        ],
      ),
    );
    _expiryDialogRoute = route;
    final relogin = await Navigator.of(context).push(route);
    if (identical(_expiryDialogRoute, route)) _expiryDialogRoute = null;
    if (relogin == true && session.isLoggedIn) {
      session.logout();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    powerEvents.removeListener(_onSystemWake);
    sessionCheckSettings.removeListener(_syncKeepAliveSession);
    backgroundKeepAlive.stop();
    session.releaseMonitor();
    session.expiryNoticeListenable.removeListener(_onExpiryNotice);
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
    final checkedToken = session.sessionToken;
    if (checkedToken == null || _checkingLogin) return;

    setState(() => _checkingLogin = true);
    try {
      final info = await session.verifyLogin();
      if (!_isCurrentSession(checkedToken)) return;

      try {
        await session.reinit();
        if (!mounted || !_isCurrentSession(checkedToken)) return;
        toaster.success(session.isCsvpn ? 'CSVPN 会话正常：$info' : '会话正常：$info');
      } on FError catch (e) {
        _handleRefreshError(e, checkedToken, loginVerified: true);
      } catch (_) {
        if (!mounted || !_isCurrentSession(checkedToken)) return;
        toaster.error('登录有效，但初始化失败，请稍后重试');
      }
    } on FError catch (e) {
      _handleRefreshError(e, checkedToken, loginVerified: false);
    } catch (_) {
      if (!mounted || !_isCurrentSession(checkedToken)) return;
      toaster.error('无法检查登录状态，请检查网络');
    } finally {
      if (mounted) setState(() => _checkingLogin = false);
    }
  }

  bool _isCurrentSession(Object checkedToken) {
    return session.isLoggedIn && identical(session.sessionToken, checkedToken);
  }

  void _handleRefreshError(
    FError error,
    Object checkedToken, {
    required bool loginVerified,
  }) {
    if (!mounted || !_isCurrentSession(checkedToken)) return;

    if (error.kind == FErrorKind.loginFailed) {
      session.markExpired();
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

  Widget _buildExpiredBanner() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.errorContainer,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: scheme.error.withValues(alpha: 0.3)),
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.error_outline,
              size: 18,
              color: scheme.onErrorContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${session.sessionExpiredNotice}（队列与编排已保存）',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onErrorContainer,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: scheme.onErrorContainer,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: session.logout,
              child: const Text('重新登录'),
            ),
          ],
        ),
      ),
    );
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
            final expired = loggedIn && session.sessionExpired;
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
                                if (expired) _buildExpiredBanner(),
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
              body: expired
                  ? Column(
                      children: [
                        _buildExpiredBanner(),
                        Expanded(child: page),
                      ],
                    )
                  : page,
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
