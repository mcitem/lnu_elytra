import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/toaster.dart';

/// Floating Toast overlay. Mount once at the top of the widget tree (see `MyApp`);
/// listens to [toaster] and stacks Toasts above all routes and dialogs.
///
/// Anchors bottom-right on desktop widths (Windows-style notification corner)
/// and top-center on narrow/mobile screens.
class ToastOverlay extends StatelessWidget {
  const ToastOverlay({super.key, required this.child});

  static const double _kDesktopBreakpoint = 800;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final desktop = MediaQuery.sizeOf(context).width >= _kDesktopBreakpoint;
    return Stack(
      children: [
        child,
        Positioned(
          top: desktop ? null : 0,
          bottom: desktop ? 0 : null,
          left: desktop ? null : 0,
          right: 0,
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: desktop ? 16 : 12,
                vertical: desktop ? 16 : 8,
              ),
              child: AnimatedBuilder(
                animation: toaster,
                builder: (context, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: desktop
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.center,
                  children: [
                    for (final t in toaster.toasts)
                      _ToastItem(
                        key: ValueKey(t.id),
                        data: t,
                        fromBottom: desktop,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A single Toast. Manages its own lifecycle: plays an enter animation on mount,
/// auto-dismisses after [ToastData.duration], and removes data only after the
/// exit animation completes — so the list reflows smoothly when shrinking.
class _ToastItem extends StatefulWidget {
  const _ToastItem({
    super.key,
    required this.data,
    required this.fromBottom,
  });

  final ToastData data;
  final bool fromBottom;

  @override
  State<_ToastItem> createState() => _ToastItemState();
}

class _ToastItemState extends State<_ToastItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  late final CurvedAnimation _curve;
  late final Animation<Offset> _slide;
  Timer? _timer;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _curve = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _slide = Tween(
      begin: Offset(0, widget.fromBottom ? 0.25 : -0.25),
      end: Offset.zero,
    ).animate(_curve);
    _ctrl.forward();
    _timer = Timer(widget.data.duration, _dismiss);
  }

  Future<void> _dismiss() async {
    if (_leaving) return;
    _leaving = true;
    _timer?.cancel();
    if (mounted) await _ctrl.reverse();
    toaster.remove(widget.data.id);
  }

  @override
  void dispose() {
    _curve.dispose();
    _timer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizeTransition(
      sizeFactor: _curve,
      child: FadeTransition(
        opacity: _curve,
        child: SlideTransition(
          position: _slide,
          child: Padding(
            padding: EdgeInsets.only(
              top: widget.fromBottom ? 8 : 0,
              bottom: widget.fromBottom ? 0 : 8,
            ),
            child: _bubble(context),
          ),
        ),
      ),
    );
  }

  Widget _bubble(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (Color bg, Color fg, IconData icon) = switch (widget.data.type) {
      ToastType.success => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
        Icons.check_circle_outline,
      ),
      ToastType.error => (
        scheme.errorContainer,
        scheme.onErrorContainer,
        Icons.error_outline,
      ),
      ToastType.info => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
        Icons.info_outline,
      ),
    };
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.fromBottom ? 360 : 460),
      child: Material(
        color: bg,
        elevation: 3,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          side: BorderSide(color: fg.withValues(alpha: 0.14)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _dismiss,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 17, color: fg),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    widget.data.message,
                    style: TextStyle(color: fg, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
