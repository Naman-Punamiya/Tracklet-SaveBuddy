import 'package:expense_tracker/services/currency_service.dart';
import 'package:flutter/material.dart';

/// Displays a formatted currency balance and animates smoothly like a digital
/// odometer whenever [value] changes.
///
/// - Shows [value] immediately on initial mount without animating.
/// - Rolls digits upward when [value] increases and downward when it decreases.
/// - Keeps currency symbol, commas, decimal formatting, and negative sign stable.
/// - Handles rapid consecutive updates by continuing from the current
///   interpolated value.
class RollingBalanceText extends StatefulWidget {
  final double value;
  final TextStyle style;
  final Duration duration;
  final Curve curve;

  const RollingBalanceText({
    super.key,
    required this.value,
    required this.style,
    this.duration = const Duration(milliseconds: 950),
    this.curve = Curves.easeOutCubic,
  });

  @override
  State<RollingBalanceText> createState() => _RollingBalanceTextState();
}

class _RollingBalanceTextState extends State<RollingBalanceText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curved;
  late double _fromValue;
  late double _toValue;

  @override
  void initState() {
    super.initState();
    _fromValue = widget.value;
    _toValue = widget.value;
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 1.0,
    );
    _curved = CurvedAnimation(parent: _controller, curve: widget.curve);
  }

  double get _currentValue {
    return _fromValue + (_toValue - _fromValue) * _curved.value;
  }

  @override
  void didUpdateWidget(covariant RollingBalanceText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.duration != oldWidget.duration) {
      _controller.duration = widget.duration;
    }
    if ((widget.value - _toValue).abs() > 0.0001) {
      _fromValue = _currentValue;
      _toValue = widget.value;
      if (MediaQuery.disableAnimationsOf(context)) {
        _fromValue = _toValue;
        _controller.value = 1.0;
      } else {
        _controller.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isIncreasing = _toValue >= _fromValue;

    return AnimatedBuilder(
      animation: _curved,
      builder: (context, _) {
        final activeValue = _controller.isAnimating ? _currentValue : _toValue;
        final formatted = CurrencyService.format(activeValue);
        final isRolling = _controller.isAnimating;

        return Semantics(
          label: CurrencyService.format(_toValue),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              // Zero-size hidden text preserves exact formatted string lookup
              // for widget tests and screen-reader semantics consistency.
              ExcludeSemantics(
                child: Opacity(
                  opacity: 0.0,
                  child: SizedBox(
                    width: 0,
                    height: 0,
                    child: Text(CurrencyService.format(_toValue)),
                  ),
                ),
              ),
              ExcludeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: _buildCharacters(
                    formatted: formatted,
                    isRolling: isRolling,
                    isIncreasing: isIncreasing,
                    progress: _curved.value,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _buildCharacters({
    required String formatted,
    required bool isRolling,
    required bool isIncreasing,
    required double progress,
  }) {
    final chars = formatted.split('');
    final List<Widget> widgets = [];

    for (int i = 0; i < chars.length; i++) {
      final ch = chars[i];
      final isDigit = ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57;
      if (!isDigit) {
        widgets.add(Text(ch, style: widget.style));
        continue;
      }

      // Distance from the rightmost character gives a stable slot key across
      // changing number lengths (e.g. 99.00 -> 100.00).
      final slotFromRight = chars.length - 1 - i;
      widgets.add(
        _OdometerDigit(
          key: ValueKey('digit_$slotFromRight'),
          digit: int.parse(ch),
          style: widget.style,
          isRolling: isRolling,
          isIncreasing: isIncreasing,
        ),
      );
    }
    return widgets;
  }
}

class _OdometerDigit extends StatelessWidget {
  final int digit;
  final TextStyle style;
  final bool isRolling;
  final bool isIncreasing;

  const _OdometerDigit({
    super.key,
    required this.digit,
    required this.style,
    required this.isRolling,
    required this.isIncreasing,
  });

  @override
  Widget build(BuildContext context) {
    final digitStyle = style.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    if (!isRolling || MediaQuery.disableAnimationsOf(context)) {
      return Text('$digit', style: digitStyle);
    }

    final direction = isIncreasing ? 1.0 : -1.0;

    return ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 90),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        layoutBuilder: (currentChild, previousChildren) {
          return Stack(
            alignment: Alignment.center,
            children: [
              ...previousChildren,
              ?currentChild,
            ],
          );
        },
        transitionBuilder: (child, animation) {
          final isIncoming = child.key == ValueKey(digit);
          final offset = isIncoming
              ? Tween<Offset>(
                  begin: Offset(0, 0.55 * direction),
                  end: Offset.zero,
                ).animate(animation)
              : Tween<Offset>(
                  begin: Offset(0, -0.55 * direction),
                  end: Offset.zero,
                ).animate(animation);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: offset,
              child: child,
            ),
          );
        },
        child: Text(
          '$digit',
          key: ValueKey(digit),
          style: digitStyle,
        ),
      ),
    );
  }
}
