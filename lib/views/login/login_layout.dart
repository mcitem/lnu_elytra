import 'package:material_ui/material_ui.dart';

import '../../components/step_choices.dart';
import '../../components/step_transition.dart';
import '../../services/app_link.dart';

class LoginLayout extends StatelessWidget {
  const LoginLayout({
    super.key,
    required this.stepIndex,
    required this.enabled,
    required this.onBack,
    required this.footerAction,
    required this.child,
  });

  final int stepIndex;
  final bool enabled;
  final VoidCallback onBack;
  final Widget? footerAction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: stepIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && enabled) onBack();
      },
      child: StepLayout(
        children: [
          Text(
            'LNU Elytra',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 24),
          StepTransition(stepIndex: stepIndex, child: child),
          const SizedBox(height: 20),
          _buildFooterLinks(),
        ],
      ),
    );
  }

  Widget _buildFooterLinks() {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      children: [
        TextButton.icon(
          onPressed: enabled ? AppLink.help.open : null,
          icon: const Icon(Icons.help_outline, size: 16),
          label: const Text('帮助'),
        ),
        TextButton.icon(
          onPressed: enabled ? AppLink.github.open : null,
          icon: const Icon(Icons.code, size: 16),
          label: const Text('GitHub'),
        ),
        ?footerAction,
      ],
    );
  }
}
