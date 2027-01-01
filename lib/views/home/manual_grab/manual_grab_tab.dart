import 'package:material_ui/material_ui.dart';

import '../../../app_theme.dart';
import '../../../models/grab_outcome.dart';
import '../../../services/course_library.dart';
import '../../../services/log_store.dart';
import '../../../services/session.dart';
import '../../../services/toaster.dart';
import '../../../src/rust/third_party/lnu_elytra.dart';
import '../../../src/rust/third_party/lnu_elytra/flutter.dart';
import 'course_search_empty_state.dart';
import 'teaching_class_tile.dart';

/// Course search and one-shot manual grabbing pane.
class ManualGrabTab extends StatefulWidget {
  const ManualGrabTab({
    super.key,
    this.appSession,
    this.courseLibrary,
    this.onBack,
    this.embedded = false,
  });

  final AppSession? appSession;
  final CourseLibrary? courseLibrary;
  final VoidCallback? onBack;

  final bool embedded;

  @override
  State<ManualGrabTab> createState() => _ManualGrabTabState();
}

class _ManualGrabTabState extends State<ManualGrabTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  AppSession get _session => widget.appSession ?? session;
  CourseLibrary get _library => widget.courseLibrary ?? courseLibrary;
  final _queryCtrl = TextEditingController();

  bool _searching = false;
  String? _error;
  String? _notice;
  Course? _course;
  int? _courseClientEpoch;
  String _lastQuery = '';
  String? _grabbingDoId;

  @override
  void initState() {
    super.initState();
    _session.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    if (_course == null || _courseClientEpoch == _session.clientEpoch) return;
    if (!mounted) return;
    setState(() {
      _course = null;
      _courseClientEpoch = null;
      _grabbingDoId = null;
      _notice = _session.isLoggedIn
          ? '会话已自动重登，旧搜索结果已清空，请重新搜索'
          : null;
    });
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _queryCtrl.text.trim();

    if (q.isEmpty) {
      setState(() {
        _course = null;
        _courseClientEpoch = null;
        _lastQuery = '';
        _notice = null;
        _error = '请输入课程号或教学班号';
      });
      return;
    }

    setState(() {
      _searching = true;
      _error = null;
      _notice = null;
    });

    try {
      final course = await _session.fetchCourses(q);
      if (!mounted) return;
      _library.recordSearch(q);
      setState(() {
        _course = course;
        _courseClientEpoch = _session.clientEpoch;
        _lastQuery = q;
      });
    } on FError catch (e) {
      if (!mounted) return;
      if (e.kind == FErrorKind.loginFailed) {
        logStore.error(_session.expiredMessage);
        _session.markExpired();
        return;
      }
      setState(() {
        _course = null;
        _courseClientEpoch = null;
        _error = switch (e.kind) {
          FErrorKind.notyetStarted => null,
          FErrorKind.jxbNotFound => '未找到「$q」',
          _ => '搜索失败：${e.error}',
        };
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _course = null;
        _courseClientEpoch = null;
        _error = '搜索失败：$e';
      });
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _grab(Course course, Jxb jxb) async {
    if (_courseClientEpoch != _session.clientEpoch) {
      setState(() {
        _course = null;
        _courseClientEpoch = null;
        _notice = '会话已自动重登，旧搜索结果已清空，请重新搜索';
      });
      return;
    }
    setState(() {
      _grabbingDoId = jxb.doId;
      _notice = null;
    });
    try {
      final resp = await _session.selectCourse(
        course: course,
        courseDoId: jxb.doId,
        retryAfterRelogin: false,
      );
      if (!mounted) return;
      _showResult(resp);
    } on SessionReloggedInException {
      if (!mounted) return;
      setState(() {
        _course = null;
        _courseClientEpoch = null;
        _notice = '会话已自动重登，旧搜索结果已清空，请重新搜索';
      });
      return;
    } on FError catch (e) {
      if (e.kind == FErrorKind.loginFailed) {
        logStore.error(_session.expiredMessage);
        _session.markExpired();
        return;
      }
      if (mounted) {
        _snack(
          e.kind == FErrorKind.notyetStarted
              ? '选课尚未开放，请稍后重试'
              : '抢课失败：${e.error}',
          isError: true,
        );
      }
    } catch (e) {
      if (mounted) _snack('抢课失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _grabbingDoId = null);
    }
  }

  void _showResult(SelectCourseResponse resp) {
    final outcome = classifyResponse(resp);
    final ok =
        outcome == GrabOutcome.success ||
        outcome == GrabOutcome.alreadySelected;
    final text = outcome == GrabOutcome.success ? '选课成功' : (resp.msg ?? '选课失败');
    _snack(text, isError: !ok);
  }

  void _snack(String msg, {bool isError = false}) {
    if (isError) {
      toaster.error(msg);
    } else {
      toaster.success(msg);
    }
  }

  String _resultSummary(Course course) {
    final name = course.kcmc.trim();
    final id = '课程号 ${course.kchId}';
    return name.isEmpty ? id : '$name · $id';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final body = LayoutBuilder(builder: _buildPane);
    return widget.embedded ? body : SafeArea(child: body);
  }

  Widget _buildPane(BuildContext context, BoxConstraints constraints) {
    final compact =
        constraints.maxHeight < 15 * MediaQuery.textScalerOf(context).scale(16);
    if (compact || !widget.embedded) {
      return _buildScrollLayout(context);
    }
    return _buildStructuredLayout(context);
  }

  Widget _buildStructuredLayout(BuildContext context) {
    final course = _course;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeading(theme),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildSearchRow(),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: scheme.error)),
              ] else if (_notice != null) ...[
                const SizedBox(height: 8),
                Text(
                  _notice!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: course == null || course.jxb.isEmpty
              ? SingleChildScrollView(child: _emptyState())
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Text(
                        _resultSummary(course),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                        itemCount: course.jxb.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, i) =>
                            _buildJxbTile(course, course.jxb[i]),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildScrollLayout(BuildContext context) {
    final course = _course;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(child: _buildHeading(theme)),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: _buildSearchRow(),
          ),
        ),
        if (_error != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(_error!, style: TextStyle(color: scheme.error)),
            ),
          )
        else if (_notice != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                _notice!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        const SliverToBoxAdapter(child: Divider(height: 1)),
        if (course == null || course.jxb.isEmpty)
          SliverToBoxAdapter(child: _emptyState())
        else ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(
                _resultSummary(course),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            sliver: SliverList.separated(
              itemCount: course.jxb.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) => _buildJxbTile(course, course.jxb[i]),
            ),
          ),
        ],
      ],
    );
  }

  void _repeatSearch(String query) {
    _queryCtrl.text = query;
    _search();
  }

  Widget _emptyState() => CourseSearchEmptyState(
    emptyQuery: _course == null ? null : _lastQuery,
    library: _library,
    searching: _searching,
    onSearch: _repeatSearch,
  );

  Widget _buildHeading(ThemeData theme) {
    final count = _course?.jxb.length ?? 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(widget.onBack != null ? 8 : 16, 12, 16, 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: AppMetrics.controlHeightDesktop,
        ),
        child: Row(
          children: [
            if (widget.onBack != null) ...[
              IconButton(
                tooltip: '切换抢课方式',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.arrow_back, size: 19),
                onPressed: widget.onBack,
              ),
              const SizedBox(width: 2),
            ],
            Semantics(
              header: true,
              child: Text(
                '手动抢课',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 8),
              Text(
                '$count 个班',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSearchRow() {
    final buttonHeight = widget.embedded
        ? AppMetrics.controlHeightDesktop
        : AppMetrics.controlHeightMobile;
    return Row(
      children: [
        Expanded(
          child: Semantics(
            label: '搜索课程号或教学班号',
            child: SizedBox(
              height: buttonHeight,
              child: TextField(
                controller: _queryCtrl,
                enabled: !_searching,
                style: Theme.of(context).textTheme.bodyMedium,
                textAlignVertical: TextAlignVertical.center,
                onChanged: (_) => setState(() {
                  _error = null;
                  _notice = null;
                }),
                decoration: InputDecoration(
                  hintText: '课程号或教学班号',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _course == null && _queryCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          icon: const Icon(Icons.close, size: 16),
                          onPressed: _searching
                              ? null
                              : () => setState(() {
                                  _queryCtrl.clear();
                                  _course = null;
                                  _courseClientEpoch = null;
                                  _error = null;
                                  _notice = null;
                                  _lastQuery = '';
                                }),
                        ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 0,
                  ),
                ),
                onSubmitted: (_) {
                  if (!_searching) _search();
                },
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: buttonHeight,
          child: OutlinedButton(
            onPressed: _searching ? null : _search,
            style: OutlinedButton.styleFrom(
              minimumSize: Size(68, buttonHeight),
            ),
            child: _searching
                ? const SizedBox(
                    height: 16,
                    width: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('搜索'),
          ),
        ),
      ],
    );
  }

  Widget _buildJxbTile(Course course, Jxb jxb) => TeachingClassTile(
    course: course,
    jxb: jxb,
    grabbingDoId: _grabbingDoId,
    embedded: widget.embedded,
    library: _library,
    onGrab: () => _grab(course, jxb),
  );
}
