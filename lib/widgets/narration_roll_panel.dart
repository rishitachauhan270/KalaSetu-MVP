import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'narration_highlight.dart';

/// A section that is a compact bar until opened, then smoothly rolls down to
/// its full content.
///
/// It opens on a tap, and on its own while the screen narration speaks about
/// a control inside it ([narrates] matches the ids in
/// [NarrationHighlight.active] — the same signal that drives the narration
/// highlight). It rolls closed again when the narration moves on, unless the
/// artisan opened it by hand. A tap always wins over the narration and never
/// affects the speech.
class NarrationRollPanel extends StatefulWidget {
  const NarrationRollPanel({
    super.key,
    required this.narrates,
    required this.collapsed,
    required this.expanded,
    this.openByHand,
  });

  /// Whether a narration target id belongs to this section.
  final bool Function(String id) narrates;

  /// The compact bar; call the given toggle to open.
  final Widget Function(VoidCallback toggle) collapsed;

  /// The full content; call the given toggle to close.
  final Widget Function(VoidCallback toggle) expanded;

  /// Optional hand-opened state the screen can also set (e.g. to reveal a
  /// field that needs attention). Owned by the caller when given.
  final ValueNotifier<bool>? openByHand;

  static const Duration rollDuration = Duration(milliseconds: 380);

  @override
  State<NarrationRollPanel> createState() => _NarrationRollPanelState();
}

class _NarrationRollPanelState extends State<NarrationRollPanel> {
  late ValueNotifier<bool> _byHand = widget.openByHand ?? ValueNotifier(false);

  // The narration is speaking about this section right now.
  bool _narrated = false;

  // Closed by hand during that narration: stays closed until it moves on.
  bool _closedDuringNarration = false;

  bool get _open => _byHand.value || (_narrated && !_closedDuringNarration);

  @override
  void initState() {
    super.initState();
    NarrationHighlight.active.addListener(_followNarration);
    _byHand.addListener(_rebuild);
    _narrated = _isNarrated();
  }

  @override
  void didUpdateWidget(NarrationRollPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.openByHand != widget.openByHand) {
      _byHand.removeListener(_rebuild);
      if (oldWidget.openByHand == null) _byHand.dispose();
      _byHand = widget.openByHand ?? ValueNotifier(false);
      _byHand.addListener(_rebuild);
    }
  }

  @override
  void dispose() {
    NarrationHighlight.active.removeListener(_followNarration);
    _byHand.removeListener(_rebuild);
    if (widget.openByHand == null) _byHand.dispose();
    super.dispose();
  }

  bool _isNarrated() => NarrationHighlight.active.value.any(widget.narrates);

  void _followNarration() {
    final narrated = _isNarrated();
    if (narrated == _narrated) return;
    setState(() {
      _narrated = narrated;
      if (!narrated) _closedDuringNarration = false;
    });
  }

  void _rebuild() => setState(() {});

  void _toggle() {
    if (_open) {
      _byHand.value = false;
      if (_narrated) setState(() => _closedDuringNarration = true);
    } else {
      setState(() => _closedDuringNarration = false);
      _byHand.value = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedCrossFade(
      duration: NarrationRollPanel.rollDuration,
      sizeCurve: Curves.easeInOutCubic,
      firstCurve: const Interval(0.0, 0.6, curve: Curves.easeOut),
      secondCurve: const Interval(0.2, 1.0, curve: Curves.easeIn),
      alignment: Alignment.topCenter,
      crossFadeState: _open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
      // Both full width, so neither state squeezes the other while rolling.
      firstChild: SizedBox(width: double.infinity, child: widget.collapsed(_toggle)),
      secondChild: SizedBox(width: double.infinity, child: widget.expanded(_toggle)),
    );
  }
}

/// The compact, tappable bar of a [NarrationRollPanel]: an icon in a tinted
/// circle, the section title and an open/close chevron.
class RollPanelBar extends StatelessWidget {
  const RollPanelBar({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.color = AppTheme.forestGreen,
    this.open = false,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final Color color;
  final bool open;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withValues(alpha: 0.35), width: 1.3),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textDark,
                  ),
                ),
              ),
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: NarrationRollPanel.rollDuration,
                child: Icon(Icons.expand_more_rounded, color: color, size: 28),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
