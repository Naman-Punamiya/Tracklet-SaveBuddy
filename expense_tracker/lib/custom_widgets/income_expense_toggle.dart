import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// Segmented pill toggle for switching between Expense (`isCredit == false`)
/// and Income (`isCredit == true`) with a spring-driven sliding indicator,
/// subtle launch compression, and synchronized theme color transitions.
class IncomeExpenseToggle extends StatefulWidget {
  final bool isCredit;
  final ValueChanged<bool> onChanged;

  const IncomeExpenseToggle({
    super.key,
    required this.isCredit,
    required this.onChanged,
  });

  @override
  State<IncomeExpenseToggle> createState() => _IncomeExpenseToggleState();
}

class _IncomeExpenseToggleState extends State<IncomeExpenseToggle>
    with TickerProviderStateMixin {
  static const SpringDescription _spring = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 27.5,
  );

  late final AnimationController _positionController;
  late final AnimationController _bounceController;
  late final Animation<double> _scaleX;
  late final Animation<double> _scaleY;
  late final Listenable _mergedAnimation;

  @override
  void initState() {
    super.initState();
    _positionController = AnimationController.unbounded(
      vsync: this,
      value: widget.isCredit ? 1.0 : 0.0,
    );
    _bounceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
      value: 1.0,
    );

    _scaleX = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 0.91)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 20,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.91, end: 1.035)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 42,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.035, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 38,
      ),
    ]).animate(_bounceController);

    _scaleY = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 0.94)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 20,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.94, end: 1.02)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 42,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.02, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 38,
      ),
    ]).animate(_bounceController);

    _mergedAnimation = Listenable.merge([_positionController, _bounceController]);
  }

  @override
  void didUpdateWidget(covariant IncomeExpenseToggle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isCredit != oldWidget.isCredit) {
      _animateToMode(widget.isCredit);
    }
  }

  void _animateToMode(bool isCredit) {
    final target = isCredit ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _positionController.value = target;
      _bounceController.value = 1.0;
      return;
    }

    final currentVelocity = _positionController.velocity.clamp(-6.0, 6.0);
    final simulation = SpringSimulation(
      _spring,
      _positionController.value,
      target,
      currentVelocity,
    );
    _positionController.animateWith(simulation).then((_) {
      if (mounted && !_positionController.isAnimating) {
        _positionController.value = target;
      }
    });
    _bounceController.forward(from: 0.0);
  }

  void _handleTap(bool targetIsCredit) {
    if (widget.isCredit == targetIsCredit) return;
    widget.onChanged(targetIsCredit);
  }

  @override
  void dispose() {
    _positionController.dispose();
    _bounceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final trackColor = isDark ? AppColors.darkCard : const Color(0xFFEDE8DF);
    final unselectedTextColor =
        isDark ? AppColors.textSecondaryDark : const Color(0xFF4B5563);
    final expenseAccent = AppColors.expense;
    final incomeAccent = isDark ? AppColors.primaryButtonDark : AppColors.income;
    final onAccent = context.appOnPrimary;

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 260),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: trackColor,
          borderRadius: BorderRadius.circular(999),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final tabWidth = constraints.maxWidth / 2;
            return AnimatedBuilder(
              animation: _mergedAnimation,
              builder: (context, _) {
                final pos = _positionController.value;
                final clampedT = pos.clamp(0.0, 1.0);
                final indicatorColor =
                    Color.lerp(expenseAccent, incomeAccent, clampedT)!;

                final expenseProgress = 1.0 - clampedT;
                final incomeProgress = clampedT;

                final expenseFg = Color.lerp(
                  unselectedTextColor,
                  onAccent,
                  expenseProgress,
                )!;
                final incomeFg = Color.lerp(
                  unselectedTextColor,
                  onAccent,
                  incomeProgress,
                )!;

                final expenseWeight = FontWeight.lerp(
                  FontWeight.w500,
                  FontWeight.w700,
                  expenseProgress,
                )!;
                final incomeWeight = FontWeight.lerp(
                  FontWeight.w500,
                  FontWeight.w700,
                  incomeProgress,
                )!;

                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: pos * tabWidth,
                      top: 0,
                      bottom: 0,
                      width: tabWidth,
                      child: Transform.scale(
                        scaleX: _scaleX.value,
                        scaleY: _scaleY.value,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: indicatorColor,
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: [
                              BoxShadow(
                                color: indicatorColor.withValues(alpha: 0.28),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: _ToggleSegment(
                            label: 'Expense',
                            icon: AppIcons.expense,
                            selected: !widget.isCredit,
                            foregroundColor: expenseFg,
                            fontWeight: expenseWeight,
                            onTap: () => _handleTap(false),
                          ),
                        ),
                        Expanded(
                          child: _ToggleSegment(
                            label: 'Income',
                            icon: AppIcons.income,
                            selected: widget.isCredit,
                            foregroundColor: incomeFg,
                            fontWeight: incomeWeight,
                            onTap: () => _handleTap(true),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _ToggleSegment extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final Color foregroundColor;
  final FontWeight fontWeight;
  final VoidCallback onTap;

  const _ToggleSegment({
    required this.label,
    required this.icon,
    required this.selected,
    required this.foregroundColor,
    required this.fontWeight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: foregroundColor,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: fontWeight,
                    color: foregroundColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
