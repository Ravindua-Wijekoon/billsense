import 'package:flutter/material.dart';

/// Adds tactile press feedback (a subtle scale-down + dim) to custom tappable
/// widgets that aren't Material buttons. Material buttons already ripple, so
/// use this for `GestureDetector`-style buttons (header pills, cards, chips).
///
/// Drop-in replacement for `GestureDetector(onTap: ..., child: ...)`.
/// When [onTap] is null the child renders inert with no feedback.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.scale = 0.96,
    this.pressedOpacity = 0.85,
    this.behavior = HitTestBehavior.deferToChild,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// How the underlying [GestureDetector] participates in hit testing.
  final HitTestBehavior behavior;

  /// Scale applied while pressed (1.0 = no shrink).
  final double scale;

  /// Opacity applied while pressed (1.0 = no dim).
  final double pressedOpacity;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (widget.onTap == null || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    const duration = Duration(milliseconds: 90);
    return GestureDetector(
      behavior: widget.behavior,
      onTap: widget.onTap,
      onTapDown: enabled ? (_) => _setPressed(true) : null,
      onTapUp: enabled ? (_) => _setPressed(false) : null,
      onTapCancel: enabled ? () => _setPressed(false) : null,
      child: AnimatedScale(
        scale: _pressed ? widget.scale : 1.0,
        duration: duration,
        curve: Curves.easeOut,
        child: AnimatedOpacity(
          opacity: _pressed ? widget.pressedOpacity : 1.0,
          duration: duration,
          child: widget.child,
        ),
      ),
    );
  }
}
