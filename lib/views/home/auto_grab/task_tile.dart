import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_theme.dart';
import '../../../services/toaster.dart';
import 'auto_grab_controller.dart';

class TaskTile extends StatefulWidget {
  const TaskTile({
    super.key,
    required this.task,
    required this.onRemove,
    required this.onRetry,
    this.draggable = false,
    this.stages,
    this.currentStage,
    this.onMoveTaskToStage,
    this.onMoveUp,
    this.onMoveDown,
    this.onValidate,
    this.showDivider = true,
  });

  final KeywordTask task;
  final VoidCallback? onRemove;
  final VoidCallback? onRetry;
  final bool draggable;
  final List<GrabStage>? stages;
  final GrabStage? currentStage;
  final ValueChanged<GrabStage>? onMoveTaskToStage;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onValidate;
  final bool showDivider;

  @override
  State<TaskTile> createState() => _TaskTileState();
}

class _TaskTileState extends State<TaskTile> {
  bool _hovered = false;

  Future<void> _copy() async {
    final task = widget.task;
    final text = [
      task.keyword,
      ?task.courseInfo?.courseName,
      ?task.courseInfo?.teacher,
      ?task.courseInfo?.schedule,
      if (task.validationNote.isNotEmpty) task.validationNote,
      if (task.teacherFilter != null) '教师：${task.teacherFilter}',
      if (task.timeFilter != null) '时间：${task.timeFilter}',
      if (task.note.isNotEmpty) task.note,
    ].join('\n');
    try {
      await Clipboard.setData(ClipboardData(text: text));
      toaster.success('已复制');
    } catch (_) {
      toaster.error('复制失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    return ListenableBuilder(
      listenable: task,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final (label, icon, color) = _statusAppearance(task, colors);
        final secondary = theme.textTheme.bodySmall?.copyWith(
          color: colors.onSurfaceVariant,
        );
        final name = task.courseInfo?.courseName;
        final details = _details(task);
        Widget buildPill({required bool compactPill}) => Container(
          padding: compactPill
              ? const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5)
              : const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: compactPill ? 11 : 13, color: color),
              SizedBox(width: compactPill ? 2 : 3),
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: compactPill ? 10.5 : null,
                  color: colors.pillText(color),
                ),
              ),
            ],
          ),
        );
        Widget buildInfo({required bool narrow, Widget? inlineStatus}) {
          final showInlineKeyword = name != null && !narrow;
          final subtitle = [
            if (name != null && narrow) task.keyword,
            ?details,
          ].join(' · ');
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: _OverflowText(
                      name ?? task.keyword,
                      maxLines: 1,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: name == null && task.isInvalid
                            ? colors.error
                            : null,
                      ),
                    ),
                  ),
                  if (showInlineKeyword) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: _OverflowText(
                        task.keyword,
                        maxLines: 1,
                        style: secondary,
                      ),
                    ),
                  ],
                  if (inlineStatus != null) ...[
                    const SizedBox(width: 6),
                    inlineStatus,
                  ],
                ],
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                _OverflowText(
                  subtitle,
                  maxLines: 2,
                  style: task.isInvalid
                      ? secondary?.copyWith(color: colors.error)
                      : secondary,
                ),
              ],
              if (task.note.isNotEmpty)
                _OverflowText(task.note, maxLines: 2, style: secondary),
            ],
          );
        }
        final compact = AppMetrics.useCompactDensity(context);
        final actionSize = compact ? 30.0 : AppMetrics.touchTargetMobile;
        Widget buildActions({required bool narrow}) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!narrow)
              SizedBox.square(
                dimension: actionSize,
                child: _hovered
                    ? _action('复制', Icons.copy_outlined, _copy, actionSize)
                    : null,
              ),
            if (task.canRetry && widget.onRetry != null)
              _action('重试', Icons.refresh, widget.onRetry!, actionSize),
            _menu(actionSize),
            if (widget.onRemove != null)
              _action('移除', Icons.close, widget.onRemove!, actionSize),
          ],
        );
        return Column(
          children: [
            MouseRegion(
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: AppMetrics.controlRadius,
                  border: task.isInvalid
                      ? Border.all(color: colors.error.withValues(alpha: 0.45))
                      : null,
                  color: task.isInvalid
                      ? colors.error.withValues(alpha: 0.08)
                      : _hovered
                      ? colors.surfaceContainerHigh.withValues(alpha: 0.45)
                      : null,
                ),
                child: InkWell(
                  onLongPress: _copy,
                  borderRadius: AppMetrics.controlRadius,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final narrow = box.maxWidth < 380;
                      final actions = buildActions(narrow: narrow);
                      return Padding(
                        padding: narrow
                            ? const EdgeInsets.fromLTRB(8, 5, 2, 5)
                            : const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 7,
                              ),
                        child: Row(
                          children: [
                            if (widget.draggable && !narrow) _handle(colors),
                            if (!narrow) ...[
                              buildPill(compactPill: false),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: buildInfo(
                                narrow: narrow,
                                inlineStatus: narrow
                                    ? buildPill(compactPill: true)
                                    : null,
                              ),
                            ),
                            if (narrow) const SizedBox(width: 4),
                            actions,
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            if (widget.showDivider) const Divider(height: 1),
          ],
        );
      },
    );
  }

  Widget _action(
    String label,
    IconData icon,
    VoidCallback action,
    double size,
  ) => SizedBox.square(
    dimension: size,
    child: IconButton(
      tooltip: label,
      style: IconButton.styleFrom(
        minimumSize: Size.square(size),
        fixedSize: Size.square(size),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon, size: 17),
      onPressed: action,
    ),
  );

  Widget _handle(ColorScheme colors) {
    final icon = Icon(
      Icons.drag_indicator,
      size: 16,
      color: colors.onSurfaceVariant,
    );
    return Tooltip(
      message: '拖动排序或跨阶段移动',
      child: Draggable<KeywordTask>(
        data: widget.task,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: Material(
          elevation: 4,
          color: colors.panel,
          borderRadius: AppMetrics.controlRadius,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Text(widget.task.keyword),
          ),
        ),
        childWhenDragging: SizedBox(
          width: 26,
          height: 42,
          child: Opacity(opacity: 0.3, child: icon),
        ),
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: SizedBox(width: 26, height: 42, child: icon),
        ),
      ),
    );
  }

  Widget _menu(double size) {
    final stages = widget.stages ?? const <GrabStage>[];
    PopupMenuItem<VoidCallback> item(String label, VoidCallback action) =>
        PopupMenuItem(value: action, child: Text(label));
    return SizedBox.square(
      dimension: size,
      child: PopupMenuButton<VoidCallback>(
        style: IconButton.styleFrom(
          minimumSize: Size.square(size),
          fixedSize: Size.square(size),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.more_horiz, size: 18),
        tooltip: '更多操作',
        onSelected: (action) => action(),
        itemBuilder: (_) => [
          if (widget.onValidate != null) item('查询课程信息', widget.onValidate!),
          item('复制信息', _copy),
          if (widget.onMoveUp != null) item('上移', widget.onMoveUp!),
          if (widget.onMoveDown != null) item('下移', widget.onMoveDown!),
          if (stages.length > 1 && widget.onMoveTaskToStage != null)
            for (final (i, stage) in stages.indexed)
              if (stage != widget.currentStage)
                item('移到阶段 ${i + 1}', () => widget.onMoveTaskToStage!(stage)),
        ],
      ),
    );
  }

  String? _details(KeywordTask task) {
    if (task.isInvalid) {
      return task.validationNote.isEmpty ? '未找到该教学班' : task.validationNote;
    }
    if (task.validationState == TaskValidationState.checking) {
      return '正在查询课程信息…';
    }
    final info = task.courseInfo;
    final details = [
      ?info?.teacher,
      ?info?.schedule,
      if ((info?.matchedClassCount ?? 0) > 1)
        '匹配 ${info!.matchedClassCount} 个班',
      if (task.teacherFilter != null) '筛教师：${task.teacherFilter}',
      if (task.timeFilter != null) '筛时间：${task.timeFilter}',
    ].where((s) => s.trim().isNotEmpty).join(' · ');
    return details.isEmpty ? null : details;
  }

  (String, IconData, Color) _statusAppearance(
    KeywordTask task,
    ColorScheme colors,
  ) => switch (task.status) {
    KeywordStatus.pending when task.isInvalid => (
      '无效',
      Icons.error_outline,
      colors.error,
    ),
    KeywordStatus.pending => ('等待中', Icons.schedule, colors.onSurfaceVariant),
    KeywordStatus.running => ('抢课中', Icons.sync, colors.primary),
    KeywordStatus.success => ('成功', Icons.check_circle_outline, colors.success),
    KeywordStatus.quotaReached => (
      '已达上限',
      Icons.block_outlined,
      colors.warning,
    ),
    KeywordStatus.giveUp => (
      '已放弃',
      Icons.do_not_disturb_on_outlined,
      colors.warning,
    ),
    KeywordStatus.failed => ('失败', Icons.error_outline, colors.error),
    KeywordStatus.skipped => (
      '已跳过',
      Icons.fast_forward_rounded,
      colors.onSurfaceVariant,
    ),
  };
}

class _OverflowText extends StatelessWidget {
  const _OverflowText(this.text, {required this.maxLines, this.style});

  final String text;
  final int maxLines;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final child = Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      // Hover-only manual tooltips are unreachable on touch screens; avoid
      // redundant TextPainter measurement during rapid polling updates.
      return child;
    }
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth) return child;
        final painter = TextPainter(
          text: TextSpan(text: text, style: effectiveStyle),
          maxLines: maxLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final truncated = painter.didExceedMaxLines;
        painter.dispose();
        if (!truncated) return child;
        return Tooltip(
          triggerMode: TooltipTriggerMode.manual,
          message: text,
          child: child,
        );
      },
    );
  }
}
