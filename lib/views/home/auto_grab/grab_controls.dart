import 'package:material_ui/material_ui.dart';

import '../../../app_theme.dart';
import '../../../services/session.dart';
import '../schedule_time_dialog.dart';
import 'auto_grab_controller.dart';
import 'run_status_bar.dart';

class TaskQueueHeading extends StatelessWidget {
  const TaskQueueHeading({
    super.key,
    required this.controller,
    required this.pipelineMode,
    required this.showCompactInterval,
    required this.intervalMs,
    required this.onBack,
    required this.onSettings,
  });

  final AutoGrabController controller;
  final bool pipelineMode;
  final bool showCompactInterval;
  final int intervalMs;
  final VoidCallback? onBack;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tasks = controller.tasks;
    final running = controller.locked;
    final succeeded = tasks
        .where((t) => t.status == KeywordStatus.success)
        .length;
    final title = pipelineMode ? '编排模式' : '自动抢课';

    final compactDensity = AppMetrics.useCompactDensity(context);
    return Padding(
      padding: compactDensity
          ? EdgeInsets.fromLTRB(onBack != null ? 8 : 16, 12, 12, 8)
          : EdgeInsets.fromLTRB(onBack != null ? 4 : 12, 4, 8, 4),
      child: Row(
        children: [
          if (onBack != null) ...[
            IconButton(
              tooltip: running ? '抢课进行中，停止后可切换模式' : '切换抢课方式',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.arrow_back, size: 19),
              onPressed: running ? null : onBack,
            ),
            const SizedBox(width: 2),
          ],
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (!running && succeeded > 0)
                  Text(
                    '成功 $succeeded/${tasks.length}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.success,
                    ),
                  ),
              ],
            ),
          ),
          if (!running && showCompactInterval)
            Tooltip(
              message: '设置重试间隔',
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: scheme.onSurfaceVariant,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: theme.textTheme.bodySmall,
                ),
                onPressed: onSettings,
                icon: const Icon(Icons.timer_outlined, size: 15),
                label: Text('$intervalMs ms'),
              ),
            ),
        ],
      ),
    );
  }
}

class DesktopGrabFooter extends StatelessWidget {
  const DesktopGrabFooter({
    super.key,
    required this.controller,
    required this.appSession,
    required this.staged,
    required this.hasStartTime,
    required this.settingsLabel,
    required this.onSettings,
    required this.action,
  });

  final AutoGrabController controller;
  final AppSession appSession;
  final bool staged;
  final bool hasStartTime;
  final String settingsLabel;
  final VoidCallback onSettings;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final controls = controller.locked
        ? _FooterRunSummary(controller: controller)
        : Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Tooltip(
                message: staged ? '调整重试间隔' : '调整执行策略与重试间隔',
                child: SizedBox(
                  height: AppMetrics.controlHeightDesktop,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: scheme.onSurfaceVariant,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      textStyle: theme.textTheme.bodySmall,
                    ),
                    onPressed: onSettings,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(settingsLabel),
                        const SizedBox(width: 2),
                        const Icon(Icons.arrow_drop_down, size: 18),
                      ],
                    ),
                  ),
                ),
              ),
              if (!staged)
                SizedBox(
                  height: AppMetrics.controlHeightDesktop,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: hasStartTime
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      textStyle: theme.textTheme.bodySmall,
                    ),
                    onPressed: () =>
                        showScheduleTimeDialog(context, appSession: appSession),
                    icon: const Icon(Icons.schedule, size: 15),
                    label: Text(
                      hasStartTime
                          ? formatScheduleTime(appSession.scheduledOpenAt!)
                          : '定时开抢',
                    ),
                  ),
                ),
            ],
          );
    return ColoredBox(
      color: scheme.inset.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [controls, action],
            ),
          ),
        ],
      ),
    );
  }
}

class _FooterRunSummary extends StatelessWidget {
  const _FooterRunSummary({required this.controller});
  final AutoGrabController controller;

  @override
  Widget build(BuildContext context) => LiveClock(
    builder: (context) => ValueListenableBuilder(
      valueListenable: controller.totalRequests,
      builder: (context, count, _) => Text(
        controller.waitingForSchedule
            ? '定时等待中 · 距开始 ${formatCountdown(controller.remainingUntilStart)}'
            : '已用时 ${formatDuration(controller.elapsed)} · 已请求 $count 次',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ),
  );
}
