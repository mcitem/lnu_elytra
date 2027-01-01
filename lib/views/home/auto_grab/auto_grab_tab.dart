import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../app_theme.dart';
import '../../../services/session.dart';
import '../schedule_time_dialog.dart';
import 'auto_grab_controller.dart';
import 'execution_fields.dart';
import 'execution_settings_dialog.dart';
import 'grab_controls.dart';
import 'inline_task_add.dart';
import 'pipeline_nodes.dart';
import 'run_status_bar.dart';
import 'task_queue.dart';

class AutoGrabTab extends StatefulWidget {
  const AutoGrabTab({
    super.key,
    this.appSession,
    this.controller,
    this.pipelineMode = false,
    this.onBack,
    this.embedded = false,
  });

  final AppSession? appSession;
  final AutoGrabController? controller;

  /// `false` renders simple flat auto-grab; `true` renders the staged pipeline editor.
  final bool pipelineMode;

  /// Optional callback to return to the mode picker.
  final VoidCallback? onBack;

  /// When true, renders directly inside a parent card (desktop layout).
  final bool embedded;

  @override
  State<AutoGrabTab> createState() => _AutoGrabTabState();
}

class _AutoGrabTabState extends State<AutoGrabTab>
    with AutomaticKeepAliveClientMixin {
  static const double _kDesktopFooterBreakpoint = 800;

  @override
  bool get wantKeepAlive => true;

  late final bool _ownsController = widget.controller == null;
  late final AutoGrabController _controller = () {
    if (widget.controller != null) return widget.controller!;
    final controller = AutoGrabController(widget.appSession ?? session);
    if (widget.pipelineMode) controller.enterStagedMode();
    return controller;
  }();
  AppSession get _session => widget.appSession ?? session;
  bool get _locked => _controller.locked;
  DateTime? get _scheduledOpenAt =>
      _isPipeline ? _session.pipelineScheduledOpenAt : _session.scheduledOpenAt;
  bool get _hasStartTime => _scheduledOpenAt?.isAfter(DateTime.now()) ?? false;
  final _drafts = InlineTaskDraftStore();
  late final _interval = TextEditingController(
    text: '${_controller.retryIntervalMs}',
  );
  final _scroll = ScrollController();
  final _advanced = ExpansibleController();

  bool _advancedExpanded = false;
  late GrabStrategy _strategy = _controller.strategy;
  late int _lastRestoreVersion = _controller.restoreVersion;

  bool get _isPipeline => widget.pipelineMode;

  GrabStrategy get _effectiveStrategy =>
      _isPipeline ? GrabStrategy.pipeline : _strategy;

  int? get _retryMs => parseRetryMs(_interval.text);

  void _onControllerChanged() {
    if (_lastRestoreVersion == _controller.restoreVersion) return;
    _lastRestoreVersion = _controller.restoreVersion;
    if (!mounted) return;
    setState(() {
      _strategy = _controller.strategy;
      _interval.text = '${_controller.retryIntervalMs}';
    });
  }

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    if (_ownsController) _controller.dispose();
    _drafts.dispose();
    _interval.dispose();
    _scroll.dispose();
    _advanced.dispose();
    super.dispose();
  }

  void _startScheduled() {
    final time = _scheduledOpenAt;
    if (_locked || time == null || _retryMs == null) return;
    FocusScope.of(context).unfocus();
    _drafts.closeEmpty();
    _advanced.collapse();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _controller.scheduleStart(
      startAt: time,
      strategy: _effectiveStrategy,
      retryIntervalMs: _retryMs!,
    );
  }

  Future<void> _start([KeywordTask? only]) async {
    if (_locked || _controller.tasks.isEmpty) return;
    final retryMs = _retryMs;
    if (retryMs == null) {
      _advanced.expand();
      if (_scroll.hasClients) _scroll.jumpTo(0);
      return;
    }
    if (only == null && _hasStartTime) {
      _startScheduled();
      return;
    }
    FocusScope.of(context).unfocus();
    _drafts.closeEmpty();
    _advanced.collapse();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await _controller.start(
      strategy: _effectiveStrategy,
      retryIntervalMs: retryMs,
      only: only,
    );
  }

  Future<void> _confirmStop() async {
    final stop = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('停止抢课？'),
        content: const Text('停止后不再重试，已选中的课程会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('继续'),
          ),
          FilledButton(
            style: _stopStyle(dialogContext),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认停止'),
          ),
        ],
      ),
    );
    if (mounted && stop == true) _controller.cancel();
  }

  ButtonStyle _stopStyle(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FilledButton.styleFrom(
      backgroundColor: colors.destructive,
      foregroundColor: colors.onDestructive,
    );
  }

  Future<void> _showExecutionSettingsDialog() async {
    final result = await showDialog<({GrabStrategy strategy, String interval})>(
      context: context,
      builder: (_) => ExecutionSettingsDialog(
        staged: _isPipeline,
        initialStrategy: _strategy,
        initialInterval: _interval.text,
      ),
    );
    if (result != null && mounted) {
      setState(() {
        _strategy = result.strategy;
        _interval.text = result.interval;
      });
      _controller.setExecutionConfig(
        strategy: _isPipeline ? null : result.strategy,
        retryIntervalMs: parseRetryMs(result.interval),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    void start() => unawaited(_start());
    final body = ListenableBuilder(
      listenable: Listenable.merge([_controller, _session]),
      builder: (context, _) => LayoutBuilder(builder: _buildWorkspace),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(
          LogicalKeyboardKey.enter,
          control: true,
          includeRepeats: false,
        ): start,
        const SingleActivator(
          LogicalKeyboardKey.numpadEnter,
          control: true,
          includeRepeats: false,
        ): start,
      },
      child: widget.embedded ? body : SafeArea(top: false, bottom: false, child: body),
    );
  }

  Widget _buildWorkspace(BuildContext context, BoxConstraints constraints) {
    final running = _locked;
    final staged = _isPipeline;
    final compact =
        constraints.maxHeight < 23 * MediaQuery.textScalerOf(context).scale(16);
    final progress = running
        ? RunStatusBar(
            controller: _controller,
            strategy: _strategyLabel,
            intervalMs: _retryMs ?? minRetryIntervalMs,
          )
        : null;

    final usePinnedCardLayout =
        (widget.embedded ||
            constraints.maxWidth >= _kDesktopFooterBreakpoint) &&
        !compact;

    if (usePinnedCardLayout) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?progress,
          _buildListHeading(),
          const Divider(height: 1),
          Expanded(
            child: SingleChildScrollView(
              controller: _scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.symmetric(
                horizontal: 14,
                vertical: staged ? 12 : 4,
              ),
              child: _buildTaskContent(),
            ),
          ),
          _buildDesktopFooter(),
        ],
      );
    }

    // Mobile / compact height: keep inputs, settings, and tasks in one
    // SingleChildScrollView so opening the soft keyboard never unmounts,
    // collapses, or hides controls offstage; move only the action button into
    // the scroll view when height is tight.
    final showCompactInterval = widget.pipelineMode;
    final action = _buildActionButton();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact && progress != null) progress,
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (compact && progress != null) progress,
                _buildListHeading(showCompactInterval: showCompactInterval),
                if (!running && !showCompactInterval) _buildAdvanced(),
                const Divider(height: 1),
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: staged ? 12 : 16,
                    vertical: staged ? 8 : 4,
                  ),
                  child: _buildTaskContent(),
                ),
                if (compact) action,
              ],
            ),
          ),
        ),
        if (!compact) action,
      ],
    );
  }

  void _configureSchedule() => showScheduleTimeDialog(
    context,
    appSession: _session,
    pipeline: _isPipeline,
  );

  Widget _buildStartNode({required bool showConnector}) {
    return PipelineStartNode(
      scheduledAt: _controller.waitingForSchedule
          ? _controller.scheduledStartAt
          : _scheduledOpenAt,
      waiting: _controller.waitingForSchedule,
      locked: _locked,
      showConnector: showConnector,
      onConfigure: _configureSchedule,
      onClear: () => _session.setScheduledOpenAt(null, pipeline: _isPipeline),
    );
  }

  Widget _buildTaskContent() {
    _drafts.prune(_controller.stages);
    return TaskQueue(
      controller: _controller,
      drafts: _drafts,
      staged: _isPipeline,
      startNode: _buildStartNode(showConnector: _isPipeline),
      showStartNode: _hasStartTime || _controller.waitingForSchedule,
      onConfigureSchedule: _configureSchedule,
      canRetry: _retryMs != null,
      onRetry: _start,
    );
  }

  String get _strategyLabel {
    if (_isPipeline) {
      return '分阶段（${_controller.stages.length} 阶段）';
    }
    return _strategy == GrabStrategy.parallel ? '并行' : '顺序';
  }

  Widget _buildListHeading({bool showCompactInterval = false}) =>
      TaskQueueHeading(
        controller: _controller,
        pipelineMode: widget.pipelineMode,
        showCompactInterval: showCompactInterval,
        intervalMs: _retryMs ?? minRetryIntervalMs,
        onBack: widget.onBack,
        onSettings: _showExecutionSettingsDialog,
      );

  Widget _buildDesktopFooter() => DesktopGrabFooter(
    controller: _controller,
    appSession: _session,
    staged: _isPipeline,
    hasStartTime: _hasStartTime,
    settingsLabel: widget.pipelineMode
        ? '间隔 ${_retryMs ?? minRetryIntervalMs} ms'
        : '$_strategyLabel · ${_retryMs ?? minRetryIntervalMs} ms',
    onSettings: _showExecutionSettingsDialog,
    action: _cta(AppMetrics.controlHeightDesktop),
  );

  Widget _buildActionButton() => ColoredBox(
    color: Theme.of(context).colorScheme.panel,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: _cta(AppMetrics.controlHeightMobile),
          ),
        ),
      ],
    ),
  );

  Widget _cta(double height) {
    Widget button(BuildContext context) {
      final stopping = _controller.cancelRequested;
      final enabled = _controller.tasks.isNotEmpty && _retryMs != null;
      final (label, tip, icon, action) = switch ((
        _controller.waitingForSchedule,
        _controller.running,
      )) {
        (true, _) => (
          '取消定时',
          '取消定时',
          Icons.timer_off_outlined,
          _controller.cancelSchedule,
        ),
        (_, true) => (
          stopping ? '停止中…' : '停止',
          '停止抢课',
          Icons.stop_rounded,
          stopping ? null : _confirmStop,
        ),
        _ when enabled && _hasStartTime => (
          '定时开始',
          '将于 ${formatScheduleTime(_scheduledOpenAt!)} 自动开始抢课',
          Icons.timer_outlined,
          _startScheduled,
        ),
        _ => (
          '开始抢课',
          '开始抢课 (Ctrl+Enter)',
          Icons.play_arrow_rounded,
          enabled ? _start : null,
        ),
      };
      return Tooltip(
        message: tip,
        child: SizedBox(
          height: height,
          child: FilledButton.icon(
            style: (_locked ? _stopStyle(context) : FilledButton.styleFrom())
                .copyWith(
                  minimumSize: WidgetStatePropertyAll(Size(116, height)),
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 14),
                  ),
                ),
            icon: Icon(icon, size: 18),
            label: Text(label),
            onPressed: action,
          ),
        ),
      );
    }

    return !_locked && _hasStartTime
        ? LiveClock(builder: button)
        : button(context);
  }

  Widget _buildAdvanced() {
    final theme = Theme.of(context);
    final retryMs = _retryMs;
    return ExpansionTile(
      controller: _advanced,
      initiallyExpanded: _advancedExpanded,
      onExpansionChanged: (expanded) => _advancedExpanded = expanded,
      dense: true,
      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      shape: const Border(),
      collapsedShape: const Border(),
      title: Wrap(
        spacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('执行设置', style: theme.textTheme.bodyMedium),
          Text(
            retryMs != null ? '$_strategyLabel · $retryMs ms' : '请检查重试间隔',
            style: theme.textTheme.bodySmall?.copyWith(
              color: retryMs != null
                  ? theme.colorScheme.onSurfaceVariant
                  : theme.colorScheme.error,
            ),
          ),
        ],
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExecutionFields(
          layout: ExecutionLayout.inline,
          strategy: _effectiveStrategy,
          interval: _interval,
          onStrategyChanged: (value) {
            setState(() => _strategy = value);
            _controller.setExecutionConfig(strategy: value);
          },
          onIntervalChanged: (value) {
            setState(() {});
            final parsed = parseRetryMs(value);
            if (parsed != null) {
              _controller.setExecutionConfig(retryIntervalMs: parsed);
            }
          },
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => showScheduleTimeDialog(
            context,
            appSession: _session,
            pipeline: _isPipeline,
          ),
          icon: const Icon(Icons.schedule, size: 16),
          label: Text(
            _hasStartTime
                ? '定时开抢：${formatScheduleTime(_scheduledOpenAt!)}'
                : '定时开抢',
          ),
        ),
      ],
    );
  }
}
