import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/log_panel.dart';
import '../services/session.dart';
import '../services/toaster.dart';
import '../src/rust/third_party/lnu_elytra/flutter.dart';
import 'home/grab_workspace.dart';
import 'login/login_page.dart';

/// Responsive layout breakpoint: below this value is mobile, at or above is desktop.
const double kResponsiveBreakpoint = 800;

/// Main responsive shell.
///
/// Shows [LoginPage] when the user is not logged in; after login, shows the
/// course-grabbing workspace and real-time log panel:
/// side-by-side layout on desktop, bottom tab layout on mobile.
class ResponsiveShell extends StatefulWidget {
  const ResponsiveShell({super.key});

  @override
  State<ResponsiveShell> createState() => _ResponsiveShellState();
}

class _ResponsiveShellState extends State<ResponsiveShell> {
  int _mobileTabIndex = 0;
  bool _checkingLogin = false;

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
        toaster.success('登录有效，已重新初始化，账号：$info');
      } on FError catch (e) {
        _handleRefreshError(e, checkedClient, loginVerified: true);
      } catch (_) {
        if (!mounted || !_isCurrentSession(checkedClient)) return;
        toaster.error('登录有效，但选课初始化失败，请稍后重试；当前会话已保留');
      }
    } on FError catch (e) {
      _handleRefreshError(e, checkedClient, loginVerified: false);
    } catch (_) {
      if (!mounted || !_isCurrentSession(checkedClient)) return;
      toaster.error('无法检查登录状态，请检查网络后重试；当前会话已保留');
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
      toaster.error('登录已失效，请重新登录');
      session.logout();
      return;
    }

    final message = switch (error.kind) {
      FErrorKind.notyetStarted when loginVerified => '登录有效，但选课尚未开放，可稍后再刷新',
      FErrorKind.reqwest => '网络请求失败，请检查网络后重试',
      FErrorKind.urlParseError => '服务地址无效，请检查登录配置',
      FErrorKind.cookieError => 'Cookie 处理失败，请检查登录信息',
      _ when loginVerified => '登录有效，但选课初始化失败：${error.error}',
      _ => '登录状态检查失败：${error.error}',
    };
    toaster.error('$message；当前会话已保留');
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: session,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= kResponsiveBreakpoint;
            if (!session.isLoggedIn) {
              return isWide
                  ? _buildDesktopLoginLayout()
                  : _buildMobileLoginLayout();
            }
            return isWide ? _buildDesktopLayout() : _buildMobileLayout();
          },
        );
      },
    );
  }

  // ── Desktop login: login form + log panel side by side ──
  Widget _buildDesktopLoginLayout() {
    return const Scaffold(
      body: Row(
        children: [
          Expanded(child: LoginPage()),
          ImprovedLogPanel(),
        ],
      ),
    );
  }

  // ── Mobile login: bottom tabs to switch between login form and log panel ──
  Widget _buildMobileLoginLayout() {
    return Scaffold(
      body: IndexedStack(
        index: _mobileTabIndex,
        children: [
          const LoginPage(),
          const ImprovedLogPanel(showDivider: false),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _mobileTabIndex,
        onTap: (index) => setState(() => _mobileTabIndex = index),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.login), label: '登录'),
          BottomNavigationBarItem(icon: Icon(Icons.terminal), label: '日志面板'),
        ],
      ),
    );
  }

  // Desktop layout: top bar + main area + log panel (side by side)
  Widget _buildDesktopLayout() {
    return Scaffold(
      body: Row(
        children: [
          Expanded(
            child: Column(
              children: [
                _buildDesktopAppBar(),
                const Expanded(child: GrabWorkspace()),
              ],
            ),
          ),
          const ImprovedLogPanel(),
        ],
      ),
    );
  }

  // Mobile layout: top bar + main area + bottom tabs to switch to log
  Widget _buildMobileLayout() {
    return Scaffold(
      appBar: _buildMobileAppBar(),
      body: IndexedStack(
        index: _mobileTabIndex,
        children: [const GrabWorkspace(), _buildMobileLogScreen()],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _mobileTabIndex,
        onTap: (index) => setState(() => _mobileTabIndex = index),
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.rocket_launch),
            label: '抢课任务',
          ),
          BottomNavigationBarItem(icon: Icon(Icons.terminal), label: '日志面板'),
        ],
      ),
    );
  }

  Widget _buildDesktopAppBar() {
    final theme = Theme.of(context);
    return Container(
      height: 56,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(bottom: BorderSide(color: theme.dividerColor, width: 1)),
      ),
      child: Row(
        children: [
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              session.username ?? '未登录',
              style: theme.textTheme.titleMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ..._buildDesktopActions(),
        ],
      ),
    );
  }

  AppBar _buildMobileAppBar() {
    return AppBar(
      title: Text(session.username ?? '未登录', overflow: TextOverflow.ellipsis),
      actions: [_buildRefreshAction(), _buildMobileMenu()],
    );
  }

  Future<void> _launch(String url) async {
    try {
      if (!await launchUrl(Uri.parse(url))) {
        toaster.error('无法打开链接');
      }
    } catch (_) {
      toaster.error('无法打开链接');
    }
  }

  Widget _buildRefreshAction() {
    return IconButton(
      icon: _checkingLogin
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh),
      tooltip: '刷新',
      onPressed: _checkingLogin ? null : _checkLogin,
    );
  }

  List<Widget> _buildDesktopActions() {
    return [
      _buildRefreshAction(),
      IconButton(
        icon: const Icon(Icons.help_outline),
        tooltip: '帮助',
        onPressed: () => _launch('https://lnu-elytra.mcitem.net/'),
      ),
      IconButton(
        icon: const Icon(Icons.code),
        tooltip: 'GitHub',
        onPressed: () => _launch('https://github.com/mcitem/lnuElytra'),
      ),
      IconButton(
        icon: const Icon(Icons.logout),
        tooltip: '退出登录',
        onPressed: () => session.logout(),
      ),
    ];
  }

  Widget _buildMobileMenu() {
    return PopupMenuButton<_MobileMenuAction>(
      tooltip: '更多操作',
      icon: const Icon(Icons.more_vert),
      onSelected: (action) {
        switch (action) {
          case _MobileMenuAction.help:
            _launch('https://lnu-elytra.mcitem.net/');
          case _MobileMenuAction.github:
            _launch('https://github.com/mcitem/lnuElytra');
          case _MobileMenuAction.logout:
            session.logout();
        }
      },
      itemBuilder: (context) => const [
        PopupMenuItem(
          value: _MobileMenuAction.help,
          child: _MenuItem(icon: Icons.help_outline, label: '帮助'),
        ),
        PopupMenuItem(
          value: _MobileMenuAction.github,
          child: _MenuItem(icon: Icons.code, label: 'GitHub'),
        ),
        PopupMenuDivider(),
        PopupMenuItem(
          value: _MobileMenuAction.logout,
          child: _MenuItem(icon: Icons.logout, label: '退出登录'),
        ),
      ],
    );
  }

  Widget _buildMobileLogScreen() {
    return const ImprovedLogPanel(showDivider: false);
  }
}

enum _MobileMenuAction { help, github, logout }

class _MenuItem extends StatelessWidget {
  const _MenuItem({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(label)],
    );
  }
}
