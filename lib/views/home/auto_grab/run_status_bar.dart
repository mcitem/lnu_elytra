import 'package:material_ui/material_ui.dart';

import '../../../app_theme.dart';
import '../schedule_time_dialog.dart';
import 'auto_grab_controller.dart';

String formatDuration(Duration value, {bool hours = false}) {
  String pad(int n) => n.toString().padLeft(2, '0');
  return "${hours ? '${pad(value.inHours)}:' : ''}${pad(hours ? value.inMinutes % 60 : value.inMinutes)}:${pad(value.inSeconds % 60)}";
}

class RunStatusBar extends StatelessWidget {
  const RunStatusBar({
    super.key,
    required this.controller,
    required this.strategy,
    required this.intervalMs,
  });

  final AutoGrabController controller;
  final String strategy;
  final int intervalMs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final waiting = controller.waitingForSchedule;
    final status = switch ((waiting, controller.scheduledStartAt)) {
      (true, final start?) => '定时等待中（${formatScheduleTime(start)}）',
      (true, null) => '定时等待中',
      _ => controller.cancelRequested ? '正在停止' : '抢课中',
    };

    return ValueListenableBuilder<RunProgress>(
      valueListenable: controller.progress,
      builder: (context, progress, _) {
        final summary = '成功 ${progress.succeeded}/${progress.total}';
        final stopped = progress.finished - progress.succeeded;
        return ColoredBox(
          color: theme.colorScheme.inset,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  children: [
                    Text(status, style: theme.textTheme.titleSmall),
                    if (!waiting)
                      Text(
                        summary,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Tooltip(
                  message: '结束后可修改设置',
                  child: LiveClock(
                    builder: (context) => ValueListenableBuilder<int>(
                      valueListenable: controller.totalRequests,
                      builder: (context, requests, _) => Text(
                        waiting
                            ? '距离开始还有 ${formatCountdown(controller.remainingUntilStart)}'
                            : '已用时 ${formatDuration(controller.elapsed)}，已请求 $requests 次，$strategy，重试间隔 $intervalMs ms'
                                  '${stopped > 0 ? '，$stopped 项未成功' : ''}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              LinearProgressIndicator(
                value: waiting || progress.total == 0
                    ? null
                    : progress.finished / progress.total,
                semanticsLabel: waiting
                    ? status
                    : '已结束 ${progress.finished} 项，$summary',
              ),
            ],
          ),
        );
      },
    );
  }
}
