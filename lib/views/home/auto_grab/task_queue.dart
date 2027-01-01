import 'package:material_ui/material_ui.dart';

import '../../../app_theme.dart';
import 'auto_grab_controller.dart';
import 'inline_task_add.dart';
import 'pipeline_nodes.dart';
import 'pipeline_templates.dart';
import 'stage_card.dart';
import 'task_lists.dart';

class TaskQueue extends StatelessWidget {
  const TaskQueue({
    super.key,
    required this.controller,
    required this.drafts,
    required this.staged,
    required this.showStartNode,
    required this.startNode,
    required this.onConfigureSchedule,
    required this.canRetry,
    required this.onRetry,
  });

  final AutoGrabController controller;
  final InlineTaskDraftStore drafts;
  final bool staged;
  final bool showStartNode;
  final Widget startNode;
  final VoidCallback onConfigureSchedule;
  final bool canRetry;
  final ValueChanged<KeywordTask> onRetry;

  @override
  Widget build(BuildContext context) {
    if (staged) return _buildPipelineColumn(context);
    final stage = controller.stages.first;
    final draft = drafts.forStage(stage);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showStartNode)
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 6),
            child: startNode,
          ),
        if (controller.tasks.isEmpty)
          ListenableBuilder(
            listenable: draft,
            builder: (context, _) =>
                draft.editing ? const SizedBox.shrink() : const EmptyTaskList(),
          ),
        FlatTaskList(
          controller: controller,
          locked: controller.locked,
          onRemove: controller.remove,
          onValidate: controller.validateTask,
          onRetry: canRetry ? onRetry : null,
        ),
        if (!controller.locked)
          InlineTaskAdd(controller: controller, stage: stage, draft: draft),
      ],
    );
  }

  Widget _buildPipelineColumn(BuildContext context) {
    final stages = controller.stages;
    final running = controller.locked;
    final compactMobile = !AppMetrics.useCompactDensity(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (compactMobile) ...[
          if (!running) ...[
            _buildCompactPipelineToolbar(context),
            SizedBox(height: showStartNode ? 6 : 8),
          ],
          if (showStartNode) startNode,
        ] else ...[
          if (!running) ...[
            PipelineTemplatePicker(controller: controller),
            const SizedBox(height: 6),
          ],
          startNode,
        ],
        for (int i = 0; i < stages.length; i++) ...[
          if (i > 0)
            Center(
              child: StageConnector(
                trigger: stages[i].trigger,
                previous: stages[i - 1],
                enabled: !running,
                onChanged: (trigger) =>
                    controller.updateStage(stages[i], trigger: trigger),
              ),
            ),
          StageCard(
            key: ObjectKey(stages[i]),
            stage: stages[i],
            stageIndex: i,
            addRow: InlineTaskAdd(
              controller: controller,
              stage: stages[i],
              draft: drafts.forStage(stages[i]),
              inStageCard: true,
            ),
            stages: stages,
            running: running,
            canRetryTask: canRetry,
            onUpdateStage:
                ({completionRule, maxAttempts, clearMaxAttempts = false}) =>
                    controller.updateStage(
                      stages[i],
                      completionRule: completionRule,
                      maxAttempts: maxAttempts,
                      clearMaxAttempts: clearMaxAttempts,
                    ),
            onRemoveStage: stages.length > 1
                ? () => controller.removeStage(stages[i])
                : null,
            onMoveStage: (newIndex) => controller.moveStage(i, newIndex),
            onRemoveTask: controller.remove,
            onRetryTask: onRetry,
            onValidateTask: controller.validateTask,
            onMoveTaskToStage: controller.moveTaskToStage,
          ),
        ],
        if (!running) ...[
          SizedBox(height: compactMobile ? 8 : 12),
          OutlinedButton.icon(
            onPressed: controller.addStage,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('添加阶段'),
          ),
        ],
      ],
    );
  }

  Widget _buildCompactPipelineToolbar(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: PipelineTemplatePicker(
              controller: controller,
              compact: true,
            ),
          ),
        ),
        if (!showStartNode)
          TextButton.icon(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: scheme.onSurfaceVariant,
              textStyle: theme.textTheme.bodySmall,
            ),
            onPressed: onConfigureSchedule,
            icon: const Icon(Icons.schedule, size: 15),
            label: const Text('设置定时'),
          ),
      ],
    );
  }
}
