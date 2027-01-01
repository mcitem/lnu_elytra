import 'package:material_ui/material_ui.dart';

import '../../components/step_choices.dart';
import '../../components/step_header.dart';

/// Top-level course-grabbing workflow chosen from the post-login landing view.
enum WorkspaceMode { manual, simple, pipeline }

class WorkspaceModePicker extends StatelessWidget {
  const WorkspaceModePicker({super.key, required this.onSelect});

  final ValueChanged<WorkspaceMode> onSelect;

  @override
  Widget build(BuildContext context) {
    return StepLayout(
      children: [
        const StepHeader(title: '选择抢课方式'),
        const SizedBox(height: 12),
        StepChoice(
          icon: Icons.search_rounded,
          title: '手动抢课',
          subtitle: '选定教学班，提交一次',
          onTap: () => onSelect(WorkspaceMode.manual),
        ),
        const SizedBox(height: 10),
        StepChoice(
          icon: Icons.bolt_rounded,
          title: '自动抢课',
          subtitle: '按队列自动重试',
          onTap: () => onSelect(WorkspaceMode.simple),
        ),
        const SizedBox(height: 10),
        StepChoice(
          icon: Icons.account_tree_outlined,
          title: '编排模式',
          subtitle: '按阶段抢课，支持备选课与先后顺序',
          onTap: () => onSelect(WorkspaceMode.pipeline),
        ),
      ],
    );
  }
}
