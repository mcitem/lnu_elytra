import 'package:material_ui/material_ui.dart';

import '../../../app_theme.dart';
import '../../../services/course_library.dart';
import '../../../services/session.dart';
import '../recheck_selection_button.dart';

class CourseSearchEmptyState extends StatelessWidget {
  const CourseSearchEmptyState({
    super.key,
    required this.emptyQuery,
    required this.library,
    required this.searching,
    required this.onSearch,
  });

  final String? emptyQuery;
  final CourseLibrary library;
  final bool searching;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    if (emptyQuery != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          '未找到「$emptyQuery」的可选教学班',
          style: secondary,
          textAlign: TextAlign.center,
        ),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([library, session]),
      builder: (context, _) {
        final notOpen = session.selectionNotOpen;
        final recent = library.recentSearches;
        final saved = library.bookmarks;
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (notOpen || (recent.isEmpty && saved.isEmpty))
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Column(
                      children: [
                        Icon(
                          notOpen
                              ? Icons.lock_clock_outlined
                              : Icons.search_outlined,
                          size: 32,
                          color: notOpen
                              ? scheme.warning
                              : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          notOpen ? '选课尚未开放' : '搜索教学班',
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: notOpen ? scheme.warning : null,
                          ),
                        ),
                        if (notOpen) ...[
                          const SizedBox(height: 12),
                          const RecheckSelectionButton(),
                        ],
                      ],
                    ),
                  ),
                ),
              if (recent.isNotEmpty) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text('最近搜索', style: theme.textTheme.titleSmall),
                    ),
                    TextButton(
                      onPressed: library.clearRecentSearches,
                      child: const Text('清空'),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final q in recent)
                      ActionChip(
                        label: Text(
                          q,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: searching ? null : () => onSearch(q),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
              ],
              if (saved.isNotEmpty) ...[
                Text('已收藏课程', style: theme.textTheme.titleSmall),
                for (final entry in saved)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.inset,
                      borderRadius: AppMetrics.controlRadius,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.courseName ?? entry.keyword,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall,
                              ),
                              Text(
                                [?entry.teacher, ?entry.schedule].join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: secondary,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '搜索',
                          onPressed: searching
                              ? null
                              : () => onSearch(entry.id),
                          icon: const Icon(Icons.search, size: 17),
                        ),
                        IconButton(
                          tooltip: '取消收藏',
                          onPressed: () => library.removeBookmark(entry.id),
                          icon: Icon(
                            Icons.star_rounded,
                            color: scheme.warning,
                            size: 18,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}
