import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Which controls the screen narration is talking about right now
/// ([NarrationTargets] ids). Set only by NarrationSpeakerButton while it
/// speaks; empty otherwise. Only one narration plays at a time.
abstract final class NarrationHighlight {
  static final ValueNotifier<Set<String>> active = ValueNotifier(const {});
}

/// Wraps an artisan control so it gently pops out and back (scale pulse plus
/// an outline) while the narration is speaking about [id]. Purely visual:
/// the layout, taps, focus and semantics of [child] are untouched (the scale
/// is a paint transform and the widget tree never changes shape).
class NarrationHighlightTarget extends StatefulWidget {
  const NarrationHighlightTarget({
    super.key,
    required this.id,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.shape = BoxShape.rectangle,
    this.alignment = Alignment.center,
  });

  final String id;
  final Widget child;

  /// Outline shape: [borderRadius] for rectangles, or a circle.
  final BorderRadius borderRadius;
  final BoxShape shape;

  /// Where the pop-out scales from.
  final Alignment alignment;

  /// How much bigger the control gets at the top of the pulse.
  static const double popScale = 1.08;

  @override
  State<NarrationHighlightTarget> createState() => _NarrationHighlightTargetState();
}

class _NarrationHighlightTargetState extends State<NarrationHighlightTarget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 550),
  );
  late final Animation<double> _curve = CurvedAnimation(parent: _pulse, curve: Curves.easeInOut);

  bool _active = false;

  @override
  void initState() {
    super.initState();
    NarrationHighlight.active.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(NarrationHighlightTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) _sync();
  }

  @override
  void dispose() {
    NarrationHighlight.active.removeListener(_sync);
    _pulse.dispose();
    super.dispose();
  }

  void _sync() {
    final active = NarrationHighlight.active.value.contains(widget.id);
    if (active == _active) return;
    _active = active;
    if (active) {
      // Pop out, back in, and repeat while this part is being spoken.
      _pulse.repeat(reverse: true);
    } else {
      // Settle back to normal.
      _pulse.animateTo(0, duration: const Duration(milliseconds: 200));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curve,
      child: widget.child,
      builder: (context, child) {
        final t = _curve.value;
        return Transform.scale(
          scale: 1 + (NarrationHighlightTarget.popScale - 1) * t,
          alignment: widget.alignment,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              shape: widget.shape,
              borderRadius: widget.shape == BoxShape.circle ? null : widget.borderRadius,
              border: Border.all(
                color: AppTheme.mustardGold.withValues(alpha: t),
                width: 3,
              ),
            ),
            child: child,
          ),
        );
      },
    );
  }
}
