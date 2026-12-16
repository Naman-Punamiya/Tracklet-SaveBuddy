import 'dart:async';

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/widgets/app_loading.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/features/expense_import/parser/parser_manager.dart';
import 'package:expense_tracker/keep_alive_service.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/inside_book_page.dart';
import 'package:expense_tracker/pages/HomePage/book_dialogs.dart';
import 'package:expense_tracker/pages/HomePage/book_page.dart';
import 'package:expense_tracker/pages/HomePage/investment_page.dart';
import 'package:expense_tracker/pages/HomePage/setting_page.dart';
import 'package:expense_tracker/pages/Onboarding/onboarding_overlay.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/onboarding_service.dart';
import 'package:expense_tracker/services/share_intent_service.dart';
import 'package:flutter/material.dart';

class HomePage extends StatefulWidget {
  final int? userId;
  final String email;
  final String password;
  final bool isGuest;
  final BookRepository? bookRepository;
  final ExpenseRepository? expenseRepository;
  final CategoryRepository? categoryRepository;
  final OnboardingService? onboardingService;

  const HomePage({
    super.key,
    this.userId,
    this.email = '',
    this.password = '',
    this.isGuest = false,
    this.bookRepository,
    this.expenseRepository,
    this.categoryRepository,
    this.onboardingService,
  });

  const HomePage.guest({
    super.key,
    this.bookRepository,
    this.expenseRepository,
    this.categoryRepository,
    this.onboardingService,
  })  : userId = null,
        email = '',
        password = '',
        isGuest = true;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const String _defaultBookName = 'Personal';

  int currentIndex = 0;
  bool _isCheckingOnboarding = false;
  bool _didFinishOnboarding = false;
  OnboardingStage? _onboardingStage;
  String _onboardingOwnerScope = '';
  Map<String, dynamic>? _onboardingCreatedBook;
  bool _didAutoOpenResumeBook = false;

  final GlobalKey _newBookFabKey = GlobalKey();
  late final BookRepository _bookRepo;
  late final ExpenseRepository _expenseRepo;
  late final CategoryRepository _categoryRepo;
  late final OnboardingService _onboardingService;

  late final TextEditingController _bookNameController;
  late final TextEditingController _bookNoteController;
  String? _bookNameError;
  String? _bookSaveError;
  bool _isSavingBook = false;
  bool _isDismissingOnboarding = false;
  bool _isPushingBookInside = false;

  StreamSubscription<DatabaseChangeEvent>? _dbEventSubscription;

  bool get _isGuestMode => widget.isGuest || AuthSessionService.instance.isGuest;

  String get basicAuth => _isGuestMode
      ? ''
      : AuthSessionService.instance.resolveBasicAuthHeader(
          email: widget.email,
          password: widget.password,
        );

  @override
  void initState() {
    super.initState();
    _bookRepo = widget.bookRepository ?? BookRepository();
    _expenseRepo = widget.expenseRepository ?? ExpenseRepository();
    _categoryRepo = widget.categoryRepository ?? CategoryRepository();
    _onboardingService = widget.onboardingService ?? OnboardingService.instance;

    _bookNameController = TextEditingController(text: _defaultBookName);
    _bookNoteController = TextEditingController();

    _checkSharedText();
    SyncEngine.syncingNotifier.addListener(_onSyncStateChanged);
    _dbEventSubscription = AppDataEvents.stream.listen((event) {
      if (!mounted) return;
      if (event.type == DataChangeEvent.syncCompleted &&
          _onboardingStage == null &&
          !_didFinishOnboarding) {
        _evaluateOnboarding();
      }
    });
    _initOnboardingCheck();
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId ||
        oldWidget.email != widget.email ||
        oldWidget.isGuest != widget.isGuest) {
      _didFinishOnboarding = false;
      _onboardingStage = null;
      _onboardingOwnerScope = '';
      _onboardingCreatedBook = null;
      _didAutoOpenResumeBook = false;
      _isCheckingOnboarding = false;
      _initOnboardingCheck();
    }
  }

  void _initOnboardingCheck() {
    final activeScope = _onboardingService.resolveActiveScope(
      isGuestOverride: widget.isGuest,
    );
    if (activeScope == null) {
      return;
    }
    if (!_isGuestMode && SyncEngine.isSyncing) {
      return;
    }
    _isCheckingOnboarding = true;
    _evaluateOnboarding();
  }

  void _onSyncStateChanged() {
    if (!mounted || _didFinishOnboarding) return;
    if (!SyncEngine.isSyncing && _onboardingStage == null) {
      _evaluateOnboarding();
    }
  }

  Future<void> _evaluateOnboarding() async {
    if (_didFinishOnboarding) return;
    if (!_isGuestMode && SyncEngine.isSyncing) {
      if (mounted && _isCheckingOnboarding) {
        setState(() => _isCheckingOnboarding = false);
      }
      return;
    }

    final result = await _onboardingService.evaluateEligibility(
      isGuestOverride: widget.isGuest,
    );
    if (!mounted || _didFinishOnboarding) return;

    if (!_isGuestMode && SyncEngine.isSyncing) {
      setState(() {
        _isCheckingOnboarding = false;
        _onboardingStage = null;
      });
      return;
    }

    if (!result.shouldShow) {
      setState(() {
        _isCheckingOnboarding = false;
        _onboardingStage = null;
      });
      return;
    }

    if (result.initialStage == OnboardingStage.explainRecords &&
        result.existingBook != null) {
      final existingBook = Map<String, dynamic>.from(result.existingBook!);
      setState(() {
        // Keep the initial check overlay covering BookPage until the pushed
        // BookInsideHomePage covers the viewport so BookPage never flashes.
        _isCheckingOnboarding = true;
        _onboardingOwnerScope = result.ownerScope;
        _onboardingCreatedBook = existingBook;
        _onboardingStage = null;
      });
      if (!_didAutoOpenResumeBook) {
        _didAutoOpenResumeBook = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _pushBookInsideForOnboarding(existingBook);
        });
      }
      return;
    }

    setState(() {
      _isCheckingOnboarding = false;
      _onboardingOwnerScope = result.ownerScope;
      _onboardingCreatedBook = result.existingBook != null
          ? Map<String, dynamic>.from(result.existingBook!)
          : null;
      _bookNameController.text =
          _onboardingCreatedBook?['name']?.toString().isNotEmpty == true
              ? _onboardingCreatedBook!['name'].toString()
              : _defaultBookName;
      _bookNoteController.text =
          _onboardingCreatedBook?['subtitle']?.toString() ?? '';
      _bookNameError = null;
      _bookSaveError = null;
      _onboardingStage = result.initialStage;
      currentIndex = 0;
    });
  }

  Future<void> _dismissOnboarding() async {
    if (_isDismissingOnboarding) return;
    setState(() => _isDismissingOnboarding = true);
    try {
      if (_onboardingOwnerScope.isNotEmpty) {
        await _onboardingService.markDismissed(
          ownerScope: _onboardingOwnerScope,
        );
      }
      if (!mounted) return;
      setState(() {
        _didFinishOnboarding = true;
        _onboardingStage = null;
      });
    } finally {
      if (mounted) {
        setState(() => _isDismissingOnboarding = false);
      }
    }
  }

  Future<void> _handleCreateBookSubmit() async {
    if (_isSavingBook) return;
    final trimmedName = _bookNameController.text.trim();
    final trimmedNote = _bookNoteController.text.trim();

    final validationError = BookDialogs.validateBookName(trimmedName);
    if (validationError != null) {
      setState(() {
        _bookNameError = validationError;
        _bookSaveError = null;
      });
      return;
    }

    final hadOpenKeyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    FocusManager.instance.primaryFocus?.unfocus();

    setState(() {
      _isSavingBook = true;
      _bookNameError = null;
      _bookSaveError = null;
    });

    try {
      late Map<String, dynamic> bookMap;
      if (_onboardingCreatedBook != null) {
        final existingId = _onboardingCreatedBook!['id']?.toString() ?? '';
        final existingName = _onboardingCreatedBook!['name']?.toString() ?? '';
        final existingSubtitle =
            _onboardingCreatedBook!['subtitle']?.toString() ?? '';

        if (existingId.isNotEmpty &&
            (trimmedName != existingName || trimmedNote != existingSubtitle)) {
          await _bookRepo.updateBook(
            existingId,
            trimmedName,
            trimmedNote,
            basicAuth,
          );
        }
        final updated = existingId.isNotEmpty
            ? await DatabaseHelper.instance.getLocalBookById(
                int.parse(existingId),
                ownerScope: _onboardingOwnerScope,
              )
            : null;
        bookMap = updated != null
            ? Map<String, dynamic>.from(updated)
            : <String, dynamic>{
                ..._onboardingCreatedBook!,
                'name': trimmedName,
                'subtitle': trimmedNote,
              };
        if (existingId.isNotEmpty) {
          await _onboardingService.markBookCreated(
            ownerScope: _onboardingOwnerScope,
            bookId: int.parse(existingId),
            bookName: trimmedName,
          );
        }
      } else {
        final localId = await _bookRepo.addBookReturningId(
          trimmedName,
          trimmedNote,
          basicAuth,
        );
        final savedBook = await DatabaseHelper.instance.getLocalBookById(
          localId,
          ownerScope: _onboardingOwnerScope,
        );
        bookMap = savedBook != null
            ? Map<String, dynamic>.from(savedBook)
            : <String, dynamic>{
                'id': localId,
                'name': trimmedName,
                'subtitle': trimmedNote,
              };
        await _onboardingService.markBookCreated(
          ownerScope: _onboardingOwnerScope,
          bookId: localId,
          bookName: trimmedName,
        );
      }

      if (hadOpenKeyboard) {
        await Future<void>.delayed(const Duration(milliseconds: 110));
      }
      if (!mounted) return;
      setState(() {
        _onboardingCreatedBook = bookMap;
        _isSavingBook = false;
      });
      // Keep OnboardingCreateBookSheetOverlay visible behind the incoming
      // BookInsideHomePage transition until covered; _pushBookInsideForOnboarding
      // clears _onboardingStage cleanly once the route covers HomePage.
      await _pushBookInsideForOnboarding(bookMap);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSavingBook = false;
        _bookSaveError = 'Could not create your book. Please try again.';
      });
    }
  }

  Future<void> _pushBookInsideForOnboarding(Map<String, dynamic> book) async {
    if (_isPushingBookInside) return;
    _isPushingBookInside = true;

    final bool guestMode = _isGuestMode;
    final String safeEmail = guestMode ? '' : widget.email;
    final String safePassword = guestMode ? '' : widget.password;

    final route = MaterialPageRoute<void>(
      builder: (_) => BookInsideHomePage(
        bookId: book['id'].toString(),
        bookName: book['name']?.toString() ?? _defaultBookName,
        bookSubtitle: book['subtitle']?.toString() ?? '',
        email: safeEmail,
        password: safePassword,
        initialOnboardingStage: OnboardingStage.explainRecords,
        onboardingOwnerScope: _onboardingOwnerScope,
        onboardingService: _onboardingService,
        expenseRepository: _expenseRepo,
        categoryRepository: _categoryRepo,
      ),
    );

    void clearCoverWhenCovered() {
      if (!mounted) return;
      if (_isCheckingOnboarding ||
          _onboardingStage == OnboardingStage.createBook) {
        setState(() {
          _isCheckingOnboarding = false;
          if (_onboardingStage == OnboardingStage.createBook) {
            _onboardingStage = null;
          }
        });
      }
    }

    void handleRouteStatus(AnimationStatus status) {
      if (status == AnimationStatus.completed) {
        route.animation?.removeStatusListener(handleRouteStatus);
        clearCoverWhenCovered();
      }
    }

    try {
      final pushFuture = Navigator.of(context).push(route);
      route.animation?.addStatusListener(handleRouteStatus);
      await pushFuture;
    } finally {
      route.animation?.removeStatusListener(handleRouteStatus);
      _isPushingBookInside = false;
      clearCoverWhenCovered();
    }

    if (!mounted) return;
    if (_onboardingOwnerScope.isNotEmpty) {
      final state = await _onboardingService.loadState(_onboardingOwnerScope);
      if (!mounted) return;
      if (state.isFinished) {
        _didFinishOnboarding = true;
      }
    }
    setState(() {});
  }

  Future<void> _checkSharedText() async {
    final text = await ShareIntentService.getSharedText();

    if (text != null) {
      final receipt = ParserManager().parse(text);

      debugPrint(receipt.toString());
    }
  }

  @override
  void dispose() {
    _dbEventSubscription?.cancel();
    SyncEngine.syncingNotifier.removeListener(_onSyncStateChanged);
    _bookNameController.dispose();
    _bookNoteController.dispose();
    KeepAliveService.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bool guestMode = _isGuestMode;
    final String safeEmail = guestMode ? '' : widget.email;
    final String safePassword = guestMode ? '' : widget.password;
    final bool showInitialCheckOverlay =
        _isCheckingOnboarding && (_isGuestMode || !SyncEngine.isSyncing);
    final bool isBookOnboardingActive = _onboardingStage != null;

    final List<Widget> pages = [
      BookPage(
        email: safeEmail,
        password: safePassword,
        isGuest: guestMode,
        newBookFabKey: _newBookFabKey,
        isOnboardingActive: isBookOnboardingActive,
        onNewBookPressed: _onboardingStage == OnboardingStage.explainBook
            ? () => setState(() => _onboardingStage = OnboardingStage.createBook)
            : null,
      ),

      InvestmentPage(
        email: safeEmail,
        password: safePassword,
        isGuest: guestMode,
      ),

      SettingPage(
        email: safeEmail,
        password: safePassword,
        isGuest: guestMode,
      ),
    ];

    final navBg = isDark ? AppColors.darkSurface : const Color(0xFFF0EDE4);
    final activeColor = isDark ? AppColors.primaryAccent : AppColors.primary;
    final inactiveColor = isDark ? AppColors.textMuted : AppColors.textSecondary;
    final bool absorbScaffoldTouches = showInitialCheckOverlay ||
        _onboardingStage == OnboardingStage.welcome ||
        _onboardingStage == OnboardingStage.createBook;

    return PopScope(
      canPop: _onboardingStage == null ||
          _onboardingStage == OnboardingStage.welcome,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_onboardingStage == OnboardingStage.createBook) {
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() => _onboardingStage = OnboardingStage.explainBook);
        } else if (_onboardingStage == OnboardingStage.explainBook) {
          setState(() => _onboardingStage = OnboardingStage.welcome);
        }
      },
      child: Stack(
        children: [
          AbsorbPointer(
            absorbing: absorbScaffoldTouches,
            child: Scaffold(
              backgroundColor:
                  isDark ? AppColors.darkBackground : AppColors.lightBackground,
              body: pages[currentIndex],
              bottomNavigationBar: Container(
                decoration: BoxDecoration(
                  color: navBg,
                  border: Border(
                    top: BorderSide(
                      color: isDark
                          ? AppColors.borderDark
                          : const Color(0xFFE5E0D5),
                      width: 0.8,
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
                            const Icon(Icons.menu_book_rounded, size: 22),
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
                            const Icon(Icons.menu_book_rounded, size: 22),
                          ],
                        ),
                        label: "Books",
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
                            const Icon(Icons.auto_graph_rounded, size: 22),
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
                            const Icon(Icons.auto_graph_rounded, size: 22),
                          ],
                        ),
                        label: "Investments",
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
                            const Icon(Icons.tune_rounded, size: 22),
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
                            const Icon(Icons.tune_rounded, size: 22),
                          ],
                        ),
                        label: "Settings",
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !showInitialCheckOverlay &&
                  !(_onboardingStage == OnboardingStage.welcome ||
                      (_onboardingStage == OnboardingStage.explainBook &&
                          currentIndex == 0) ||
                      _onboardingStage == OnboardingStage.createBook),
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
                child: _buildOnboardingOverlayLayer(
                  isDark: isDark,
                  showInitialCheckOverlay: showInitialCheckOverlay,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOnboardingOverlayLayer({
    required bool isDark,
    required bool showInitialCheckOverlay,
  }) {
    if (showInitialCheckOverlay) {
      return ColoredBox(
        key: const ValueKey('onboarding_checking'),
        color: isDark ? AppColors.darkBackground : AppColors.lightBackground,
        child: const AppLoading(),
      );
    }

    if (_onboardingStage == OnboardingStage.welcome) {
      return OnboardingWelcomeOverlay(
        key: const ValueKey('onboarding_welcome'),
        isBusy: _isDismissingOnboarding,
        onSkip: _dismissOnboarding,
        onGetStarted: () => setState(
          () => _onboardingStage = OnboardingStage.explainBook,
        ),
      );
    }

    if (_onboardingStage == OnboardingStage.explainBook && currentIndex == 0) {
      return OnboardingSpotlightOverlay(
        key: const ValueKey('onboarding_explain_book'),
        targetKey: _newBookFabKey,
        stepLabel: 'Step 1 of 2',
        title: 'Create your first book',
        description:
            'A book is a ledger for one purpose, like Personal, Household or a trip.',
        placement: CoachmarkPlacement.above,
        spotlightPadding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        spotlightBorderRadius: 32,
        allowTargetTapThrough: true,
        isBusy: _isDismissingOnboarding,
        onSkipTour: _dismissOnboarding,
        onGotIt: () => setState(
          () => _onboardingStage = OnboardingStage.createBook,
        ),
      );
    }

    if (_onboardingStage == OnboardingStage.createBook) {
      return OnboardingCreateBookSheetOverlay(
        key: const ValueKey('onboarding_create_book'),
        nameController: _bookNameController,
        noteController: _bookNoteController,
        nameError: _bookNameError,
        saveError: _bookSaveError,
        isSaving: _isSavingBook,
        onNameChanged: (_) {
          if (_bookNameError != null || _bookSaveError != null) {
            setState(() {
              _bookNameError = null;
              _bookSaveError = null;
            });
          } else {
            setState(() {});
          }
        },
        onSelectSuggestion: (idea) {
          setState(() {
            _bookNameController.text = idea;
            _bookNameError = null;
            _bookSaveError = null;
          });
        },
        onSubmit: _handleCreateBookSubmit,
        onDismissToPrevious: () {
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() => _onboardingStage = OnboardingStage.explainBook);
        },
      );
    }

    return const SizedBox.shrink(key: ValueKey('onboarding_none'));
  }
}
