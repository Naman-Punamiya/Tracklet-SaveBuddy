import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_dimensions.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_spacing.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/core/widgets/app_loading.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:google_fonts/google_fonts.dart';

/// Placement of a spotlight coachmark card relative to its highlighted widget.
enum CoachmarkPlacement {
  above,
  below,
}

/// Full-bleed welcome overlay displayed inside [HomePage]'s stack for first-time
/// users without pushing or replacing [HomePage] with a separate screen.
class OnboardingWelcomeOverlay extends StatelessWidget {
  final VoidCallback onGetStarted;
  final VoidCallback onSkip;
  final bool isBusy;

  const OnboardingWelcomeOverlay({
    super.key,
    required this.onGetStarted,
    required this.onSkip,
    this.isBusy = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    final bgColor =
        isDark ? AppColors.darkBackground : AppColors.lightBackground;
    final accent = isDark ? AppColors.primaryAccent : AppColors.primary;
    final ruleColor = isDark ? AppColors.borderDark : const Color(0xFF2D3748);
    final dividerColor = context.appBorder.withValues(alpha: 0.85);

    const steps = [
      (
        number: '1',
        title: 'Create a book',
        subtitle: 'One ledger for each part of your life.',
      ),
      (
        number: '2',
        title: 'Add your first entry',
        subtitle: 'Record what you spend or earn.',
      ),
      (
        number: '3',
        title: 'Watch it add up',
        subtitle: 'Your balance updates as you write.',
      ),
    ];

    return Material(
      color: bgColor,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isCompact = constraints.maxHeight < 680;
            return SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: IntrinsicHeight(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      AppSpacing.xLarge,
                      isCompact ? 4 : AppSpacing.small,
                      AppSpacing.xLarge,
                      isCompact ? AppSpacing.medium : AppSpacing.large,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: isBusy ? null : onSkip,
                            style: TextButton.styleFrom(
                              foregroundColor: context.appTextSecondary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              'Skip',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: context.appTextSecondary,
                              ),
                            ),
                          ),
                        ),
                        const Spacer(flex: 1),
                        Center(
                          child: _LedgerBookIllustration(
                            isDark: isDark,
                            compact: isCompact,
                          ),
                        ),
                        SizedBox(height: isCompact ? 14 : 22),
                        Text(
                          'Welcome to Tracklet SaveBuddy',
                          textAlign: TextAlign.center,
                          style: AppTextTheme.scriptSubtitle(
                            fontSize: isCompact ? 18.5 : 20,
                            color: accent,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Your money,\nwritten down.',
                          textAlign: TextAlign.center,
                          style: AppTextTheme.editorialTitle(
                            fontSize: isCompact ? 29 : 33,
                            color: context.appTextPrimary,
                          ).copyWith(height: 1.12),
                        ),
                        SizedBox(height: isCompact ? 14 : 24),
                        Container(height: 1.2, color: ruleColor),
                        for (int i = 0; i < steps.length; i++) ...[
                          Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: isCompact ? 10 : 14,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 34,
                                  child: Text(
                                    steps[i].number,
                                    style: GoogleFonts.newsreader(
                                      fontSize: isCompact ? 22 : 24,
                                      fontWeight: FontWeight.bold,
                                      color: accent,
                                      height: 1.05,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        steps[i].title,
                                        style: AppTextTheme.bodyLargeFor(context)
                                            .copyWith(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        steps[i].subtitle,
                                        style:
                                            AppTextTheme.bodyMediumFor(context)
                                                .copyWith(fontSize: 13.5),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Divider(height: 1, color: dividerColor),
                        ],
                        const Spacer(flex: 2),
                        SizedBox(height: isCompact ? 14 : 20),
                        SizedBox(
                          width: double.infinity,
                          height: AppDimensions.buttonHeight52,
                          child: ElevatedButton(
                            onPressed: isBusy ? null : onGetStarted,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: isDark
                                  ? const Color(0xFF052E23)
                                  : Colors.white,
                              elevation: 1,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: const Text(
                              'Get started',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.2,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _LedgerBookIllustration extends StatelessWidget {
  final bool isDark;
  final bool compact;

  const _LedgerBookIllustration({
    required this.isDark,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final coverColor =
        isDark ? const Color(0xFF1A4733) : const Color(0xFF234D3A);
    final detailColor = Colors.white.withValues(alpha: 0.24);
    final double width = compact ? 70 : 90;
    final double height = compact ? 92 : 118;

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: coverColor,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(6),
          bottomLeft: Radius.circular(6),
          topRight: Radius.circular(14),
          bottomRight: Radius.circular(14),
        ),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.16),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      child: Stack(
        children: [
          Positioned(
            left: compact ? 9 : 12,
            top: 0,
            bottom: 0,
            width: compact ? 4.5 : 5.5,
            child: ColoredBox(color: detailColor),
          ),
          Positioned(
            left: compact ? 26 : 34,
            top: compact ? 22 : 28,
            width: compact ? 26 : 34,
            height: 3.5,
            child: Container(
              decoration: BoxDecoration(
                color: detailColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Positioned(
            left: compact ? 26 : 34,
            top: compact ? 31 : 39,
            width: compact ? 18 : 22,
            height: 3.5,
            child: Container(
              decoration: BoxDecoration(
                color: detailColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Interactive spotlight coachmark overlay that dims the underlying screen
/// while punching a rounded highlight around [targetKey] and anchoring a
/// directional explanation bubble above or below it.
class OnboardingSpotlightOverlay extends StatefulWidget {
  final GlobalKey targetKey;
  final String stepLabel;
  final String title;
  final String description;
  final CoachmarkPlacement placement;
  final VoidCallback onGotIt;
  final VoidCallback onSkipTour;
  final EdgeInsets spotlightPadding;
  final double spotlightBorderRadius;
  final bool allowTargetTapThrough;
  final VoidCallback? onTargetTap;
  final bool isBusy;

  const OnboardingSpotlightOverlay({
    super.key,
    required this.targetKey,
    required this.stepLabel,
    required this.title,
    required this.description,
    required this.placement,
    required this.onGotIt,
    required this.onSkipTour,
    this.spotlightPadding = const EdgeInsets.all(7),
    this.spotlightBorderRadius = 28,
    this.allowTargetTapThrough = true,
    this.onTargetTap,
    this.isBusy = false,
  });

  @override
  State<OnboardingSpotlightOverlay> createState() =>
      _OnboardingSpotlightOverlayState();
}

class _OnboardingSpotlightOverlayState extends State<OnboardingSpotlightOverlay>
    with WidgetsBindingObserver {
  final GlobalKey _stackKey = GlobalKey();
  Rect? _targetRect;
  Size? _lastStackSize;
  Animation<double>? _routeAnimation;
  Animation<double>? _secondaryRouteAnimation;
  bool _measurementScheduled = false;
  int _missingTargetAttempts = 0;
  static const int _maxMissingTargetAttempts = 15;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleMeasurement();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final primary = route?.animation;
    final secondary = route?.secondaryAnimation;
    if (_routeAnimation != primary) {
      _routeAnimation?.removeListener(_onRouteAnimationTick);
      _routeAnimation = primary;
      _routeAnimation?.addListener(_onRouteAnimationTick);
    }
    if (_secondaryRouteAnimation != secondary) {
      _secondaryRouteAnimation?.removeListener(_onRouteAnimationTick);
      _secondaryRouteAnimation = secondary;
      _secondaryRouteAnimation?.addListener(_onRouteAnimationTick);
    }
    _scheduleMeasurement();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    _scheduleMeasurement();
  }

  @override
  void didUpdateWidget(covariant OnboardingSpotlightOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targetKey != widget.targetKey ||
        oldWidget.placement != widget.placement) {
      _targetRect = null;
      _missingTargetAttempts = 0;
    }
    _scheduleMeasurement();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _routeAnimation?.removeListener(_onRouteAnimationTick);
    _secondaryRouteAnimation?.removeListener(_onRouteAnimationTick);
    super.dispose();
  }

  void _onRouteAnimationTick() {
    if (!mounted) return;
    _scheduleMeasurement();
  }

  void _scheduleMeasurement() {
    if (_measurementScheduled) return;
    _measurementScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measurementScheduled = false;
      _measureTargetRect();
    });
  }

  void _measureTargetRect() {
    if (!mounted) return;
    final stackObj = _stackKey.currentContext?.findRenderObject();
    final targetObj = widget.targetKey.currentContext?.findRenderObject();
    if (stackObj is! RenderBox ||
        targetObj is! RenderBox ||
        !stackObj.attached ||
        !targetObj.attached ||
        !stackObj.hasSize ||
        !targetObj.hasSize) {
      if (_missingTargetAttempts < _maxMissingTargetAttempts) {
        _missingTargetAttempts++;
        _scheduleMeasurement();
      }
      return;
    }
    _missingTargetAttempts = 0;
    final topLeft =
        stackObj.globalToLocal(targetObj.localToGlobal(Offset.zero));
    final measured = topLeft & targetObj.size;
    if (_targetRect != measured) {
      setState(() {
        _targetRect = measured;
      });
    }
  }

  Rect? _paddedSpotlightRect(Size stackSize) {
    final raw = _targetRect;
    if (raw == null) return null;
    final p = widget.spotlightPadding;
    return Rect.fromLTRB(
      (raw.left - p.left).clamp(0.0, stackSize.width),
      (raw.top - p.top).clamp(0.0, stackSize.height),
      (raw.right + p.right).clamp(0.0, stackSize.width),
      (raw.bottom + p.bottom).clamp(0.0, stackSize.height),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;

    return LayoutBuilder(
      builder: (context, constraints) {
        final stackSize = constraints.biggest;
        if (_lastStackSize != stackSize) {
          _lastStackSize = stackSize;
          _scheduleMeasurement();
        }
        final spotlightRect = _paddedSpotlightRect(stackSize);

        return Stack(
          key: _stackKey,
          children: [
            // Dimmed backdrop with a cutout hole over the spotlight target.
            Positioned.fill(
              child: _SpotlightHitFilter(
                holeRect: widget.allowTargetTapThrough ? spotlightRect : null,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: CustomPaint(
                    painter: _SpotlightScrimPainter(
                      spotlightRect: spotlightRect,
                      borderRadius: widget.spotlightBorderRadius,
                      scrimColor: isDark
                          ? Colors.black.withValues(alpha: 0.70)
                          : const Color(0xFF141814).withValues(alpha: 0.56),
                      ringColor: isDark
                          ? AppColors.primaryAccent.withValues(alpha: 0.65)
                          : Colors.white.withValues(alpha: 0.92),
                    ),
                  ),
                ),
              ),
            ),
            if (!widget.allowTargetTapThrough &&
                spotlightRect != null &&
                widget.onTargetTap != null)
              Positioned.fromRect(
                rect: spotlightRect,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.isBusy ? null : widget.onTargetTap,
                ),
              ),
            _buildPositionedCoachmark(context, stackSize, spotlightRect),
          ],
        );
      },
    );
  }

  Widget _buildPositionedCoachmark(
    BuildContext context,
    Size stackSize,
    Rect? spotlightRect,
  ) {
    final double cardWidth = (stackSize.width - 40).clamp(240.0, 420.0);
    final double anchorCenterX = spotlightRect?.center.dx ??
        (widget.placement == CoachmarkPlacement.above
            ? stackSize.width - 56
            : stackSize.width / 2);
    final double cardLeft =
        (anchorCenterX - cardWidth / 2).clamp(20.0, stackSize.width - cardWidth - 20.0);
    final double pointerLocalX =
        (anchorCenterX - cardLeft).clamp(28.0, cardWidth - 28.0);

    const double gap = 12.0;

    if (widget.placement == CoachmarkPlacement.above) {
      final double bottomOffset = spotlightRect != null
          ? (stackSize.height - spotlightRect.top + gap)
              .clamp(24.0, stackSize.height - 60.0)
          : 120.0;
      final double maxCardHeight =
          (stackSize.height - bottomOffset - 16).clamp(120.0, stackSize.height);

      return Positioned(
        left: cardLeft,
        bottom: bottomOffset,
        width: cardWidth,
        child: AnimatedOpacity(
          opacity: spotlightRect != null ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxCardHeight),
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: _CoachmarkBubble(
                stepLabel: widget.stepLabel,
                title: widget.title,
                description: widget.description,
                placement: widget.placement,
                pointerLocalX: pointerLocalX,
                isBusy: widget.isBusy,
                onSkipTour: widget.onSkipTour,
                onGotIt: widget.onGotIt,
              ),
            ),
          ),
        ),
      );
    } else {
      final double topOffset = spotlightRect != null
          ? (spotlightRect.bottom + gap).clamp(24.0, stackSize.height - 120.0)
          : 220.0;
      final double maxCardHeight =
          (stackSize.height - topOffset - 16).clamp(120.0, stackSize.height);

      return Positioned(
        left: cardLeft,
        top: topOffset,
        width: cardWidth,
        child: AnimatedOpacity(
          opacity: spotlightRect != null ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxCardHeight),
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: _CoachmarkBubble(
                stepLabel: widget.stepLabel,
                title: widget.title,
                description: widget.description,
                placement: widget.placement,
                pointerLocalX: pointerLocalX,
                isBusy: widget.isBusy,
                onSkipTour: widget.onSkipTour,
                onGotIt: widget.onGotIt,
              ),
            ),
          ),
        ),
      );
    }
  }
}

class _SpotlightHitFilter extends SingleChildRenderObjectWidget {
  final Rect? holeRect;

  const _SpotlightHitFilter({
    required this.holeRect,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSpotlightHitFilter(holeRect: holeRect);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSpotlightHitFilter renderObject,
  ) {
    renderObject.holeRect = holeRect;
  }
}

class _RenderSpotlightHitFilter extends RenderProxyBox {
  Rect? _holeRect;

  _RenderSpotlightHitFilter({Rect? holeRect}) : _holeRect = holeRect;

  set holeRect(Rect? value) {
    _holeRect = value;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (_holeRect != null && _holeRect!.contains(position)) {
      return false;
    }
    return super.hitTest(result, position: position);
  }
}

class _SpotlightScrimPainter extends CustomPainter {
  final Rect? spotlightRect;
  final double borderRadius;
  final Color scrimColor;
  final Color ringColor;

  const _SpotlightScrimPainter({
    required this.spotlightRect,
    required this.borderRadius,
    required this.scrimColor,
    required this.ringColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fullRect = Offset.zero & size;
    final path = Path()..addRect(fullRect);

    RRect? hole;
    if (spotlightRect != null && !spotlightRect!.isEmpty) {
      hole = RRect.fromRectAndRadius(
        spotlightRect!,
        Radius.circular(borderRadius),
      );
      path
        ..addRRect(hole)
        ..fillType = PathFillType.evenOdd;
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = scrimColor
        ..style = PaintingStyle.fill,
    );

    if (hole != null) {
      canvas.drawRRect(
        hole,
        Paint()
          ..color = ringColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpotlightScrimPainter oldDelegate) {
    return oldDelegate.spotlightRect != spotlightRect ||
        oldDelegate.borderRadius != borderRadius ||
        oldDelegate.scrimColor != scrimColor ||
        oldDelegate.ringColor != ringColor;
  }
}

class _CoachmarkBubble extends StatelessWidget {
  final String stepLabel;
  final String title;
  final String description;
  final CoachmarkPlacement placement;
  final double pointerLocalX;
  final bool isBusy;
  final VoidCallback onSkipTour;
  final VoidCallback onGotIt;

  const _CoachmarkBubble({
    required this.stepLabel,
    required this.title,
    required this.description,
    required this.placement,
    required this.pointerLocalX,
    required this.isBusy,
    required this.onSkipTour,
    required this.onGotIt,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    final cardBg = isDark ? AppColors.darkSurface : const Color(0xFFFBF9F5);
    final accent = isDark ? AppColors.primaryAccent : AppColors.primary;

    final card = Material(
      color: cardBg,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.24),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(20),
          border: isDark
              ? Border.all(color: AppColors.borderDark, width: 1)
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              stepLabel,
              style: AppTextTheme.scriptSubtitle(
                fontSize: 18.5,
                color: accent,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              title,
              style: AppTextTheme.editorialTitle(
                fontSize: 23,
                color: context.appTextPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              description,
              style: AppTextTheme.bodyMediumFor(context).copyWith(
                fontSize: 14.5,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: isBusy ? null : onSkipTour,
                  style: TextButton.styleFrom(
                    foregroundColor: context.appTextSecondary,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Skip tour',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      color: context.appTextSecondary,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: isBusy ? null : onGotIt,
                  style: TextButton.styleFrom(
                    foregroundColor: accent,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Got it',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    final pointer = SizedBox(
      height: 9,
      width: double.infinity,
      child: CustomPaint(
        painter: _TrianglePointerPainter(
          color: cardBg,
          borderColor: isDark ? AppColors.borderDark : null,
          pointUp: placement == CoachmarkPlacement.below,
          centerX: pointerLocalX,
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: placement == CoachmarkPlacement.below
          ? [pointer, card]
          : [card, pointer],
    );
  }
}

class _TrianglePointerPainter extends CustomPainter {
  final Color color;
  final Color? borderColor;
  final bool pointUp;
  final double centerX;

  const _TrianglePointerPainter({
    required this.color,
    this.borderColor,
    required this.pointUp,
    required this.centerX,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const double halfWidth = 8.5;
    final double cx = centerX.clamp(halfWidth + 12, size.width - halfWidth - 12);
    final Path path = Path();
    if (pointUp) {
      path
        ..moveTo(cx - halfWidth, size.height)
        ..lineTo(cx, 0)
        ..lineTo(cx + halfWidth, size.height)
        ..close();
    } else {
      path
        ..moveTo(cx - halfWidth, 0)
        ..lineTo(cx + halfWidth, 0)
        ..lineTo(cx, size.height)
        ..close();
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill,
    );
    if (borderColor != null) {
      canvas.drawPath(
        path,
        Paint()
          ..color = borderColor!
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TrianglePointerPainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.pointUp != pointUp ||
        oldDelegate.centerX != centerX;
  }
}

/// Bottom sheet overlay displayed directly over [BookPage] for naming and
/// creating the user's first book during Step 1 of 2.
class OnboardingCreateBookSheetOverlay extends StatelessWidget {
  static const List<String> suggestions = [
    'Personal',
    'Household',
    'Trip',
    'Business',
  ];

  final TextEditingController nameController;
  final TextEditingController noteController;
  final String? nameError;
  final String? saveError;
  final bool isSaving;
  final ValueChanged<String> onNameChanged;
  final ValueChanged<String> onSelectSuggestion;
  final VoidCallback onSubmit;
  final VoidCallback onDismissToPrevious;

  const OnboardingCreateBookSheetOverlay({
    super.key,
    required this.nameController,
    required this.noteController,
    this.nameError,
    this.saveError,
    this.isSaving = false,
    required this.onNameChanged,
    required this.onSelectSuggestion,
    required this.onSubmit,
    required this.onDismissToPrevious,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    final sheetBg =
        isDark ? AppColors.darkSurface : AppColors.lightBackground;
    final fieldBg =
        isDark ? AppColors.darkBackground : Colors.white.withValues(alpha: 0.72);
    final accent = isDark ? AppColors.primaryAccent : AppColors.primary;
    final currentName = nameController.text.trim();
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final screenHeight = MediaQuery.sizeOf(context).height;

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: isSaving ? null : onDismissToPrevious,
            child: Container(
              color: isDark
                  ? Colors.black.withValues(alpha: 0.68)
                  : const Color(0xFF141814).withValues(alpha: 0.48),
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.only(bottom: viewInsets.bottom),
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0.0, end: 1.0),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) {
                return Transform.translate(
                  offset: Offset(0, 32 * (1.0 - value)),
                  child: child,
                );
              },
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 560,
                  maxHeight: screenHeight * 0.86,
                ),
                child: Material(
                  color: sheetBg,
                  elevation: 16,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(24)),
                  child: SafeArea(
                    top: false,
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(22, 10, 22, 20),
                      child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? AppColors.borderDark
                                  : const Color(0xFFD2CBC0),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Step 1 of 2',
                          style: AppTextTheme.scriptSubtitle(
                            fontSize: 19.5,
                            color: accent,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Name your book',
                          style: AppTextTheme.editorialTitle(
                            fontSize: 27,
                            color: context.appTextPrimary,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: fieldBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: nameError != null
                                  ? AppColors.expense
                                  : accent,
                              width: 1.4,
                            ),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 62,
                                child: Text(
                                  'Name',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: context.appTextSecondary,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: TextField(
                                  key: const Key('onboarding_book_name_field'),
                                  controller: nameController,
                                  onChanged: onNameChanged,
                                  textInputAction: TextInputAction.next,
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w500,
                                    color: context.appTextPrimary,
                                  ),
                                  decoration: const InputDecoration(
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    errorBorder: InputBorder.none,
                                    focusedErrorBorder: InputBorder.none,
                                    filled: false,
                                    isDense: true,
                                    contentPadding:
                                        EdgeInsets.symmetric(vertical: 12),
                                    hintText: 'e.g. Personal, Household',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (nameError != null) ...[
                          const SizedBox(height: 6),
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Text(
                              nameError!,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppColors.expense,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: fieldBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: context.appBorder,
                              width: 1.0,
                            ),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 62,
                                child: Text(
                                  'Note',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: context.appTextSecondary,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: TextField(
                                  key: const Key('onboarding_book_note_field'),
                                  controller: noteController,
                                  textInputAction: TextInputAction.done,
                                  onSubmitted: (_) {
                                    if (!isSaving) onSubmit();
                                  },
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: context.appTextPrimary,
                                  ),
                                  decoration: InputDecoration(
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    errorBorder: InputBorder.none,
                                    focusedErrorBorder: InputBorder.none,
                                    filled: false,
                                    isDense: true,
                                    contentPadding:
                                        const EdgeInsets.symmetric(vertical: 12),
                                    hintText: 'Optional, e.g. daily spending',
                                    hintStyle: TextStyle(
                                      fontSize: 14.5,
                                      color: context.appTextMuted,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Or start from an idea',
                          style: AppTextTheme.bodySmallFor(context)
                              .copyWith(fontSize: 13),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: suggestions.map((idea) {
                            final selected = currentName.toLowerCase() ==
                                idea.toLowerCase();
                            return GestureDetector(
                              onTap: isSaving
                                  ? null
                                  : () => onSelectSuggestion(idea),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: selected
                                      ? accent
                                      : (isDark
                                          ? AppColors.darkBackground
                                          : Colors.white),
                                  borderRadius: AppRadius.pill,
                                  border: Border.all(
                                    color:
                                        selected ? accent : context.appBorder,
                                  ),
                                ),
                                child: Text(
                                  idea,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: selected
                                        ? (isDark
                                            ? const Color(0xFF052E23)
                                            : Colors.white)
                                        : context.appTextPrimary,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        if (saveError != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            saveError!,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: AppColors.expense,
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          height: AppDimensions.buttonHeight52,
                          child: ElevatedButton(
                            onPressed: isSaving ? null : onSubmit,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: isDark
                                  ? const Color(0xFF052E23)
                                  : Colors.white,
                              elevation: 1,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: isSaving
                                ? AppButtonLoading(
                                    color: isDark
                                        ? const Color(0xFF052E23)
                                        : Colors.white,
                                  )
                                : const Text(
                                    'Create book',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        ),
      ],
    );
  }
}
