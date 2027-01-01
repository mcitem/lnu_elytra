import 'package:material_ui/material_ui.dart';

/// Slides wizard steps along the horizontal axis in navigation order.
class StepTransition extends StatefulWidget {
  const StepTransition({
    super.key,
    required this.stepIndex,
    required this.child,
    this.duration = const Duration(milliseconds: 220),
    this.slideFraction = 0.06,
  });

  final int stepIndex;
  final Widget child;
  final Duration duration;
  final double slideFraction;

  @override
  State<StepTransition> createState() => _StepTransitionState();
}

class _StepTransitionState extends State<StepTransition> {
  bool _reverse = false;

  @override
  void didUpdateWidget(covariant StepTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.stepIndex != oldWidget.stepIndex) {
      _reverse = widget.stepIndex < oldWidget.stepIndex;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Zero-duration AnimatedSize can request layout during its own layout.
    if (MediaQuery.disableAnimationsOf(context) ||
        widget.duration == Duration.zero) {
      return widget.child;
    }
    final step = widget.child.key == null
        ? KeyedSubtree(key: ValueKey(widget.stepIndex), child: widget.child)
        : widget.child;
    final dx = _reverse ? -widget.slideFraction : widget.slideFraction;
    return ClipRect(
      child: AnimatedSize(
        duration: widget.duration,
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: widget.duration,
          reverseDuration: widget.duration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            clipBehavior: Clip.none,
            children: [...previous, ?current],
          ),
          transitionBuilder: (child, animation) {
            // A quick return can reuse a key that's still fading out.
            final incoming =
                child.key == step.key &&
                animation.status != AnimationStatus.reverse;
            final offset = Tween<Offset>(
              begin: Offset(incoming ? dx : -dx, 0),
              end: Offset.zero,
            ).animate(animation);
            // Only the incoming step sets the stack height, so a shorter
            // step starts shrinking the layout as soon as the fade begins.
            return Positioned(
              top: incoming ? null : 0,
              left: incoming ? null : 0,
              right: incoming ? null : 0,
              child: FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: offset,
                  child: IgnorePointer(
                    ignoring: !incoming,
                    child: ExcludeFocus(excluding: !incoming, child: child),
                  ),
                ),
              ),
            );
          },
          child: step,
        ),
      ),
    );
  }
}
