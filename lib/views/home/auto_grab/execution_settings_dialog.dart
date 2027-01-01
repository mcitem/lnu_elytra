import 'package:material_ui/material_ui.dart';

import 'auto_grab_controller.dart';
import 'execution_fields.dart';

class ExecutionSettingsDialog extends StatefulWidget {
  const ExecutionSettingsDialog({
    super.key,
    required this.staged,
    required this.initialStrategy,
    required this.initialInterval,
  });

  final bool staged;
  final GrabStrategy initialStrategy;
  final String initialInterval;

  @override
  State<ExecutionSettingsDialog> createState() =>
      _ExecutionSettingsDialogState();
}

class _ExecutionSettingsDialogState extends State<ExecutionSettingsDialog> {
  late GrabStrategy _strategy = widget.initialStrategy;
  late final TextEditingController _interval = TextEditingController(
    text: widget.initialInterval,
  );

  @override
  void dispose() {
    _interval.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final valid = parseRetryMs(_interval.text) != null;
    void submit() {
      if (!valid) return;
      Navigator.pop(context, (strategy: _strategy, interval: _interval.text));
    }

    return AlertDialog(
      scrollable: true,
      title: const Text('执行设置'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: ExecutionFields(
          layout: ExecutionLayout.dialog,
          strategy: widget.staged ? GrabStrategy.pipeline : _strategy,
          interval: _interval,
          onStrategyChanged: (value) => setState(() => _strategy = value),
          onIntervalChanged: (_) => setState(() {}),
          onSubmit: (_) => submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: valid ? submit : null, child: const Text('确定')),
      ],
    );
  }
}
