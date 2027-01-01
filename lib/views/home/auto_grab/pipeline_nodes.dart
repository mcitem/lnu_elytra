import 'package:material_ui/material_ui.dart';

import '../../../app_theme.dart';
import '../schedule_time_dialog.dart';
import 'auto_grab_controller.dart';

/// Initial trigger step of the auto-grab workflow (immediate or scheduled open).
class PipelineStartNode extends StatelessWidget {
  const PipelineStartNode({
    super.key,
    required this.scheduledAt,
    required this.waiting,
    required this.locked,
    required this.showConnector,
    required this.onConfigure,
    required this.onClear,
  });

  final DateTime? scheduledAt;
  final bool waiting;
  final bool locked;
  final bool showConnector;
  final VoidCallback onConfigure;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    Widget content(BuildContext context) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final now = DateTime.now();
      final target = scheduledAt;
      final scheduled = target != null && target.isAfter(now);
      final active = waiting || scheduled;
      final borderColor = waiting
          ? scheme.primary
          : scheduled
          ? scheme.primary.withValues(alpha: 0.5)
          : scheme.outlineVariant;
      final card = Semantics(
        label: '启动时机',
        child: Material(
          color: scheme.inset,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: borderColor, width: waiting ? 1.5 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: Container(
            color: active
                ? scheme.primaryContainer.withValues(alpha: 0.14)
                : null,
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
            child: Row(
              children: [
                Icon(
                  active ? Icons.timer_outlined : Icons.play_circle_outline,
                  size: 16,
                  color: active ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        active && target != null
                            ? '定时 · ${formatScheduleTime(target, now: now)}'
                            : '立即开始',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: active ? scheme.primary : null,
                        ),
                      ),
                      if (waiting && target != null)
                        Text(
                          '等待到点 · 剩余 ${formatCountdown(target.difference(now))}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.primary,
                          ),
                        )
                      else if (scheduled)
                        Text(
                          '剩余 ${formatCountdown(target.difference(now))}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (!locked) ...[
                  const SizedBox(width: 4),
                  if (scheduled) ...[
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: onConfigure,
                      child: const Text('修改'),
                    ),
                    SizedBox.square(
                      dimension: AppMetrics.useCompactDensity(context)
                          ? 28
                          : AppMetrics.touchTargetMobile,
                      child: IconButton(
                        tooltip: '清除定时',
                        style: IconButton.styleFrom(
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: onClear,
                      ),
                    ),
                  ] else
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: onConfigure,
                      icon: const Icon(Icons.schedule, size: 14),
                      label: const Text('设置定时'),
                    ),
                ],
              ],
            ),
          ),
        ),
      );

      if (!showConnector) return card;
      final stemColor = waiting ? scheme.primary : scheme.outlineVariant;
      final compactMobile = !AppMetrics.useCompactDensity(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          card,
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 1.5,
                  height: compactMobile ? 5 : 8,
                  color: stemColor,
                ),
                Icon(Icons.arrow_drop_down_rounded, size: 14, color: stemColor),
              ],
            ),
          ),
        ],
      );
    }

    return scheduledAt == null ? content(context) : LiveClock(builder: content);
  }
}

String stageTriggerLabel(StageTrigger trigger, GrabStage previous) {
  final multiAll =
      previous.tasks.length >= 2 &&
      previous.completionRule == StageCompletionRule.all;
  return switch (trigger) {
    StageTrigger.always => '无论结果，接着抢',
    StageTrigger.onPreviousFailed => multiAll ? '前面没抢全，再抢' : '前面没抢到，再抢',
    StageTrigger.onPreviousSucceeded => multiAll ? '前面全抢到了，再抢' : '前面抢到了，再抢',
  };
}

String stageTriggerDescription(StageTrigger trigger, GrabStage previous) {
  final multi = previous.tasks.length >= 2;
  final multiAll = multi && previous.completionRule == StageCompletionRule.all;
  final multiAny =
      multi && previous.completionRule == StageCompletionRule.anySuccess;
  return switch (trigger) {
    StageTrigger.always => '上一阶段结束后直接开始，不管成没成',
    StageTrigger.onPreviousFailed =>
      multiAll
          ? '上一阶段只要有课没抢到，就继续抢这批'
          : multiAny
          ? '上一阶段 1 门都没抢到，才来抢这批'
          : '上一阶段没抢到，才来抢这批',
    StageTrigger.onPreviousSucceeded =>
      multiAll
          ? '上一阶段全部抢到后，再继续抢这批'
          : multiAny
          ? '上一阶段抢到任意 1 门后，再继续抢这批'
          : '上一阶段抢到后，再继续抢这批',
  };
}

/// Connector pill between consecutive stages showing and editing [StageTrigger].
class StageConnector extends StatelessWidget {
  const StageConnector({
    super.key,
    required this.trigger,
    required this.previous,
    required this.enabled,
    required this.onChanged,
  });

  final StageTrigger trigger;
  final GrabStage previous;
  final bool enabled;
  final ValueChanged<StageTrigger> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isCustom = trigger != StageTrigger.always;
    final accent = switch (trigger) {
      StageTrigger.always => scheme.onSurfaceVariant,
      StageTrigger.onPreviousFailed => scheme.warning,
      StageTrigger.onPreviousSucceeded => scheme.success,
    };
    final pill = Container(
      height: 24,
      padding: EdgeInsets.symmetric(horizontal: isCustom ? 9 : 6),
      decoration: isCustom
          ? BoxDecoration(
              color: accent.withValues(alpha: 0.1),
              borderRadius: const BorderRadius.all(Radius.circular(12)),
              border: Border.all(color: accent.withValues(alpha: 0.55)),
            )
          : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            switch (trigger) {
              StageTrigger.always => Icons.arrow_downward_rounded,
              StageTrigger.onPreviousFailed => Icons.alt_route_rounded,
              StageTrigger.onPreviousSucceeded =>
                Icons.check_circle_outline_rounded,
            },
            size: 13,
            color: accent,
          ),
          const SizedBox(width: 4),
          Text(
            stageTriggerLabel(trigger, previous),
            style: theme.textTheme.labelMedium?.copyWith(
              color: accent,
              fontWeight: isCustom ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
          if (enabled) ...[
            const SizedBox(width: 1),
            Icon(Icons.arrow_drop_down, size: 15, color: accent),
          ],
        ],
      ),
    );

    final desktop = AppMetrics.useCompactDensity(context);
    final control = enabled
        ? PopupMenuButton<StageTrigger>(
            tooltip: '何时进入下一阶段',
            initialValue: trigger,
            onSelected: onChanged,
            itemBuilder: (context) => [
              for (final option in StageTrigger.values)
                PopupMenuItem(
                  value: option,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        stageTriggerLabel(option, previous),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: option == trigger
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      Text(
                        stageTriggerDescription(option, previous),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            child: pill,
          )
        : pill;

    if (!desktop) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: control,
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 1.5, height: 6, color: scheme.outlineVariant),
        control,
        Container(width: 1.5, height: 6, color: scheme.outlineVariant),
      ],
    );
  }
}
