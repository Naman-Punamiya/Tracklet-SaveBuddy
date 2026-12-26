import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/custom_widgets/book_expand_route.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/expense_page.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/expense_report.dart';
import 'package:expense_tracker/pages/Onboarding/onboarding_overlay.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/onboarding_service.dart';
import 'package:flutter/material.dart';

class BookInsideHomePage extends StatefulWidget {
  final String email;
  final String password;
  final String bookId;
  final String bookName;
  final String bookSubtitle;
  final Color? indicatorColor;
  final OnboardingStage? initialOnboardingStage;
  final String? onboardingOwnerScope;
  final OnboardingService? onboardingService;
  final ExpenseRepository? expenseRepository;
  final CategoryRepository? categoryRepository;

  const BookInsideHomePage({
    super.key,
    required this.email,
    this.password = '',
    required this.bookId,
    required this.bookName,
    this.bookSubtitle = '',
    this.indicatorColor,
    this.initialOnboardingStage,
    this.onboardingOwnerScope,
    this.onboardingService,
    this.expenseRepository,
    this.categoryRepository,
  });

  @override
  State<BookInsideHomePage> createState() => _BookInsideHomePageState();
}

class _BookInsideHomePageState extends State<BookInsideHomePage> {
  int currentIndex = 0;
  final GlobalKey _addExpenseFabKey = GlobalKey();
  final ValueNotifier<int> _onboardingOpenAddTrigger = ValueNotifier<int>(0);
  late bool _showAddEntryCoachmark;
  late bool _isOnboardingTourActive;
  bool _isDismissingOnboarding = false;

  @override
  void initState() {
    super.initState();
    _showAddEntryCoachmark =
        widget.initialOnboardingStage == OnboardingStage.explainRecords;
    _isOnboardingTourActive =
        widget.initialOnboardingStage == OnboardingStage.explainRecords ||
            widget.initialOnboardingStage == OnboardingStage.addExpense;
  }

  @override
  void dispose() {
    _onboardingOpenAddTrigger.dispose();
    super.dispose();
  }

  void _advanceFromAddEntryCoachmark() {
    if (!mounted) return;
    setState(() {
      _showAddEntryCoachmark = false;
    });
    _onboardingOpenAddTrigger.value += 1;
  }

  Future<void> _skipOnboardingTour() async {
    if (_isDismissingOnboarding) return;
    setState(() => _isDismissingOnboarding = true);
    try {
      final scope = widget.onboardingOwnerScope;
      if (scope != null && scope.isNotEmpty) {
        await (widget.onboardingService ?? OnboardingService.instance)
            .markDismissed(ownerScope: scope);
      }
      if (!mounted) return;
      setState(() {
        _showAddEntryCoachmark = false;
        _isOnboardingTourActive = false;
      });
    } finally {
      if (mounted) {
        setState(() => _isDismissingOnboarding = false);
      }
    }
  }

  void _handleOnboardingCompletedOrDismissed() {
    if (!mounted) return;
    setState(() {
      _showAddEntryCoachmark = false;
      _isOnboardingTourActive = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final navBg = isDark ? AppColors.darkSurface : AppColors.lightBackground;
    final activeColor =
        isDark ? AppColors.primaryAccent : const Color(0xFF065F46);
    final inactiveColor = isDark ? AppColors.textMuted : const Color(0xFF6B7280);

    final pages = [
      ExpensePage(
        email: widget.email,
        password: widget.password,
        bookId: widget.bookId,
        bookName: widget.bookName,
        bookSubtitle: widget.bookSubtitle,
        addExpenseFabKey: _addExpenseFabKey,
        isOnboardingActive: _isOnboardingTourActive,
        showAmountCoachmarkOnAdd: _isOnboardingTourActive,
        onboardingOwnerScope: widget.onboardingOwnerScope,
        onboardingService: widget.onboardingService,
        expenseRepository: widget.expenseRepository,
        categoryRepository: widget.categoryRepository,
        onboardingOpenAddTrigger: _onboardingOpenAddTrigger,
        onAddExpenseSheetOpening: () {
          if (_showAddEntryCoachmark && mounted) {
            setState(() => _showAddEntryCoachmark = false);
          }
        },
        onOnboardingCompletedOrDismissed: _handleOnboardingCompletedOrDismissed,
      ),
      ExpenseReport(
        bookId: widget.bookId,
        email: widget.email,
        password: widget.password,
        bookName: widget.bookName,
      ),
    ];

    return Stack(
      children: [
        Positioned.fill(
          child: Hero(
            tag: bookHeroTag(widget.bookId),
            createRectTween: createBookRectTween,
            flightShuttleBuilder: (
              flightContext,
              animation,
              flightDirection,
              fromHeroContext,
              toHeroContext,
            ) =>
                buildBookFlightShuttle(
              flightContext,
              animation,
              flightDirection,
              fromHeroContext,
              toHeroContext,
              bookName: widget.bookName,
              indicatorColor: widget.indicatorColor,
            ),
            child: ColoredBox(
              color:
                  isDark ? AppColors.darkBackground : AppColors.lightBackground,
            ),
          ),
        ),
        Scaffold(
          backgroundColor:
              isDark ? AppColors.darkBackground : AppColors.lightBackground,
          body: pages[currentIndex],
          bottomNavigationBar: Container(
            decoration: BoxDecoration(
              color: navBg,
              border: Border(
                top: BorderSide(
                  color: isDark ? AppColors.borderDark : AppColors.borderLight,
                  width: 0.6,
                ),
              ),
            ),
            child: SafeArea(
              child: BottomNavigationBar(
                currentIndex: currentIndex,
                elevation: 0,
                backgroundColor: navBg,
                selectedItemColor: activeColor,
                unselectedItemColor: inactiveColor,
                selectedFontSize: 12,
                unselectedFontSize: 12,
                selectedLabelStyle: const TextStyle(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
                unselectedLabelStyle: const TextStyle(
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.2,
                ),
                type: BottomNavigationBarType.fixed,
                onTap: (index) {
                  setState(() {
                    currentIndex = index;
                  });
                },
                items: [
                  BottomNavigationBarItem(
                    icon: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 24,
                          height: 2.5,
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: Colors.transparent,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const Icon(Icons.receipt_long_rounded, size: 22),
                      ],
                    ),
                    activeIcon: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 24,
                          height: 2.5,
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: activeColor,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const Icon(Icons.receipt_long_rounded, size: 22),
                      ],
                    ),
                    label: "Expenses",
                  ),
                  BottomNavigationBarItem(
                    icon: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 24,
                          height: 2.5,
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: Colors.transparent,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const Icon(Icons.bar_chart_rounded, size: 22),
                      ],
                    ),
                    activeIcon: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 24,
                          height: 2.5,
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: activeColor,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const Icon(Icons.bar_chart_rounded, size: 22),
                      ],
                    ),
                    label: "Report",
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !(_showAddEntryCoachmark && currentIndex == 0),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 140),
              reverseDuration: const Duration(milliseconds: 110),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              layoutBuilder: (currentChild, previousChildren) {
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final child in previousChildren)
                      IgnorePointer(child: child),
                    ?currentChild,
                  ],
                );
              },
              child: (_showAddEntryCoachmark && currentIndex == 0)
                  ? OnboardingSpotlightOverlay(
                      key: const ValueKey('onboarding_explain_records'),
                      targetKey: _addExpenseFabKey,
                      stepLabel: 'Step 2 of 2',
                      title: 'Add your first entry',
                      description:
                          "Tap + to record what you spent or earned. Start small, like today's coffee.",
                      placement: CoachmarkPlacement.above,
                      spotlightPadding: const EdgeInsets.all(7),
                      spotlightBorderRadius: 32,
                      allowTargetTapThrough: true,
                      isBusy: _isDismissingOnboarding,
                      onGotIt: _advanceFromAddEntryCoachmark,
                      onSkipTour: _skipOnboardingTour,
                    )
                  : const SizedBox.shrink(key: ValueKey('onboarding_book_none')),
            ),
          ),
        ),
      ],
    );
  }
}
