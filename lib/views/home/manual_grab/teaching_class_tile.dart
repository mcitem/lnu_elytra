import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_theme.dart';
import '../../../services/course_library.dart';
import '../../../services/toaster.dart';
import '../../../src/rust/third_party/lnu_elytra.dart';

class TeachingClassTile extends StatelessWidget {
  const TeachingClassTile({
    super.key,
    required this.course,
    required this.jxb,
    required this.grabbingDoId,
    required this.embedded,
    required this.library,
    required this.onGrab,
  });

  final Course course;
  final Jxb jxb;
  final String? grabbingDoId;
  final bool embedded;
  final CourseLibrary library;
  final VoidCallback onGrab;

  Future<void> _copyJxbId(String jxbId) async {
    try {
      await Clipboard.setData(ClipboardData(text: jxbId));
      toaster.success('已复制班号');
    } catch (_) {
      toaster.error('复制失败');
    }
  }

  SavedCourseEntry get _entry => SavedCourseEntry(
    keyword: jxb.jxbId,
    courseId: course.kchId,
    courseName: course.kcmc.trim().isEmpty ? null : course.kcmc.trim(),
    jxbId: jxb.jxbId,
    teacher: jxb.jsxx,
    schedule: jxb.sksj,
  );

  @override
  Widget build(BuildContext context) {
    final grabbing = grabbingDoId == jxb.doId;
    final anyGrabbing = grabbingDoId != null;

    Widget buildActions(BuildContext context) {
      final bookmarked = library.isBookmarked(jxb.jxbId);
      final btnHeight = embedded ? 32.0 : 36.0;
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            tooltip: bookmarked ? '取消收藏' : '收藏课程',
            icon: Icon(
              bookmarked ? Icons.star_rounded : Icons.star_outline_rounded,
              size: 18,
              color: bookmarked ? Theme.of(context).colorScheme.warning : null,
            ),
            onPressed: () => library.toggleBookmark(_entry),
          ),
          IconButton(
            tooltip: '复制班号',
            icon: const Icon(Icons.copy_outlined, size: 16),
            onPressed: () => _copyJxbId(jxb.jxbId),
            visualDensity: VisualDensity.compact,
          ),
          SizedBox(
            height: btnHeight,
            child: FilledButton.tonal(
              onPressed: anyGrabbing ? null : () => onGrab(),
              child: grabbing
                  ? const SizedBox(
                      height: 15,
                      width: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('抢课'),
            ),
          ),
        ],
      );
    }

    final actions = ListenableBuilder(
      listenable: library,
      builder: (context, _) => buildActions(context),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final info = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                jxb.jxbId,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              _buildMeta(context, Icons.person_outline, jxb.jsxx),
              const SizedBox(height: 2),
              _buildMeta(context, Icons.schedule, jxb.sksj),
            ],
          );
          if (constraints.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                info,
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: actions),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: info),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }

  Widget _buildMeta(BuildContext context, IconData icon, String text) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            text.isEmpty ? '—' : text,
            style: TextStyle(
              fontSize: 13,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
