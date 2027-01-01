import 'package:material_ui/material_ui.dart';

import '../../app_theme.dart';
import '../../services/session.dart';
import '../../services/toaster.dart';
import 'auto_grab/auto_grab_controller.dart';
import 'auto_grab/auto_grab_tab.dart';
import 'manual_grab/manual_grab_tab.dart';
import 'workspace_mode_picker.dart';

/// Each queue survives navigation and resizes without sharing tasks.
class GrabWorkspace extends StatefulWidget {
  const GrabWorkspace({super.key, this.isMobile = false});

  final bool isMobile;

  @override
  State<GrabWorkspace> createState() => _GrabWorkspaceState();
}

class _GrabWorkspaceState extends State<GrabWorkspace> {
  GlobalKey _activeKey = GlobalKey();
  final _autoController = AutoGrabController(session);
  final _pipelineController = AutoGrabController(session)..enterStagedMode();

  WorkspaceMode? _mode;
  int _viewEpoch = 0;
  bool _forward = true;

  bool get _locked => _autoController.locked || _pipelineController.locked;

  void _onAvailability() {
    final pipeline = _mode == WorkspaceMode.pipeline;
    final controller = pipeline ? _pipelineController : _autoController;
    final start = pipeline
        ? session.pipelineScheduledOpenAt
        : session.scheduledOpenAt;
    if (controller.waitingForSchedule && controller.scheduledStartAt != start) {
      controller.cancelSchedule();
      if (session.isLoggedIn) toaster.info('开放时间已变更，原定时已取消，请重新启动');
    }
  }

  @override
  void initState() {
    super.initState();
    session.addListener(_onAvailability);
  }

  @override
  void dispose() {
    session.removeListener(_onAvailability);
    _autoController.dispose();
    _pipelineController.dispose();
    super.dispose();
  }

  void _selectMode(WorkspaceMode mode) {
    if (_locked) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _forward = true;
      _mode = mode;
      _viewEpoch++;
      _activeKey = GlobalKey();
    });
  }

  void _backToPicker() {
    if (_locked || _mode == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _forward = false;
      _mode = null;
      _viewEpoch++;
    });
  }

  Widget _buildCard(BuildContext context, Widget child) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.panel,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(8)),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _mode == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _backToPicker();
      },
      child: _buildAnimatedView(context),
    );
  }

  Widget _buildAnimatedView(BuildContext context) {
    final activeKey = ValueKey<(WorkspaceMode?, int)>((_mode, _viewEpoch));
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final child = KeyedSubtree(
      key: activeKey,
      child: _mode == null
          ? WorkspaceModePicker(onSelect: _selectMode)
          : _buildActiveMode(context, _mode!),
    );
    if (reducedMotion) return child;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.expand, children: [...previous, ?current]),
      transitionBuilder: (child, animation) {
        final outgoing =
            child.key != activeKey ||
            animation.status == AnimationStatus.reverse;
        final sign = _forward ? 1.0 : -1.0;
        final begin = Offset(outgoing ? -0.06 * sign : 0.06 * sign, 0);
        return SlideTransition(
          position: Tween<Offset>(
            begin: begin,
            end: Offset.zero,
          ).animate(animation),
          child: FadeTransition(
            opacity: animation,
            child: IgnorePointer(
              ignoring: outgoing,
              child: ExcludeFocus(excluding: outgoing, child: child),
            ),
          ),
        );
      },
      child: child,
    );
  }

  Widget _buildActiveMode(BuildContext context, WorkspaceMode mode) {
    final page = switch (mode) {
      WorkspaceMode.manual => ManualGrabTab(
        key: _activeKey,
        onBack: _backToPicker,
        embedded: !widget.isMobile,
      ),
      WorkspaceMode.simple || WorkspaceMode.pipeline => AutoGrabTab(
        key: _activeKey,
        controller: mode == WorkspaceMode.pipeline
            ? _pipelineController
            : _autoController,
        pipelineMode: mode == WorkspaceMode.pipeline,
        onBack: _backToPicker,
        embedded: !widget.isMobile,
      ),
    };
    if (widget.isMobile) return page;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: _buildCard(context, page),
        ),
      ),
    );
  }
}
