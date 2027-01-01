import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_theme.dart';
import 'auto_grab_controller.dart';

/// Per-stage inline composer state owned by the tab so layout transitions
/// preserve unfinished course and filter inputs.
class InlineTaskDraft extends ChangeNotifier {
  final keyword = TextEditingController();
  final teacher = TextEditingController();
  final time = TextEditingController();
  final keywordFocus = FocusNode();

  bool _editing = false;
  bool get editing => _editing;

  bool _showFilters = false;
  bool get showFilters => _showFilters;

  bool _duplicate = false;
  bool get duplicate => _duplicate;

  bool _addedAny = false;
  bool get addedAny => _addedAny;

  int get filterCount =>
      (teacher.text.trim().isNotEmpty ? 1 : 0) +
      (time.text.trim().isNotEmpty ? 1 : 0);

  void open() {
    if (_editing) return;
    _editing = true;
    _duplicate = false;
    _addedAny = false;
    notifyListeners();
  }

  void toggleFilters() {
    _showFilters = !_showFilters;
    notifyListeners();
  }

  void clearDuplicate() {
    if (!_duplicate) return;
    _duplicate = false;
    notifyListeners();
  }

  void markDuplicate() {
    if (_duplicate) return;
    _duplicate = true;
    notifyListeners();
  }

  void resetInputs({required bool keepOpen}) {
    keyword.clear();
    teacher.clear();
    time.clear();
    _duplicate = false;
    if (keepOpen) {
      _addedAny = true;
    } else {
      _editing = false;
      _showFilters = false;
      _addedAny = false;
    }
    notifyListeners();
  }

  void close() => resetInputs(keepOpen: false);

  @override
  void dispose() {
    keyword.dispose();
    teacher.dispose();
    time.dispose();
    keywordFocus.dispose();
    super.dispose();
  }
}

/// Holds one [InlineTaskDraft] per stage ID so stage edits stay isolated and
/// survive responsive layout rebuilds.
class InlineTaskDraftStore {
  final _drafts = <int, InlineTaskDraft>{};

  InlineTaskDraft forStage(GrabStage stage) =>
      _drafts.putIfAbsent(stage.id, InlineTaskDraft.new);

  void prune(Iterable<GrabStage> stages) {
    final ids = stages.map((s) => s.id).toSet();
    final stale = _drafts.keys.where((id) => !ids.contains(id)).toList();
    for (final id in stale) {
      _drafts.remove(id)?.dispose();
    }
  }

  void closeEmpty() {
    for (final draft in _drafts.values) {
      if (draft.editing &&
          draft.keyword.text.trim().isEmpty &&
          draft.filterCount == 0) {
        draft.close();
      }
    }
  }

  void dispose() {
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    _drafts.clear();
  }
}

/// Inline course composer embedded inside a stage card or the flat task queue.
///
/// Supports continuous multi-course entry (Enter / Add keeps the composer open
/// for the next course), optional teacher/time filters, Escape / Cancel to
/// discard, and tap-outside to auto-commit non-empty input and close.
class InlineTaskAdd extends StatefulWidget {
  const InlineTaskAdd({
    super.key,
    required this.controller,
    required this.stage,
    required this.draft,
    this.inStageCard = false,
  });

  final AutoGrabController controller;
  final GrabStage stage;
  final InlineTaskDraft draft;
  final bool inStageCard;

  @override
  State<InlineTaskAdd> createState() => _InlineTaskAddState();
}

class _InlineTaskAddState extends State<InlineTaskAdd> {
  InlineTaskDraft get _draft => widget.draft;

  void _keepVisible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  void _open() {
    if (widget.controller.locked) return;
    _draft.open();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _draft.editing) _draft.keywordFocus.requestFocus();
    });
    _keepVisible();
  }

  void _cancel() {
    _draft.close();
  }

  void _dismissIfEmpty() {
    if (!_draft.editing) return;
    if (_draft.keyword.text.trim().isEmpty && _draft.filterCount == 0) {
      _draft.close();
    }
  }

  void _submit({required bool keepOpen}) {
    if (!_draft.editing || widget.controller.locked) return;
    final value = _draft.keyword.text.trim();
    if (value.isEmpty) {
      _draft.close();
      return;
    }
    final added = widget.controller.addFromInput(
      value,
      teacherFilter: _draft.teacher.text,
      timeFilter: _draft.time.text,
      stage: widget.stage,
    );
    if (added) {
      _draft.resetInputs(keepOpen: keepOpen);
      if (keepOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _draft.editing) _draft.keywordFocus.requestFocus();
        });
        _keepVisible();
      }
    } else {
      _draft.markDuplicate();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_draft, _draft.keyword, _draft.teacher, _draft.time]),
      builder: (context, _) {
        if (!_draft.editing) return _buildCollapsed(context);
        return _buildComposer(context);
      },
    );
  }

  Widget _buildCollapsed(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final compact = AppMetrics.useCompactDensity(context);
    final empty = widget.stage.tasks.isEmpty;
    final rowHeight = compact ? 38.0 : AppMetrics.touchTargetMobile;

    if (!widget.inStageCard && empty) {
      return Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 16),
        child: Center(
          child: SizedBox(
            height: compact
                ? AppMetrics.controlHeightDesktop
                : AppMetrics.controlHeightMobile,
            child: FilledButton.tonalIcon(
              onPressed: _open,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加课程'),
            ),
          ),
        ),
      );
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: widget.inStageCard
            ? BorderRadius.zero
            : AppMetrics.controlRadius,
        onTap: _open,
        child: Container(
          height: rowHeight,
          padding: EdgeInsets.symmetric(
            horizontal: widget.inStageCard ? 12 : 8,
          ),
          alignment: widget.inStageCard && empty
              ? Alignment.center
              : Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add, size: 17, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                '添加课程',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildComposer(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final compact = AppMetrics.useCompactDensity(context);
    final filterCount = _draft.filterCount;
    final filterHighlighted = _draft.showFilters || filterCount > 0;
    final hasKeyword = _draft.keyword.text.trim().isNotEmpty;
    final cancelLabel = _draft.addedAny && !hasKeyword ? '完成' : '取消';

    final flushInStage = widget.inStageCard && !compact;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
      child: TapRegion(
        onTapUpOutside: (_) => _dismissIfEmpty(),
        child: Container(
          margin: flushInStage
              ? EdgeInsets.zero
              : widget.inStageCard
              ? const EdgeInsets.all(8)
              : EdgeInsets.only(
                  top: widget.stage.tasks.isEmpty ? 8 : 6,
                  bottom: 8,
                ),
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          decoration: BoxDecoration(
            color: widget.inStageCard ? scheme.panel : scheme.inset,
            borderRadius: flushInStage ? null : BorderRadius.circular(8),
            border: flushInStage
                ? Border(
                    top: BorderSide(
                      color: _draft.duplicate
                          ? scheme.error.withValues(alpha: 0.7)
                          : scheme.outlineVariant,
                      width: _draft.duplicate ? 1.5 : 1,
                    ),
                  )
                : Border.all(
                    color: _draft.duplicate
                        ? scheme.error.withValues(alpha: 0.65)
                        : scheme.primary.withValues(alpha: 0.45),
                  ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                label: '添加课程',
                child: TextField(
                  controller: _draft.keyword,
                  focusNode: _draft.keywordFocus,
                  autofocus: true,
                  style: theme.textTheme.bodyMedium,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => _draft.clearDuplicate(),
                  onEditingComplete: () {},
                  onSubmitted: (_) => _submit(keepOpen: true),
                  decoration: InputDecoration(
                    hintText: '课程号或教学班号（如 77101504）',
                    isDense: true,
                    prefixIcon: const Icon(
                      Icons.playlist_add_rounded,
                      size: 18,
                    ),
                    errorText: _draft.duplicate ? '列表中已有相同任务' : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _draft.showFilters
                    ? _buildFilters()
                    : const SizedBox(width: double.infinity),
              ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  Tooltip(
                    message: _draft.showFilters
                        ? '收起教师与时间筛选'
                        : filterCount > 0
                        ? '已启用 $filterCount 项筛选（教师/时间），点击修改'
                        : '按教师或上课时间筛选教学班',
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        foregroundColor: filterHighlighted
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        textStyle: theme.textTheme.bodySmall,
                      ),
                      onPressed: () {
                        _draft.toggleFilters();
                        if (_draft.showFilters) _keepVisible();
                      },
                      icon: Icon(
                        _draft.showFilters
                            ? Icons.expand_less
                            : Icons.filter_alt_outlined,
                        size: 16,
                      ),
                      label: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_draft.showFilters ? '收起筛选' : '筛选'),
                          if (filterCount > 0) ...[
                            const SizedBox(width: 5),
                            Badge.count(
                              count: filterCount,
                              backgroundColor: scheme.primary,
                              textColor: scheme.onPrimary,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: _cancel,
                        child: Text(cancelLabel),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        height: compact ? 30 : 34,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: Size(56, compact ? 30 : 34),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: hasKeyword
                              ? () => _submit(keepOpen: true)
                              : null,
                          child: const Text('添加'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilters() {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final teacher = TextField(
            controller: _draft.teacher,
            onChanged: (_) => _draft.clearDuplicate(),
            decoration: const InputDecoration(
              labelText: '教师（可选）',
              hintText: '如 张三',
              isDense: true,
              prefixIcon: Icon(Icons.person_outline, size: 18),
            ),
            onSubmitted: (_) => _submit(keepOpen: true),
          );
          final time = TextField(
            controller: _draft.time,
            onChanged: (_) => _draft.clearDuplicate(),
            decoration: const InputDecoration(
              labelText: '上课时间（可选）',
              hintText: '如 星期四第9-10节',
              isDense: true,
              prefixIcon: Icon(Icons.schedule, size: 18),
            ),
            onSubmitted: (_) => _submit(keepOpen: true),
          );
          if (constraints.maxWidth < 380) {
            return Column(
              children: [teacher, const SizedBox(height: 12), time],
            );
          }
          return Row(
            children: [
              Expanded(child: teacher),
              const SizedBox(width: 8),
              Expanded(child: time),
            ],
          );
        },
      ),
    );
  }
}
