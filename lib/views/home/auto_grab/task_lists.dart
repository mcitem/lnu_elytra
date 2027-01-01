import 'package:material_ui/material_ui.dart';

import 'auto_grab_controller.dart';
import 'task_tile.dart';

class EmptyTaskList extends StatelessWidget {
  const EmptyTaskList({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.playlist_add_rounded,
            size: 36,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(height: 8),
          Text('暂无任务', style: theme.textTheme.titleSmall),
        ],
      ),
    );
  }
}

typedef MoveTask =
    void Function(KeywordTask task, GrabStage stage, {int? insertIndex});

/// Tasks in the simple auto-grab queue.
class FlatTaskList extends StatelessWidget {
  const FlatTaskList({
    super.key,
    required this.controller,
    required this.locked,
    required this.onRemove,
    required this.onRetry,
    required this.onValidate,
  });

  final AutoGrabController controller;
  final bool locked;
  final ValueChanged<KeywordTask> onRemove;
  final ValueChanged<KeywordTask>? onRetry;
  final ValueChanged<KeywordTask> onValidate;

  void _insertRelative(KeywordTask moved, KeywordTask anchor, bool after) {
    final targetStage = controller.stageOf(anchor);
    if (targetStage == null) return;
    final anchorIndex = targetStage.tasks.indexOf(anchor);
    final oldIndex = targetStage.tasks.indexOf(moved);
    final slot = anchorIndex + (after ? 1 : 0);
    controller.moveTaskToStage(
      moved,
      targetStage,
      insertIndex: oldIndex >= 0 && oldIndex < slot ? slot - 1 : slot,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tasks = controller.tasks;
    return Column(
      children: [
        for (final (index, task) in tasks.indexed)
          _TaskSlot(
            key: ObjectKey(task),
            task: task,
            locked: locked,
            onInsert: (moved, after) => _insertRelative(moved, task, after),
            child: TaskTile(
              task: task,
              draggable: !locked,
              showDivider: index < tasks.length - 1,
              onRemove: locked ? null : () => onRemove(task),
              onValidate: locked ? null : () => onValidate(task),
              onRetry: locked || onRetry == null ? null : () => onRetry!(task),
              onMoveUp: locked || index == 0
                  ? null
                  : () => _insertRelative(task, tasks[index - 1], false),
              onMoveDown: locked || index == tasks.length - 1
                  ? null
                  : () => _insertRelative(task, tasks[index + 1], true),
            ),
          ),
      ],
    );
  }
}

/// Both queue modes use the same insertion and keyboard/menu ordering rules.
class StageTaskList extends StatelessWidget {
  const StageTaskList({
    super.key,
    required this.stage,
    required this.stages,
    required this.locked,
    required this.onMove,
    required this.onRemove,
    required this.onRetry,
    required this.onValidate,
  });
  final GrabStage stage;
  final List<GrabStage> stages;
  final bool locked;
  final MoveTask onMove;
  final ValueChanged<KeywordTask> onRemove;
  final ValueChanged<KeywordTask>? onRetry;
  final ValueChanged<KeywordTask> onValidate;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final (index, task) in stage.tasks.indexed)
        _TaskSlot(
          key: ObjectKey(task),
          task: task,
          locked: locked,
          onInsert: (moved, after) {
            final old = stage.tasks.indexOf(moved);
            final slot = index + (after ? 1 : 0);
            onMove(
              moved,
              stage,
              insertIndex: old >= 0 && old < slot ? slot - 1 : slot,
            );
          },
          child: TaskTile(
            task: task,
            draggable: !locked,
            stages: stages,
            currentStage: stage,
            showDivider: index < stage.tasks.length - 1,
            onRemove: locked ? null : () => onRemove(task),
            onValidate: locked ? null : () => onValidate(task),
            onRetry: locked || onRetry == null ? null : () => onRetry!(task),
            onMoveTaskToStage: locked ? null : (target) => onMove(task, target),
            onMoveUp: locked || index == 0
                ? null
                : () => onMove(task, stage, insertIndex: index - 1),
            onMoveDown: locked || index == stage.tasks.length - 1
                ? null
                : () => onMove(task, stage, insertIndex: index + 1),
          ),
        ),
    ],
  );
}

class _TaskSlot extends StatefulWidget {
  const _TaskSlot({
    super.key,
    required this.task,
    required this.onInsert,
    required this.child,
    required this.locked,
  });
  final KeywordTask task;
  final bool locked;
  final void Function(KeywordTask, bool) onInsert;
  final Widget child;
  @override
  State<_TaskSlot> createState() => _TaskSlotState();
}

class _TaskSlotState extends State<_TaskSlot> {
  bool after = false;
  bool _below(Offset global) {
    final box = context.findRenderObject()! as RenderBox;
    return box.globalToLocal(global).dy >= box.size.height / 2;
  }

  @override
  Widget build(BuildContext context) => DragTarget<KeywordTask>(
    onWillAcceptWithDetails: (d) => !widget.locked && d.data != widget.task,
    onMove: (d) {
      final next = _below(d.offset);
      if (after != next) setState(() => after = next);
    },
    onAcceptWithDetails: (d) => widget.onInsert(d.data, _below(d.offset)),
    builder: (context, candidates, _) => Stack(
      children: [
        widget.child,
        if (candidates.isNotEmpty)
          Positioned(
            left: 0,
            right: 0,
            top: after ? null : 0,
            bottom: after ? 0 : null,
            child: Container(
              height: 2,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
      ],
    ),
  );
}
