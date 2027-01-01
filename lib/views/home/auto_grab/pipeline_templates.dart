import 'package:material_ui/material_ui.dart';

import 'auto_grab_controller.dart';

extension _TemplateText on PipelineTemplate {
  String get title => switch (this) {
    PipelineTemplate.byResult => '分批按顺序',
    PipelineTemplate.fallback => '首选与备选',
    PipelineTemplate.dependent => '抢到再抢配套',
  };

  String get description => switch (this) {
    PipelineTemplate.byResult => '先抢完当前阶段，无论结果如何，接着抢下一阶段。',
    PipelineTemplate.fallback => '优先抢当前阶段，抢到 1 门就停；都没抢到时，再抢下一阶段备选。',
    PipelineTemplate.dependent => '先抢前置课程，抢到了才继续抢下一阶段的配套课。',
  };
}

class PipelineTemplatePicker extends StatelessWidget {
  const PipelineTemplatePicker({
    super.key,
    required this.controller,
    this.compact = false,
  });

  final AutoGrabController controller;
  final bool compact;

  Future<void> _choose(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final current = controller.pipelineTemplate;
    var selected = current;
    final result = await showDialog<PipelineTemplate>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);
          final colors = theme.colorScheme;
          return AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 24,
            ),
            title: const Text('选择快捷方案'),
            content: SizedBox(
              width: 400,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '一键套用常用规则，保留已添加的课程和阶段。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final template in PipelineTemplate.values)
                    _TemplateOption(
                      template: template,
                      selected: selected == template,
                      onTap: () => setDialogState(() => selected = template),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: selected == null || selected == current
                    ? null
                    : () => Navigator.pop(context, selected),
                child: const Text('套用方案'),
              ),
            ],
          );
        },
      ),
    );
    if (context.mounted && result != null) controller.applyTemplate(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = controller.pipelineTemplate?.title ?? '自定义';
    if (compact) {
      return TextButton(
        onPressed: () => _choose(context),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          minimumSize: const Size(0, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.dashboard_customize_outlined,
              size: 15,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 5),
            Text(
              '快捷方案',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Icon(Icons.arrow_drop_down, size: 16, color: scheme.primary),
          ],
        ),
      );
    }
    return TextButton(
      onPressed: () => _choose(context),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      child: Row(
        children: [
          const Icon(Icons.dashboard_customize_outlined, size: 16),
          const SizedBox(width: 8),
          Expanded(child: Text('快捷方案', style: theme.textTheme.titleSmall)),
          Text(title),
          const Icon(Icons.arrow_drop_down, size: 18),
        ],
      ),
    );
  }
}

class _TemplateOption extends StatelessWidget {
  const _TemplateOption({
    required this.template,
    required this.selected,
    required this.onTap,
  });

  final PipelineTemplate template;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        color: selected
            ? colors.primaryContainer.withValues(alpha: 0.35)
            : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: selected ? colors.primary : colors.onSurfaceVariant,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(template.title, style: theme.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text(
                        template.description,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
