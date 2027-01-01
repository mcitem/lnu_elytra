import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_theme.dart';
import 'auto_grab_controller.dart';
import 'task_lists.dart';

/// Visual container for a single [GrabStage] and its tasks.
class StageCard extends StatelessWidget {
  const StageCard({
    super.key,
    required this.stage,
    required this.stageIndex,
    required this.addRow,
    required this.stages,
    required this.running,
    required this.canRetryTask,
    required this.onUpdateStage,
    required this.onRemoveStage,
    required this.onMoveStage,
    required this.onRemoveTask,
    required this.onRetryTask,
    required this.onMoveTaskToStage,
    required this.onValidateTask,
  });

  final GrabStage stage;
  final int stageIndex;
  final Widget addRow;
  final List<GrabStage> stages;
  final bool running;
  final bool canRetryTask;
  final void Function({
    StageCompletionRule? completionRule,
    int? maxAttempts,
    bool clearMaxAttempts,
  })
  onUpdateStage;
  final VoidCallback? onRemoveStage;
  final void Function(int newIndex)? onMoveStage;
  final void Function(KeywordTask task) onRemoveTask;
  final void Function(KeywordTask task) onRetryTask;
  final MoveTask onMoveTaskToStage;
  final ValueChanged<KeywordTask> onValidateTask;

  static const _kAttemptPresets = [1, 3, 5, 10];
  static const _kUnlimitedAttemptSentinel = 0;

  Future<void> _configureRetryLimit(BuildContext context) async {
    final result = await showDialog<int>(
      context: context,
      builder: (_) => _RetryLimitDialog(
        initialLimit: stage.maxAttempts,
        presets: _kAttemptPresets,
      ),
    );
    if (result == _kUnlimitedAttemptSentinel) {
      onUpdateStage(clearMaxAttempts: true);
    } else if (result != null && result > 0) {
      onUpdateStage(maxAttempts: result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final compact = AppMetrics.useCompactDensity(context);
    final tasks = stage.tasks;

    return DragTarget<KeywordTask>(
      onWillAcceptWithDetails: (d) => !running && !tasks.contains(d.data),
      onAcceptWithDetails: (d) => onMoveTaskToStage(d.data, stage),
      builder: (context, candidates, _) => ListenableBuilder(
        listenable: stage,
        builder: (context, _) {
          final highlight = stage.active || candidates.isNotEmpty;
          return Material(
            color: scheme.inset,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(
                color: highlight ? scheme.primary : scheme.outlineVariant,
                width: highlight ? 1.5 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    compact ? 12 : 10,
                    compact ? 7 : 2,
                    compact ? 6 : 2,
                    compact ? 7 : 2,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '阶段 ${stageIndex + 1}',
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: stage.active ? scheme.primary : null,
                              ),
                            ),
                            if (stage.active)
                              Text(
                                '执行中',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: scheme.primary,
                                ),
                              ),
                            if (tasks.length >= 2)
                              _buildCompletionRuleButton(context),
                            if (stage.maxAttempts != null)
                              _buildAttemptsBadge(context),
                          ],
                        ),
                      ),
                      if (!running) _buildStageMenu(context),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (tasks.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 10 : 4,
                    ),
                    child: StageTaskList(
                      stage: stage,
                      stages: stages,
                      locked: running,
                      onMove: onMoveTaskToStage,
                      onRemove: onRemoveTask,
                      onRetry: canRetryTask ? onRetryTask : null,
                      onValidate: onValidateTask,
                    ),
                  ),
                if (running && tasks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Center(child: Text('暂无课程')),
                  ),
                if (!running) ...[
                  if (tasks.isNotEmpty) const Divider(height: 1),
                  if (candidates.isNotEmpty && tasks.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Center(child: Text('松开以移入此阶段')),
                    )
                  else
                    addRow,
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildAttemptsBadge(BuildContext context) {
    final limit = stage.maxAttempts!;
    final chip = _SmallRuleChip(
      icon: Icons.repeat_rounded,
      label: '最多重试 $limit 次',
      highlighted: true,
      showArrow: false,
    );
    if (running) return chip;
    return Tooltip(
      message: '修改本阶段重试次数上限',
      child: InkWell(
        borderRadius: const BorderRadius.all(Radius.circular(6)),
        onTap: () => _configureRetryLimit(context),
        child: chip,
      ),
    );
  }

  Widget _buildCompletionRuleButton(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isRace = stage.completionRule == StageCompletionRule.anySuccess;
    final chip = _SmallRuleChip(
      icon: isRace ? Icons.flag_outlined : Icons.done_all_rounded,
      label: isRace ? '抢到 1 门就行' : '全都要抢',
      highlighted: isRace,
      showArrow: !running,
    );
    if (running) return chip;
    return PopupMenuButton<StageCompletionRule>(
      tooltip: '本阶段多门课的抢课目标',
      initialValue: stage.completionRule,
      onSelected: (rule) => onUpdateStage(completionRule: rule),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: StageCompletionRule.all,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '全都要抢',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: !isRace ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              Text(
                '本阶段每门课都会尝试',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: StageCompletionRule.anySuccess,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '抢到 1 门就行',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: isRace ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              Text(
                '抢到任意 1 门就停止同阶段其余课程',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
      child: chip,
    );
  }

  Widget _buildStageMenu(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final compact = AppMetrics.useCompactDensity(context);
    final menuSize = compact ? 32.0 : AppMetrics.touchTargetMobile;
    final multiStage = stages.length > 1;
    final limit = stage.maxAttempts;
    return SizedBox.square(
      dimension: menuSize,
      child: PopupMenuButton<_StageMenuAction>(
        tooltip: '阶段选项',
        icon: const Icon(Icons.more_horiz, size: 18),
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          minimumSize: Size.square(menuSize),
          fixedSize: Size.square(menuSize),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onSelected: (action) {
          switch (action) {
            case _StageMenuAction.retryLimit:
              _configureRetryLimit(context);
            case _StageMenuAction.moveUp:
              onMoveStage?.call(stageIndex - 1);
            case _StageMenuAction.moveDown:
              onMoveStage?.call(stageIndex + 1);
            case _StageMenuAction.delete:
              onRemoveStage?.call();
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: _StageMenuAction.retryLimit,
            child: Row(
              children: [
                const Expanded(child: Text('重试次数上限')),
                const SizedBox(width: 12),
                Text(
                  limit == null ? '不限' : '$limit 次',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: limit == null
                        ? scheme.onSurfaceVariant
                        : scheme.primary,
                  ),
                ),
              ],
            ),
          ),
          if (multiStage) const PopupMenuDivider(),
          if (stageIndex > 0)
            const PopupMenuItem(
              value: _StageMenuAction.moveUp,
              child: Text('上移'),
            ),
          if (stageIndex < stages.length - 1)
            const PopupMenuItem(
              value: _StageMenuAction.moveDown,
              child: Text('下移'),
            ),
          if (onRemoveStage != null)
            PopupMenuItem(
              value: _StageMenuAction.delete,
              child: Text('删除阶段', style: TextStyle(color: scheme.error)),
            ),
        ],
      ),
    );
  }
}

enum _StageMenuAction { retryLimit, moveUp, moveDown, delete }

class _RetryLimitDialog extends StatefulWidget {
  const _RetryLimitDialog({required this.initialLimit, required this.presets});

  final int? initialLimit;
  final List<int> presets;

  @override
  State<_RetryLimitDialog> createState() => _RetryLimitDialogState();
}

class _RetryLimitDialogState extends State<_RetryLimitDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialLimit?.toString() ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _selectPreset(int? value) {
    setState(() {
      _controller.text = value?.toString() ?? '';
      _error = null;
    });
  }

  void _submit() {
    final raw = _controller.text.trim();
    if (raw.isEmpty) {
      Navigator.pop(context, StageCard._kUnlimitedAttemptSentinel);
      return;
    }
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed <= 0) {
      setState(() => _error = '请输入大于 0 的整数');
      return;
    }
    Navigator.pop(context, parsed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final raw = _controller.text.trim();
    final current = raw.isEmpty ? null : int.tryParse(raw);
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: const Text('重试次数上限'),
      content: SizedBox(
        width: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '仅在未开放、限流或网络异常时重试，满员等明确结果会直接结束。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('不限（默认）'),
                  selected: raw.isEmpty,
                  onSelected: (_) => _selectPreset(null),
                ),
                for (final preset in widget.presets)
                  ChoiceChip(
                    label: Text('$preset 次'),
                    selected: current == preset,
                    onSelected: (_) => _selectPreset(preset),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: '自定义次数（留空为不限）',
                hintText: '如 3',
                isDense: true,
                errorText: _error,
              ),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('确定')),
      ],
    );
  }
}

class _SmallRuleChip extends StatelessWidget {
  const _SmallRuleChip({
    required this.icon,
    required this.label,
    required this.highlighted,
    required this.showArrow,
  });

  final IconData icon;
  final String label;
  final bool highlighted;
  final bool showArrow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = highlighted ? scheme.primary : scheme.onSurfaceVariant;
    return Container(
      height: 24,
      padding: EdgeInsets.symmetric(horizontal: highlighted ? 7 : 4),
      decoration: highlighted
          ? BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.35),
              borderRadius: const BorderRadius.all(Radius.circular(6)),
              border: Border.all(color: scheme.primary.withValues(alpha: 0.5)),
            )
          : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: fg,
                fontWeight: highlighted ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
          if (showArrow) Icon(Icons.arrow_drop_down, size: 14, color: fg),
        ],
      ),
    );
  }
}
