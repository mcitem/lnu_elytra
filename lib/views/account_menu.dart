import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../services/app_link.dart';
import '../services/session.dart';

class AccountMenu extends StatelessWidget {
  const AccountMenu.desktop({
    super.key,
    required this.checkingLogin,
    required VoidCallback this.onRefresh,
  }) : onSettings = null,
       onLogs = null,
       hasUnreadErrors = false;

  const AccountMenu.mobile({
    super.key,
    required VoidCallback this.onSettings,
    required VoidCallback this.onLogs,
    required this.hasUnreadErrors,
  }) : checkingLogin = false,
       onRefresh = null;

  final bool checkingLogin;
  final VoidCallback? onRefresh;
  final VoidCallback? onSettings;
  final VoidCallback? onLogs;
  final bool hasUnreadErrors;

  void _handleAction(_MenuAction action) {
    switch (action) {
      case _MenuAction.refresh:
        if (!checkingLogin) onRefresh?.call();
      case _MenuAction.settings:
        onSettings?.call();
      case _MenuAction.logs:
        onLogs?.call();
      case _MenuAction.help:
        AppLink.help.open();
      case _MenuAction.github:
        AppLink.github.open();
      case _MenuAction.logout:
        session.logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mobile = onSettings != null;
    return PopupMenuButton<_MenuAction>(
      tooltip: mobile
          ? '更多'
          : session.sessionExpired
          ? '会话已过期 · 请重新登录'
          : session.isCsvpn
          ? '已登录（CSVPN）· 会话有效'
          : session.canAutoRelogin
          ? '已登录 · 已开启自动保活与续登'
          : '已登录 · 会话有效',
      borderRadius: mobile ? null : AppMetrics.controlRadius,
      offset: mobile ? Offset.zero : const Offset(0, 36),
      icon: mobile
          ? Badge(
              isLabelVisible: hasUnreadErrors,
              child: const Icon(Icons.more_vert),
            )
          : null,
      onSelected: _handleAction,
      itemBuilder: (context) => [
        if (mobile) ...[
          const PopupMenuItem(
            value: _MenuAction.settings,
            child: _MenuItem(icon: Icons.settings_outlined, label: '设置'),
          ),
          PopupMenuItem(
            value: _MenuAction.logs,
            child: _MenuItem(
              icon: Icons.terminal,
              label: '日志',
              showBadge: hasUnreadErrors,
            ),
          ),
        ] else
          PopupMenuItem(
            value: _MenuAction.refresh,
            enabled: !checkingLogin,
            child: _MenuItem(
              icon: Icons.refresh,
              label: checkingLogin ? '正在检查会话…' : '检查会话',
            ),
          ),
        PopupMenuItem(
          value: _MenuAction.help,
          child: mobile
              ? const _MenuItem(icon: Icons.help_outline, label: '帮助')
              : const _MenuItem(icon: Icons.menu_book_outlined, label: '使用文档'),
        ),
        const PopupMenuItem(
          value: _MenuAction.github,
          child: _MenuItem(icon: Icons.code, label: 'GitHub'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: _MenuAction.logout,
          child: _MenuItem(
            icon: Icons.logout,
            label: session.sessionExpired ? '重新登录' : '退出登录',
          ),
        ),
      ],
      child: mobile ? null : _accountBadge(context),
    );
  }

  Widget _accountBadge(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (checkingLogin)
            const SizedBox.square(
              dimension: 12,
              child: CircularProgressIndicator(strokeWidth: 1.8),
            )
          else
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: session.sessionExpired ? scheme.error : scheme.success,
                shape: BoxShape.circle,
              ),
            ),
          const SizedBox(width: 7),
          if (session.isCsvpn) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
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
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 2),
          Icon(
            Icons.keyboard_arrow_down,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

enum _MenuAction { refresh, settings, logs, help, github, logout }

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.label,
    this.showBadge = false,
  });

  final IconData icon;
  final String label;
  final bool showBadge;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Badge(isLabelVisible: showBadge, child: Icon(icon, size: 20)),
        const SizedBox(width: 12),
        Text(label),
      ],
    );
  }
}
