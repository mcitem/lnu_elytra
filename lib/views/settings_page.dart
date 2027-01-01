import 'package:material_ui/material_ui.dart';

import '../services/selection_settings.dart';
import '../services/session_check_settings.dart';
import '../services/theme_settings.dart';
import '../services/toaster.dart';

/// Opens settings in a compact centered modal dialog (desktop experience).
Future<void> showSettingsDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: const Text('设置'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: const _SettingsContent(),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('完成'),
        ),
      ],
    ),
  );
}

/// Full-screen settings route used on narrow/mobile layouts.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: const [_SettingsContent()],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsContent extends StatelessWidget {
  const _SettingsContent();

  Future<void> _changeTheme(Set<ThemeMode> selection) async {
    try {
      await themeSettings.save(selection.single);
    } catch (_) {
      toaster.error('保存失败，已保留原设置');
    }
  }

  Future<void> _changeApi(Set<SelectionApi> selection) async {
    try {
      await selectionSettings.save(selection.single);
    } catch (_) {
      toaster.error('保存失败，已保留原设置');
    }
  }

  Future<void> _changeCheckInterval(Set<int> selection) async {
    try {
      await sessionCheckSettings.save(selection.single);
    } catch (_) {
      toaster.error('保存失败，已保留原设置');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '外观',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        ListenableBuilder(
          listenable: themeSettings,
          builder: (context, _) => SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: ThemeMode.system, label: Text('跟随系统')),
              ButtonSegment(value: ThemeMode.light, label: Text('浅色')),
              ButtonSegment(value: ThemeMode.dark, label: Text('深色')),
            ],
            selected: {themeSettings.mode},
            onSelectionChanged: themeSettings.saving ? null : _changeTheme,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '选课接口',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        ListenableBuilder(
          listenable: selectionSettings,
          builder: (context, _) => SegmentedButton<SelectionApi>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: SelectionApi.jk, label: Text('新版 JK')),
              ButtonSegment(value: SelectionApi.legacy, label: Text('旧版')),
            ],
            selected: {selectionSettings.version},
            onSelectionChanged: selectionSettings.saving ? null : _changeApi,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          '默认使用新版 JK；若学校仍为旧版教务，可切换为旧版，下次提交生效。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '会话自动检测',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        ListenableBuilder(
          listenable: sessionCheckSettings,
          builder: (context, _) => SegmentedButton<int>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            segments: [
              for (final minutes in kSessionCheckIntervalMinutes)
                ButtonSegment(
                  value: minutes,
                  label: Text(
                    '$minutes 分钟',
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
            ],
            selected: {sessionCheckSettings.minutes},
            onSelectionChanged: sessionCheckSettings.saving
                ? null
                : _changeCheckInterval,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          '默认每 $kDefaultSessionCheckMinutes 分钟在后台检测一次登录状态（可在日志中查看）；账号密码登录失效时自动重登，其余方式弹窗提醒重新登录。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
