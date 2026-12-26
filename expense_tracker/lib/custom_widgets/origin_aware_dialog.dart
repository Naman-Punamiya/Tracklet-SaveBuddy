import 'package:flutter/material.dart';

/// Screen geometry used to anchor an origin-aware dialog to its trigger widget.
@immutable
class OriginDialogGeometry {
  final Alignment alignment;
  final Offset initialOffset;

  const OriginDialogGeometry({
    required this.alignment,
    required this.initialOffset,
  });

  static const OriginDialogGeometry center = OriginDialogGeometry(
    alignment: Alignment.center,
    initialOffset: Offset.zero,
  );
}

/// Captures the global [Rect] of the triggering widget from [originKey] or
/// [originContext] using [RenderBox.localToGlobal]. Returns `null` if unavailable
/// or if the render box spans nearly the entire screen (e.g. a page-level context).
Rect? captureOriginRect({
  BuildContext? originContext,
  GlobalKey? originKey,
  Size? screenSize,
}) {
  final targetContext = originKey?.currentContext ?? originContext;
  if (targetContext == null || !targetContext.mounted) return null;
  final renderObject = targetContext.findRenderObject();
  if (renderObject is! RenderBox || !renderObject.hasSize) return null;
  final size = renderObject.size;
  if (size.isEmpty) return null;

  if (screenSize != null &&
      size.width >= screenSize.width * 0.8 &&
      size.height >= screenSize.height * 0.8) {
    return null;
  }

  final topLeft = renderObject.localToGlobal(Offset.zero);
  return topLeft & size;
}

/// Computes the dynamic scale [Alignment] and initial travel [Offset] from
/// [originRect] relative to [screenSize].
OriginDialogGeometry computeOriginDialogGeometry({
  required Rect? originRect,
  required Size screenSize,
}) {
  if (originRect == null || screenSize.isEmpty) {
    return OriginDialogGeometry.center;
  }

  final screenCenter = Offset(screenSize.width / 2, screenSize.height / 2);
  final dx = originRect.center.dx - screenCenter.dx;
  final dy = originRect.center.dy - screenCenter.dy;

  final nx = (dx / (screenSize.width / 2)).clamp(-1.0, 1.0);
  final ny = (dy / (screenSize.height / 2)).clamp(-1.0, 1.0);

  return OriginDialogGeometry(
    alignment: Alignment(nx, ny),
    initialOffset: Offset(dx * 0.42, dy * 0.42),
  );
}

/// Displays a dialog that expands from the exact [originRect] / [originContext] /
/// [originKey] that triggered it and shrinks back toward that origin on close.
Future<T?> showOriginDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  BuildContext? originContext,
  GlobalKey? originKey,
  Rect? originRect,
  bool barrierDismissible = true,
  String? barrierLabel,
  Color? barrierColor,
  bool useRootNavigator = true,
  Duration openDuration = const Duration(milliseconds: 480),
  Duration closeDuration = const Duration(milliseconds: 340),
}) {
  final screenSize = MediaQuery.sizeOf(context);
  final resolvedRect = originRect ??
      captureOriginRect(
        originContext: originContext ?? context,
        originKey: originKey,
        screenSize: screenSize,
      );
  final geometry = computeOriginDialogGeometry(
    originRect: resolvedRect,
    screenSize: screenSize,
  );
  final disableAnimations = MediaQuery.disableAnimationsOf(context);
  final effectiveBarrierColor = barrierColor ??
      DialogTheme.of(context).barrierColor ??
      const Color(0x9E000000);

  return Navigator.of(context, rootNavigator: useRootNavigator).push<T>(
    _OriginDialogRoute<T>(
      builder: builder,
      geometry: geometry,
      barrierDismissible: barrierDismissible,
      barrierLabel: barrierLabel ??
          MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: effectiveBarrierColor,
      transitionDuration: disableAnimations ? Duration.zero : openDuration,
      reverseTransitionDuration:
          disableAnimations ? Duration.zero : closeDuration,
      disableAnimations: disableAnimations,
    ),
  );
}

class _OriginDialogRoute<T> extends PopupRoute<T> {
  final WidgetBuilder builder;
  final OriginDialogGeometry geometry;
  @override
  final bool barrierDismissible;
  @override
  final String? barrierLabel;
  @override
  final Color? barrierColor;
  @override
  final Duration transitionDuration;
  @override
  final Duration reverseTransitionDuration;
  final bool disableAnimations;

  _OriginDialogRoute({
    required this.builder,
    required this.geometry,
    required this.barrierDismissible,
    required this.barrierLabel,
    required this.barrierColor,
    required this.transitionDuration,
    required this.reverseTransitionDuration,
    required this.disableAnimations,
  });

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return SafeArea(
      child: Builder(builder: builder),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (disableAnimations) {
      return child;
    }

    final isForward = animation.status != AnimationStatus.reverse;
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeInOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final scaleAnim = Tween<double>(begin: 0.25, end: 1.0).animate(curved);
    final offsetAnim = Tween<Offset>(
      begin: geometry.initialOffset,
      end: Offset.zero,
    ).animate(curved);
    final contentFade = CurvedAnimation(
      parent: animation,
      curve: isForward
          ? const Interval(0.18, 0.78, curve: Curves.easeOut)
          : const Interval(0.25, 1.0, curve: Curves.easeIn),
    );

    return AnimatedBuilder(
      animation: curved,
      builder: (context, innerChild) {
        return Transform.translate(
          offset: offsetAnim.value,
          child: Transform.scale(
            scale: scaleAnim.value,
            alignment: geometry.alignment,
            child: innerChild,
          ),
        );
      },
      child: FadeTransition(
        opacity: contentFade,
        child: child,
      ),
    );
  }
}
