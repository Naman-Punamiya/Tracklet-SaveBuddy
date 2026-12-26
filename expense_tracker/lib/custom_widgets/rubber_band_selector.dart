import 'package:flutter/material.dart';

/// Wraps any selectable chip, tab, month/year tile, or segmented option with a
/// subtle rubber-band (squash-and-stretch) micro-interaction when [isSelected]
/// transitions from `false` to `true`.
///
/// Sequence (~420ms):
/// 1. Compresses horizontally (`scaleX: 0.92`) while stretching vertically
///    (`scaleY: 1.06`).
/// 2. Overshoots slightly in the opposite direction (`scaleX: 1.045`, `scaleY: 0.97`).
/// 3. Settles smoothly back to `(1.0, 1.0)`.
class RubberBandSelector extends StatefulWidget {
  final bool isSelected;
  final Widget child;
  final Duration duration;

  const RubberBandSelector({
    super.key,
    required this.isSelected,
    required this.child,
    this.duration = const Duration(milliseconds: 420),
  });

  @override
  State<RubberBandSelector> createState() => _RubberBandSelectorState();
}

class _RubberBandSelectorState extends State<RubberBandSelector>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleX;
  late final Animation<double> _scaleY;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 1.0,
    );

    _scaleX = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 0.92)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 22,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 0.92, end: 1.045)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 32,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.045, end: 0.985)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 26,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 0.985, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 20,
      ),
    ]).animate(_controller);

    _scaleY = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.06)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 22,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.06, end: 0.97)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 32,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 0.97, end: 1.01)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 26,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.01, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 20,
      ),
    ]).animate(_controller);
  }

  @override
  void didUpdateWidget(covariant RubberBandSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.duration != oldWidget.duration) {
      _controller.duration = widget.duration;
    }

    if (!oldWidget.isSelected && widget.isSelected) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = 1.0;
      } else {
        _controller.forward(from: 0.0);
      }
    } else if (oldWidget.isSelected && !widget.isSelected) {
      // Return previous selection cleanly to normal scale.
      _controller.value = 1.0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Transform.scale(
          scaleX: _scaleX.value,
          scaleY: _scaleY.value,
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
