import 'dart:async';

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:flutter/material.dart';

/// Explicit sequential animation states for [AnimatedSaveButton].
enum SaveButtonState {
  idle,
  morphing,
  successTick,
  saving,
  error,
}

/// Reusable animated Save button with a strict 3-phase sequential flow:
/// 1. [SaveButtonState.morphing] (480ms): shrinks rectangular button into a
///    circle while preserving its original color (no loader or tick).
/// 2. [SaveButtonState.successTick] (400ms draw + 350ms hold): draws a white
///    checkmark with a subtle spring scale inside the circle.
/// 3. [SaveButtonState.saving]: executes [onSave] after the tick completes;
///    transitions to [SaveButtonState.error] on failure so the user can retry.
class AnimatedSaveButton extends StatefulWidget {
  final bool enabled;
  final bool Function()? onValidate;
  final Future<bool> Function() onSave;
  final String label;
  final double height;
  final double? idleWidth;
  final double idleBorderRadius;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final Color? disabledBackgroundColor;
  final Color? disabledForegroundColor;
  final TextStyle? textStyle;
  final Key? buttonKey;
  final double elevation;

  const AnimatedSaveButton({
    super.key,
    this.enabled = true,
    this.onValidate,
    required this.onSave,
    this.label = 'Save',
    this.height = 48,
    this.idleWidth,
    this.idleBorderRadius = 14,
    this.backgroundColor,
    this.foregroundColor,
    this.disabledBackgroundColor,
    this.disabledForegroundColor,
    this.textStyle,
    this.buttonKey,
    this.elevation = 1,
  });

  @override
  State<AnimatedSaveButton> createState() => AnimatedSaveButtonState();
}

class AnimatedSaveButtonState extends State<AnimatedSaveButton>
    with SingleTickerProviderStateMixin {
  static const Duration morphDuration = Duration(milliseconds: 480);
  static const Duration tickDuration = Duration(milliseconds: 400);
  static const Duration tickHoldDuration = Duration(milliseconds: 350);
  static const Duration errorResetDuration = Duration(milliseconds: 900);

  SaveButtonState _state = SaveButtonState.idle;
  SaveButtonState get state => _state;

  Timer? _phaseTimer;
  Timer? _errorResetTimer;
  late final AnimationController _shakeController;
  late final Animation<double> _shakeOffset;

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    _shakeOffset = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: -6.0), weight: 18),
      TweenSequenceItem(tween: Tween(begin: -6.0, end: 6.0), weight: 24),
      TweenSequenceItem(tween: Tween(begin: 6.0, end: -4.0), weight: 22),
      TweenSequenceItem(tween: Tween(begin: -4.0, end: 3.0), weight: 18),
      TweenSequenceItem(tween: Tween(begin: 3.0, end: 0.0), weight: 18),
    ]).animate(
      CurvedAnimation(parent: _shakeController, curve: Curves.easeOut),
    );
  }

  @override
  void dispose() {
    _phaseTimer?.cancel();
    _errorResetTimer?.cancel();
    _shakeController.dispose();
    super.dispose();
  }

  /// Triggers the sequential Save animation and operation if currently enabled
  /// and idle/error. Safe against rapid repeated taps and disabled state.
  Future<void> triggerSave() async {
    if (!widget.enabled) return;
    if (_state != SaveButtonState.idle && _state != SaveButtonState.error) {
      return;
    }
    _errorResetTimer?.cancel();

    if (widget.onValidate != null && !widget.onValidate!()) {
      return;
    }

    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      setState(() => _state = SaveButtonState.saving);
      await _executeSave(disableAnimations: true);
      return;
    }

    // PHASE 1 — RECTANGLE TO CIRCLE (480ms, original color, no loader/tick)
    setState(() => _state = SaveButtonState.morphing);
    final morphDone = await _waitPhase(morphDuration);
    if (!morphDone || !mounted) return;

    // PHASE 2 — TICK ANIMATION (400ms draw + 350ms hold)
    setState(() => _state = SaveButtonState.successTick);
    final tickDone = await _waitPhase(tickDuration + tickHoldDuration);
    if (!tickDone || !mounted) return;

    // PHASE 3 — ACTUAL SAVE OPERATION
    setState(() => _state = SaveButtonState.saving);
    await _executeSave(disableAnimations: false);
  }

  Future<bool> _waitPhase(Duration duration) {
    final completer = Completer<bool>();
    _phaseTimer?.cancel();
    _phaseTimer = Timer(duration, () {
      if (!completer.isCompleted) completer.complete(true);
    });
    return completer.future;
  }

  Future<void> _executeSave({required bool disableAnimations}) async {
    bool succeeded = false;
    try {
      succeeded = await widget.onSave();
    } catch (_) {
      succeeded = false;
    }
    if (!mounted) return;

    if (succeeded) {
      setState(() => _state = SaveButtonState.idle);
    } else {
      setState(() => _state = SaveButtonState.error);
      if (!disableAnimations) {
        _shakeController.forward(from: 0.0);
      }
      _errorResetTimer?.cancel();
      _errorResetTimer = Timer(errorResetDuration, () {
        if (mounted && _state == SaveButtonState.error) {
          setState(() => _state = SaveButtonState.idle);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final isSubmitting = _state == SaveButtonState.morphing ||
        _state == SaveButtonState.successTick ||
        _state == SaveButtonState.saving;
    final isCircle = isSubmitting;
    final isInteractive = widget.enabled &&
        (_state == SaveButtonState.idle || _state == SaveButtonState.error);

    final idleBg = widget.backgroundColor ?? context.appButtonBg;
    final idleFg = widget.foregroundColor ?? context.appOnPrimary;
    final disabledBg = widget.disabledBackgroundColor ??
        (isDark ? const Color(0xFF2B322E) : const Color(0xFFD5D1C8));
    final disabledFg = widget.disabledForegroundColor ??
        (isDark ? AppColors.textMutedDark : const Color(0xFF6B706B));

    final Color currentBg;
    final Color currentFg;
    if (_state == SaveButtonState.error && widget.enabled) {
      currentBg = AppColors.expense;
      currentFg = Colors.white;
    } else if (!isSubmitting && !widget.enabled) {
      currentBg = disabledBg;
      currentFg = disabledFg;
    } else {
      currentBg = idleBg;
      currentFg = idleFg;
    }

    final borderRadius = BorderRadius.circular(
      isCircle ? widget.height / 2 : widget.idleBorderRadius,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxAvailableWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : (widget.idleWidth ?? 120.0);
        final resolvedIdleWidth = widget.idleWidth ?? maxAvailableWidth;
        final targetWidth = isCircle ? widget.height : resolvedIdleWidth;

        return AnimatedBuilder(
          animation: _shakeOffset,
          builder: (context, child) {
            return Transform.translate(
              offset: Offset(_shakeOffset.value, 0),
              child: child,
            );
          },
          child: Center(
            child: AnimatedContainer(
              duration: disableAnimations ? Duration.zero : morphDuration,
              curve: Curves.easeInOutCubic,
              width: targetWidth,
              height: widget.height,
              child: ElevatedButton(
                key: widget.buttonKey,
                onPressed: isInteractive ? triggerSave : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: currentBg,
                  disabledBackgroundColor: currentBg,
                  foregroundColor: currentFg,
                  disabledForegroundColor: currentFg,
                  elevation: isInteractive ? widget.elevation : 0,
                  animationDuration: disableAnimations
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(borderRadius: borderRadius),
                ),
                child: Center(
                  child: AnimatedSwitcher(
                    duration: disableAnimations
                        ? Duration.zero
                        : const Duration(milliseconds: 140),
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeIn,
                    child: _buildInnerContent(currentFg),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildInnerContent(Color fgColor) {
    switch (_state) {
      case SaveButtonState.morphing:
        return const SizedBox.shrink(key: ValueKey('save_btn_morphing'));
      case SaveButtonState.successTick:
      case SaveButtonState.saving:
        final checkSize = (widget.height * 0.48).clamp(18.0, 26.0);
        return _AnimatedCheckmark(
          key: const ValueKey('save_btn_tick'),
          size: checkSize,
          color: Colors.white,
          duration: tickDuration,
        );
      case SaveButtonState.idle:
      case SaveButtonState.error:
        return Padding(
          key: ValueKey('save_btn_${_state.name}'),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: (widget.textStyle ??
                    const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ))
                .copyWith(color: fgColor),
          ),
        );
    }
  }
}

class _AnimatedCheckmark extends StatefulWidget {
  final double size;
  final Color color;
  final Duration duration;

  const _AnimatedCheckmark({
    super.key,
    required this.size,
    required this.color,
    required this.duration,
  });

  @override
  State<_AnimatedCheckmark> createState() => _AnimatedCheckmarkState();
}

class _AnimatedCheckmarkState extends State<_AnimatedCheckmark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _drawProgress;
  late final Animation<double> _bounceScale;
  late final Animation<double> _fadeIn;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    );
    _fadeIn = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.35, curve: Curves.easeOut),
    );
    _drawProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.05, 0.85, curve: Curves.easeOutCubic),
    );
    _bounceScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 0.72, end: 1.14)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 58,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.14, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 42,
      ),
    ]).animate(_controller);
    _controller.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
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
      builder: (context, _) {
        return FadeTransition(
          opacity: _fadeIn,
          child: Transform.scale(
            scale: _bounceScale.value,
            child: CustomPaint(
              size: Size.square(widget.size),
              painter: _CheckmarkPainter(
                progress: _drawProgress.value,
                color: widget.color,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CheckmarkPainter extends CustomPainter {
  final double progress;
  final Color color;

  const _CheckmarkPainter({
    required this.progress,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.width * 0.13).clamp(2.2, 3.2)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path()
      ..moveTo(size.width * 0.18, size.height * 0.52)
      ..lineTo(size.width * 0.42, size.height * 0.74)
      ..lineTo(size.width * 0.84, size.height * 0.28);

    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return;

    final metric = metrics.first;
    final extracted = metric.extractPath(0.0, metric.length * progress);
    canvas.drawPath(extracted, paint);
  }

  @override
  bool shouldRepaint(covariant _CheckmarkPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}
