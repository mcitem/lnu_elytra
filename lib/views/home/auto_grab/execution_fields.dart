import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'auto_grab_controller.dart';

int? parseRetryMs(String text) {
  final value = int.tryParse(text);
  if (value == null ||
      value < minRetryIntervalMs ||
      value > maxRetryIntervalMs) {
    return null;
  }
  return value;
}

enum ExecutionLayout { inline, dialog }

class ExecutionFields extends StatelessWidget {
  const ExecutionFields({
    super.key,
    required this.layout,
    required this.strategy,
    required this.interval,
    required this.onStrategyChanged,
    required this.onIntervalChanged,
    this.onSubmit,
  });

  final ExecutionLayout layout;
  final GrabStrategy strategy;
  final TextEditingController interval;
  final ValueChanged<GrabStrategy> onStrategyChanged;
  final ValueChanged<String> onIntervalChanged;
  final ValueChanged<String>? onSubmit;

  String? get _error {
    final text = interval.text;
    if (parseRetryMs(text) != null) return null;
    return (int.tryParse(text) ?? 0) < minRetryIntervalMs
        ? '不低于 $minRetryIntervalMs ms'
        : '范围 $minRetryIntervalMs–$maxRetryIntervalMs ms';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dialog = layout == ExecutionLayout.dialog;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (strategy == GrabStrategy.pipeline)
          Text(
            dialog ? '当前为分阶段模式：阶段内并行，阶段间按序执行' : '分阶段模式：阶段内并行，阶段间按序执行',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else
          SegmentedButton<GrabStrategy>(
            showSelectedIcon: !dialog,
            segments: const [
              ButtonSegment(value: GrabStrategy.parallel, label: Text('并行')),
              ButtonSegment(value: GrabStrategy.sequential, label: Text('顺序')),
            ],
            selected: {strategy},
            onSelectionChanged: (s) => onStrategyChanged(s.single),
          ),
        SizedBox(height: dialog ? 14 : 12),
        TextField(
          controller: interval,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: '重试间隔',
            suffixText: 'ms',
            helperText: '不低于 $minRetryIntervalMs ms',
            errorText: _error,
            errorMaxLines: dialog ? null : 3,
            isDense: true,
            prefixIcon: const Icon(Icons.timer_outlined, size: 18),
          ),
          onChanged: onIntervalChanged,
          onSubmitted: onSubmit,
        ),
      ],
    );
  }
}
