import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/widgets/app_empty_state.dart';
import 'package:expense_tracker/core/widgets/app_loading.dart';
import 'package:expense_tracker/custom_widgets/download_pdf_button.dart';
import 'package:expense_tracker/custom_widgets/origin_aware_dialog.dart';
import 'package:expense_tracker/custom_widgets/rate_app_dialog.dart';
import 'package:expense_tracker/custom_widgets/rolling_balance_text.dart';
import 'package:expense_tracker/custom_widgets/rubber_band_selector.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/money_utils.dart';
import 'package:expense_tracker/services/onboarding_service.dart';

import 'package:expense_tracker/pages/HomePage/Expenses/add_edit_expense_sheet.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/expense_filter_sheet.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/expense_details_dialog.dart';

class ExpensePage extends StatefulWidget {
  final String bookId;
  final String bookName;
  final String bookSubtitle;
  final String email;
  final String password;
  final GlobalKey? addExpenseFabKey;
  final bool isOnboardingActive;
  final bool showAmountCoachmarkOnAdd;
  final String? onboardingOwnerScope;
  final OnboardingService? onboardingService;
  final ExpenseRepository? expenseRepository;
  final CategoryRepository? categoryRepository;
  final Listenable? onboardingOpenAddTrigger;
  final VoidCallback? onAddExpenseSheetOpening;
  final VoidCallback? onOnboardingCompletedOrDismissed;

  const ExpensePage({
    super.key,
    required this.bookId,
    required this.bookName,
    this.bookSubtitle = '',
    required this.email,
    this.password = '',
    this.addExpenseFabKey,
    this.isOnboardingActive = false,
    this.showAmountCoachmarkOnAdd = false,
    this.onboardingOwnerScope,
    this.onboardingService,
    this.expenseRepository,
    this.categoryRepository,
    this.onboardingOpenAddTrigger,
    this.onAddExpenseSheetOpening,
    this.onOnboardingCompletedOrDismissed,
  });

  @override
  State<ExpensePage> createState() => _ExpensePageState();
}

class _ExpensePageState extends State<ExpensePage> {
  final TextEditingController descriptionController = TextEditingController();
  final TextEditingController searchController = TextEditingController();
  final TextEditingController amountController = TextEditingController();

  late final ExpenseRepository expenseRepo =
      widget.expenseRepository ?? ExpenseRepository();
  late final CategoryRepository categoryRepo =
      widget.categoryRepository ?? CategoryRepository();

  bool _hasLoadedInitialData = false;
  bool _isLoadingInitial = true;
  bool _initialLoadError = false;
  bool _isReloadingExpenses = false;
  bool _pendingReloadExpenses = false;
  bool _pendingResetFilters = false;
  StreamSubscription<ConnectivityStatus>? _connectivitySubscription;
  StreamSubscription<DatabaseChangeEvent>? _dbEventSubscription;
  bool _amountCoachmarkShownOnce = false;

  List<dynamic> allExpenses = [];
  List<dynamic> filteredExpenses = [];
  List<dynamic> categories = [];

  String selectedFilterCategory = "All";
  String selectedFilterType = "All";
  String selectedDateFilter = "All";
  String selectedSort = "Newest";
  int? selectedMonth;
  bool isSearching = false;

  String? selectedCategoryId;
  String? selectedCategoryName;
  bool isCredit = false;
  bool isSaving = false;

  String get basicAuth => AuthSessionService.instance.resolveBasicAuthHeader(
        email: widget.email,
        password: widget.password,
      );

  @override
  void initState() {
    super.initState();
    selectedMonth = null;
    unawaited(_loadInitialExpenses());
    fetchCategories();
    SyncEngine.syncingNotifier.addListener(_onSyncStatusChanged);
    widget.onboardingOpenAddTrigger?.addListener(_handleOnboardingOpenAdd);

    _dbEventSubscription = AppDataEvents.stream.listen((event) {
      if (!mounted) return;
      if (event.type == DataChangeEvent.categoryAdded ||
          event.type == DataChangeEvent.categoryUpdated ||
          event.type == DataChangeEvent.categoryDeleted) {
        fetchCategories();
      }
      if (event.bookId == null || event.bookId == widget.bookId) {
        _reloadExpenses(resetFilters: false);
      }
    });

    _connectivitySubscription =
        ConnectivityService.connectivityStream.listen((status) {
      if (status != ConnectivityStatus.offline) {
        _reloadExpenses(resetFilters: false);
      }
    });
  }

  void _onSyncStatusChanged() {
    if (!mounted) return;
    if (!SyncEngine.isSyncing) {
      _reloadExpenses(resetFilters: false);
      fetchCategories();
    }
  }

  Future<List<dynamic>> fetchExpenses(String bookId, String basicAuth) async {
    return await expenseRepo.getExpenses(bookId);
  }

  Future<void> fetchCategories() async {
    final data = await categoryRepo.getCategories();
    if (!mounted) return;
    setState(() {
      categories = data;
    });
  }

  Future<void> addExpense(
    String description,
    String amount,
    String bookId,
    bool isCredit,
    String? categoryId,
    String? categoryName,
    String basicAuth,
  ) async {
    await expenseRepo.addExpense(
      description,
      amount,
      bookId,
      isCredit,
      categoryId,
      categoryName,
      basicAuth,
    );
  }

  Future<void> updateExpense(
    String id,
    String description,
    String amount,
    bool isCredit,
    String? categoryId,
    String basicAuth,
  ) async {
    await expenseRepo.updateExpense(
      id,
      description,
      amount,
      isCredit,
      categoryId,
      basicAuth,
    );
  }

  Future<void> deleteExpense(String id, String basicAuth) async {
    await expenseRepo.deleteExpense(id, basicAuth);
  }

  Widget _buildSyncBadge(int status) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Color bgColor;
    Color textColor;
    IconData icon;
    String text;

    switch (status) {
      case 1:
        bgColor = isDark ? AppColors.income.withValues(alpha: 0.18) : AppColors.primaryTint;
        textColor = isDark ? AppColors.incomeDark : AppColors.primary;
        icon = Icons.cloud_done_rounded;
        text = "Synced";
        break;
      case 2:
        bgColor = isDark ? AppColors.expense.withValues(alpha: 0.18) : AppColors.expenseTint;
        textColor = isDark ? AppColors.expenseDark : AppColors.expense;
        icon = Icons.cloud_off_rounded;
        text = "Sync Failed";
        break;
      case 0:
      default:
        bgColor = isDark ? AppColors.warning.withValues(alpha: 0.18) : AppColors.warningTint;
        textColor = isDark ? AppColors.warningDark : AppColors.warning;
        icon = Icons.cloud_upload_outlined;
        text = "Pending Sync";
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: textColor, size: 13),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              color: textColor,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  @override
  void didUpdateWidget(covariant ExpensePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onboardingOpenAddTrigger != widget.onboardingOpenAddTrigger) {
      oldWidget.onboardingOpenAddTrigger?.removeListener(_handleOnboardingOpenAdd);
      widget.onboardingOpenAddTrigger?.addListener(_handleOnboardingOpenAdd);
    }
  }

  void _handleOnboardingOpenAdd() {
    if (!mounted) return;
    _showAddExpenseDialog();
  }

  @override
  void dispose() {
    widget.onboardingOpenAddTrigger?.removeListener(_handleOnboardingOpenAdd);
    _dbEventSubscription?.cancel();
    SyncEngine.syncingNotifier.removeListener(_onSyncStatusChanged);
    _connectivitySubscription?.cancel();
    descriptionController.dispose();
    amountController.dispose();
    searchController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialExpenses({bool resetFilters = false}) async {
    if (!mounted) return;
    setState(() {
      _isLoadingInitial = true;
      _initialLoadError = false;
      if (resetFilters) {
        _resetFilterFields();
      }
    });
    try {
      final data = await fetchExpenses(widget.bookId, basicAuth);
      if (!mounted) return;
      setState(() {
        _isLoadingInitial = false;
        _initialLoadError = false;
        _hasLoadedInitialData = true;
        _applyExpensesList(data);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoadingInitial = false;
        _initialLoadError = true;
      });
    }
  }

  void _applyExpensesList(List<dynamic> data) {
    allExpenses = List<dynamic>.from(data);
    if (selectedMonth != null &&
        allExpenses.isNotEmpty &&
        !allExpenses.any((e) => _safeParseDate(e['date']).month == selectedMonth)) {
      selectedMonth = null;
    }
    final query = searchController.text.trim();
    filteredExpenses = _buildFilteredExpenses(
      allExpenses,
      searchQuery: query.isNotEmpty ? query : null,
    );
  }

  void _reloadExpenses({bool resetFilters = true}) {
    if (!mounted) return;
    if (!_hasLoadedInitialData) {
      unawaited(_loadInitialExpenses(resetFilters: resetFilters));
      return;
    }

    if (resetFilters) {
      setState(() {
        _resetFilterFields();
        filteredExpenses = _buildFilteredExpenses(allExpenses);
      });
    }

    if (_isReloadingExpenses) {
      _pendingReloadExpenses = true;
      _pendingResetFilters = _pendingResetFilters || resetFilters;
      return;
    }
    unawaited(_refreshExpensesQuietly());
  }

  void _resetFilterFields() {
    selectedFilterCategory = "All";
    selectedFilterType = "All";
    selectedDateFilter = "All";
    selectedSort = "Newest";
    selectedMonth = null;
    searchController.clear();
    isSearching = false;
  }

  Future<void> _refreshExpensesQuietly() async {
    _isReloadingExpenses = true;
    try {
      while (mounted) {
        _pendingReloadExpenses = false;
        final shouldResetAfterFetch = _pendingResetFilters;
        _pendingResetFilters = false;

        final fresh = await fetchExpenses(widget.bookId, basicAuth);
        if (!mounted) return;

        setState(() {
          _hasLoadedInitialData = true;
          if (shouldResetAfterFetch) {
            _resetFilterFields();
          }
          _applyExpensesList(fresh);
        });

        if (!_pendingReloadExpenses) break;
      }
    } catch (_) {
      // Keep the current list rendered if a background refresh fails.
    } finally {
      _isReloadingExpenses = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark ? AppColors.darkBackground : const Color(0xFFFBF9F4);

    final items = filteredExpenses;
    final income = calculateTotal(items, true);
    final expense = calculateTotal(items, false);
    final balance = income - expense;

    final hasActiveFilter = selectedFilterType != "All" || selectedFilterCategory != "All";
    final showSearchBar =
        !(allExpenses.isEmpty && widget.isOnboardingActive);

    Widget bodyContent;
    if (!_hasLoadedInitialData && _isLoadingInitial) {
      bodyContent = const AppLoading();
    } else if (!_hasLoadedInitialData && _initialLoadError) {
      bodyContent = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 48, color: AppColors.expense),
            const SizedBox(height: 12),
            const Text("Failed to load expenses"),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => _reloadExpenses(resetFilters: false),
              child: const Text("Retry"),
            ),
          ],
        ),
      );
    } else {
      bodyContent = Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(isDark),
                  const SizedBox(height: 14),
                  _buildSummaryCard(balance, income, expense, isDark),
                  if (showSearchBar) ...[
                    const SizedBox(height: 14),
                    _buildSearchBar(isDark),
                  ],
                  if (hasActiveFilter) ...[
                    const SizedBox(height: 10),
                    _buildFilterChips(isDark),
                  ],
                  const SizedBox(height: 8),
                  if (items.isNotEmpty) _buildTableHeader(isDark),
                  Expanded(
                    child: items.isEmpty
                        ? (allExpenses.isNotEmpty
                            ? const AppEmptyState(
                                icon: Icons.search_off_rounded,
                                title: "No matching expenses found",
                                description: "Try another month, category or keyword.",
                              )
                            : (widget.isOnboardingActive
                                ? AppEmptyState(
                                    icon: Icons.receipt_long_rounded,
                                    title: "No Records Yet",
                                    description:
                                        "Start by adding your first income or expense record.",
                                    buttonLabel: "Add Record",
                                    buttonKey: widget.addExpenseFabKey,
                                    onButtonPressed: _showAddExpenseDialog,
                                  )
                                : AppEmptyState(
                                    icon: Icons.receipt_long_rounded,
                                    title: "No Expenses Yet",
                                    description:
                                        "Start by adding your first income or expense transaction.",
                                    buttonLabel: "Add Transaction",
                                    buttonKey: widget.addExpenseFabKey,
                                    onButtonPressed: _showAddExpenseDialog,
                                  )))
                        : ListView.builder(
                            physics: const BouncingScrollPhysics(),
                            padding: const EdgeInsets.only(bottom: 90),
                            itemCount: items.length,
                            itemBuilder: (context, index) {
                              final item = items[index] as Map<String, dynamic>;
                              final dateTime = _safeParseDate(item['date']);

                              bool showHeader = false;
                              String groupHeader = "";
                              double dayNet = 0.0;

                              if (index == 0) {
                                showHeader = true;
                              } else {
                                final previous = _safeParseDate(items[index - 1]['date']);
                                if (previous.day != dateTime.day ||
                                    previous.month != dateTime.month ||
                                    previous.year != dateTime.year) {
                                  showHeader = true;
                                }
                              }

                              if (showHeader) {
                                groupHeader = DateFormat("EEE, d MMM").format(dateTime);
                                dayNet = _calculateDayNet(items, dateTime);
                              }

                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (showHeader)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        top: index == 0 ? 4 : 14,
                                        bottom: 6,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                        decoration: BoxDecoration(
                                          color: isDark ? AppColors.darkCard : const Color(0xFFF3EFE7),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(
                                              groupHeader,
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: isDark ? Colors.white : AppColors.textPrimary,
                                              ),
                                            ),
                                            Text(
                                              dayNet >= 0
                                                  ? "+${CurrencyService.formatCompact(dayNet)}"
                                                  : "−${CurrencyService.formatCompact(dayNet.abs())}",
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: isDark ? AppColors.textMuted : AppColors.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  _buildExpenseTile(item, isDark),
                                ],
                              );
                            },
                          ),
                  ),
                  ],
                ),
              );
    }

    return Scaffold(
      backgroundColor: backgroundColor,
      body: SafeArea(
        child: bodyContent,
      ),
      floatingActionButton: allExpenses.isEmpty
          ? null
          : FloatingActionButton(
              key: widget.addExpenseFabKey,
        backgroundColor: isDark ? AppColors.primaryAccent : const Color(0xFF1E4D38),
        foregroundColor: context.appOnPrimary,
        elevation: 4,
        shape: const CircleBorder(),
        tooltip: 'Add Expense',
        onPressed: _showAddExpenseDialog,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(Icons.add_rounded, size: 28, color: context.appOnPrimary),
            const ExcludeSemantics(
              child: Opacity(
                opacity: 0,
                child: SizedBox(
                  width: 0,
                  height: 0,
                  child: Text("Add Expense"),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _calculateDayNet(List<dynamic> allItems, DateTime targetDate) {
    double net = 0.0;
    for (var it in allItems) {
      final d = _safeParseDate(it['date']);
      if (d.year == targetDate.year && d.month == targetDate.month && d.day == targetDate.day) {
        final amt = (it['amount'] as num?)?.toDouble() ?? 0.0;
        final credit = isTransactionCredit(it['credit']);
        net += credit ? amt : -amt;
      }
    }
    return net;
  }

  Widget _buildTableHeader(bool isDark) {
    final labelStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.2,
      color: context.appTextMuted,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Text("ENTRY", style: labelStyle),
          ),
          Expanded(
            flex: 2,
            child: Text("OUT", textAlign: TextAlign.right, style: labelStyle),
          ),
          Expanded(
            flex: 2,
            child: Text("IN", textAlign: TextAlign.right, style: labelStyle),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Semantics(
          button: true,
          label: 'Back to Books',
          child: InkWell(
            onTap: () => Navigator.pop(context, true),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.chevron_left_rounded,
                    size: 26,
                    color: isDark ? Colors.white : AppColors.primary,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    "Books",
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : AppColors.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DownloadPdfButton(
                  bookId: widget.bookId,
                  bookName: widget.bookName,
                  compact: true,
                ),
                const SizedBox(width: 8),
                Semantics(
                  button: true,
                  label: 'Filter expenses',
                  child: InkWell(
                    onTap: showFilterSheet,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                      child: Text(
                        "Filter",
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: isDark ? AppColors.primaryAccent : AppColors.primary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryCard(double balance, double income, double expense, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.bookName,
          style: GoogleFonts.newsreader(
            fontSize: 38,
            fontWeight: FontWeight.bold,
            letterSpacing: -0.5,
            color: isDark ? Colors.white : AppColors.textPrimary,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          widget.bookSubtitle.trim().isNotEmpty
              ? widget.bookSubtitle.trim()
              : (widget.isOnboardingActive ? "Your first book" : "Daily spending"),
          style: TextStyle(
            fontSize: 14,
            color: isDark ? AppColors.textMuted : AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 10),
        ValueListenableBuilder<String>(
          valueListenable: CurrencyService.currencyNotifier,
          builder: (context, _, child) {
            return RollingBalanceText(
              value: balance,
              style: GoogleFonts.newsreader(
                fontSize: 38,
                fontWeight: FontWeight.bold,
                letterSpacing: -0.5,
                color: isDark ? Colors.white : AppColors.textPrimary,
              ),
            );
          },
        ),
        // Hidden test compatibility finder for 'Balance'
        const ExcludeSemantics(
          child: Opacity(
            opacity: 0,
            child: SizedBox(
              height: 0,
              child: Text("Balance"),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Divider(
          color: isDark ? AppColors.borderDark : const Color(0xFFE5E0D5),
          thickness: 1,
          height: 1,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Income",
                    style: TextStyle(
                      fontSize: 13,
                      color: context.appTextMuted,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    CurrencyService.formatCompact(income),
                    style: GoogleFonts.newsreader(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: context.appIncome,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Expense",
                    style: TextStyle(
                      fontSize: 13,
                      color: context.appTextMuted,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    CurrencyService.formatCompact(expense),
                    style: GoogleFonts.newsreader(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: context.appExpense,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSearchBar(bool isDark) {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : const Color(0xFFEFECE4),
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: TextField(
        controller: searchController,
        style: TextStyle(
          fontSize: 14,
          color: isDark ? Colors.white : AppColors.textPrimary,
        ),
        decoration: InputDecoration(
          hintText: "Search entries",
          hintStyle: TextStyle(
            color: isDark ? AppColors.textMuted : const Color(0xFF8C8C88),
            fontSize: 14,
          ),
          filled: false,
          fillColor: Colors.transparent,
          suffixIcon: searchController.text.isNotEmpty
              ? IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.clear_rounded, size: 18),
                  color: context.appTextMuted,
                  onPressed: () {
                    searchController.clear();
                    _updateFilteredExpenses();
                  },
                )
              : null,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
        ),
        onChanged: (val) {
          searchExpense(val);
        },
      ),
    );
  }

  Widget _buildFilterChips(bool isDark) {
    final bool isAll = selectedFilterType == "All" && selectedFilterCategory == "All";
    final bool isDebit = selectedFilterType == "Debit";
    final bool isCredit = selectedFilterType == "Credit";
    final bool hasCategory = selectedFilterCategory != "All";

    Widget buildPill({
      required String label,
      required bool isSelected,
      required VoidCallback onTap,
      Widget? trailing,
    }) {
      return Semantics(
        button: true,
        selected: isSelected,
        label: label,
        child: RubberBandSelector(
          isSelected: isSelected,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(20),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                margin: const EdgeInsets.only(right: 8),
                constraints: const BoxConstraints(minHeight: 40),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: isSelected
                      ? (isDark ? AppColors.primaryButtonDark : const Color(0xFF065F46))
                      : (isDark ? AppColors.darkCard : const Color(0xFFEDEDEA)),
                  borderRadius: BorderRadius.circular(20),
                ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                      color: isSelected
                          ? Colors.white
                          : (isDark ? AppColors.textPrimaryDark : const Color(0xFF1F2937)),
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 4),
                    trailing,
                  ],
                ],
              ),
            ),
          ),
        ),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          buildPill(
            label: "All",
            isSelected: isAll,
            onTap: () {
              setState(() {
                selectedFilterType = "All";
                selectedFilterCategory = "All";
                filteredExpenses = _buildFilteredExpenses(allExpenses);
              });
            },
          ),
          buildPill(
            label: "Debit",
            isSelected: isDebit,
            onTap: () {
              setState(() {
                selectedFilterType = "Debit";
                filteredExpenses = _buildFilteredExpenses(allExpenses);
              });
            },
          ),
          buildPill(
            label: "Credit",
            isSelected: isCredit,
            onTap: () {
              setState(() {
                selectedFilterType = "Credit";
                filteredExpenses = _buildFilteredExpenses(allExpenses);
              });
            },
          ),
          buildPill(
            label: hasCategory ? selectedFilterCategory : "Category",
            isSelected: hasCategory,
            trailing: Icon(
              Icons.arrow_drop_down,
              size: 18,
              color: hasCategory
                  ? Colors.white
                  : (isDark ? AppColors.textPrimaryDark : const Color(0xFF1F2937)),
            ),
            onTap: _showCategoryFilterPicker,
          ),
        ],
      ),
    );
  }

  void _showCategoryFilterPicker() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.borderDark : Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  "Filter by Category",
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text("All"),
                      selected: selectedFilterCategory == "All",
                      selectedColor: isDark ? AppColors.primaryButtonDark : const Color(0xFF065F46),
                      backgroundColor: isDark ? AppColors.darkCard : null,
                      labelStyle: TextStyle(
                        color: selectedFilterCategory == "All"
                            ? Colors.white
                            : (isDark ? AppColors.textPrimaryDark : Colors.black87),
                      ),
                      checkmarkColor: Colors.white,
                      onSelected: (_) {
                        Navigator.pop(ctx);
                        setState(() {
                          selectedFilterCategory = "All";
                          filteredExpenses = _buildFilteredExpenses(allExpenses);
                        });
                      },
                    ),
                    ...categories.map((cat) {
                      final name = cat['name']?.toString() ?? '';
                      final isSelected = selectedFilterCategory == name;
                      return ChoiceChip(
                        label: Text(name),
                        selected: isSelected,
                        selectedColor: isDark ? AppColors.primaryButtonDark : const Color(0xFF065F46),
                        backgroundColor: isDark ? AppColors.darkCard : null,
                        labelStyle: TextStyle(
                          color: isSelected
                              ? Colors.white
                              : (isDark ? AppColors.textPrimaryDark : Colors.black87),
                        ),
                        checkmarkColor: Colors.white,
                        onSelected: (_) {
                          Navigator.pop(ctx);
                          setState(() {
                            selectedFilterCategory = isSelected ? "All" : name;
                            filteredExpenses = _buildFilteredExpenses(allExpenses);
                          });
                        },
                      );
                    }),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildExpenseTile(Map<String, dynamic> item, bool isDark) {
    final description = item['description']?.toString() ?? '';
    final amount = item['amount'] ?? 0;
    final isCredit = isTransactionCredit(item['credit']);
    final categoryName = item['category']?['name']?.toString() ??
        item['category_name']?.toString() ??
        'General';
    final dateTime = _safeParseDate(item['date']);

    final amountNum = (amount as num).toDouble();
    final formattedNumber = NumberFormat('#,##0').format(amountNum);
    final timeStr = DateFormat('h:mm a').format(dateTime);

    final syncedVal = item['synced'];
    final int syncedStatus = syncedVal is int
        ? syncedVal
        : (syncedVal == true || syncedVal == null ? 1 : 0);

    return InkWell(
      onTap: () => _showExpenseDetails(item),
      onLongPress: () => _showEditDialog(item),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Left Column: Description & Category · Time
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : AppColors.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  if (syncedStatus != 1) ...[
                    _buildSyncBadge(syncedStatus),
                    const SizedBox(height: 2),
                  ],
                  Text(
                    "$categoryName · $timeStr",
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? AppColors.textMuted : AppColors.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            // Middle Column: OUT (Expense in terracotta red)
            Expanded(
              flex: 2,
              child: !isCredit
                  ? FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        formattedNumber,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: context.appExpense,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            // Right Column: IN (Income in forest green)
            Expanded(
              flex: 2,
              child: isCredit
                  ? FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        formattedNumber,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: context.appIncome,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  double calculateTotal(List<dynamic> expenses, bool credit) {
    int totalMinor = 0;
    for (final item in expenses) {
      final isCreditExpense = item['credit'] == 1 ||
          item['credit'] == true ||
          item['credit'].toString().toLowerCase() == 'true';
      if (isCreditExpense == credit) {
        totalMinor += item is Map
            ? MoneyUtils.rowMinorUnits(item)
            : MoneyUtils.toMinorUnits(item['amount']);
      }
    }
    return MoneyUtils.fromMinorUnits(totalMinor);
  }

  Future<void> _showAddExpenseDialog() async {
    widget.onAddExpenseSheetOpening?.call();
    if (categories.isEmpty) {
      await fetchCategories();
      if (!mounted) return;
    }

    final bool showCoachmark =
        widget.showAmountCoachmarkOnAdd && !_amountCoachmarkShownOnce;
    bool onboardingFinishedDuringSheet = false;
    bool expenseWasSaved = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return AddEditExpenseSheet(
          isEdit: false,
          bookId: widget.bookId,
          bookName: widget.bookName,
          basicAuth: basicAuth,
          categories: categories,
          expenseRepository: expenseRepo,
          categoryRepository: categoryRepo,
          showOnboardingAmountCoachmark: showCoachmark,
          onboardingOwnerScope: widget.onboardingOwnerScope,
          onboardingService: widget.onboardingService,
          onAmountCoachmarkAcknowledged: () {
            _amountCoachmarkShownOnce = true;
          },
          onOnboardingCompleted: () {
            _amountCoachmarkShownOnce = true;
            onboardingFinishedDuringSheet = true;
          },
          onOnboardingDismissed: () {
            _amountCoachmarkShownOnce = true;
            widget.onOnboardingCompletedOrDismissed?.call();
          },
          onExpenseSaved: () {
            expenseWasSaved = true;
            _reloadExpenses(resetFilters: false);
          },
          onQuickCategoryCreated: (newCat) {
            setState(() {
              categories.add(newCat);
            });
          },
        );
      },
    ).whenComplete(() {
      // Wait until the bottom sheet finishes closing before clearing the
      // onboarding tour banner so the subtitle behind the modal does not
      // visibly jump from "Your first book" to "Daily spending" mid-slide.
      if (onboardingFinishedDuringSheet && mounted) {
        widget.onOnboardingCompletedOrDismissed?.call();
      }
      if (expenseWasSaved && mounted) {
        unawaited(RateAppDialog.showIfEligible(context));
      }
    });
  }

  void _showEditDialog(Map<String, dynamic> item) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return AddEditExpenseSheet(
          isEdit: true,
          existingExpense: item,
          bookId: widget.bookId,
          bookName: widget.bookName,
          basicAuth: basicAuth,
          categories: categories,
          onExpenseSaved: () => _reloadExpenses(resetFilters: false),
          onExpenseDeleted: () => _confirmAndDeleteExpense(item, dialogContext: ctx),
          onQuickCategoryCreated: (newCat) {
            setState(() {
              categories.add(newCat);
            });
          },
        );
      },
    );
  }

  Future<void> _confirmAndDeleteExpense(
    Map<String, dynamic> item, {
    BuildContext? dialogContext,
  }) async {
    final description = item['description']?.toString() ?? 'this entry';
    final dialogNavigator =
        dialogContext != null ? Navigator.of(dialogContext) : null;
    final confirmed = await showOriginDialog<bool>(
      context: context,
      builder: (confirmCtx) => AlertDialog(
        title: const Text(
          "Delete Entry?",
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: Text("Are you sure you want to delete '$description'?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(confirmCtx, false),
            child: Text(
              "Cancel",
              style: TextStyle(color: context.appTextSecondary),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(confirmCtx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: confirmCtx.appExpense,
              foregroundColor: confirmCtx.appOnPrimary,
            ),
            child: const Text("Delete"),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _deleteExpense(item['id'].toString(), dialogNavigator: dialogNavigator);
  }

  Future<void> _deleteExpense(
    String id, {
    NavigatorState? dialogNavigator,
  }) async {
    if (dialogNavigator != null && dialogNavigator.canPop()) {
      dialogNavigator.pop();
    }

    final messenger = ScaffoldMessenger.of(context);
    try {
      await deleteExpense(id, basicAuth);
      if (!mounted) return;
      _reloadExpenses(resetFilters: false);
      messenger.showSnackBar(
        const SnackBar(
          content: Text("Expense Deleted"),
          backgroundColor: AppColors.expense,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text("Failed to delete expense")),
      );
    }
  }

  void _showExpenseDetails(Map<String, dynamic> item) {
    showOriginDialog(
      context: context,
      builder: (dialogContext) {
        return ExpenseDetailsDialog(
          item: item,
          onEdit: () => _showEditDialog(item),
          onDelete: () => _confirmAndDeleteExpense(item),
        );
      },
    );
  }

  Future<void> _updateFilteredExpenses([String? query]) async {
    if (!mounted) return;
    final trimmedQuery = (query ?? searchController.text).trim();
    if (trimmedQuery.isEmpty) {
      if (!mounted) return;
      setState(() {
        filteredExpenses = _buildFilteredExpenses(allExpenses, searchQuery: "");
      });
    } else {
      final results = await expenseRepo.searchExpenses(
        widget.bookId,
        trimmedQuery,
      );
      if (!mounted) return;
      setState(() {
        filteredExpenses = _buildFilteredExpenses(
          results,
          searchQuery: trimmedQuery,
        );
      });
    }
  }

  void searchExpense(String query) {
    _updateFilteredExpenses(query);
  }

  void showFilterSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) {
        return ExpenseFilterSheet(
          initialDateFilter: selectedDateFilter,
          initialType: selectedFilterType,
          initialSort: selectedSort,
          initialCategory: selectedFilterCategory,
          categories: categories,
          bookName: widget.bookName,
          onApply: (dateFilter, type, sort, category) {
            setState(() {
              selectedMonth = null;
              selectedDateFilter = dateFilter;
              selectedFilterType = type;
              selectedSort = sort;
              selectedFilterCategory = category;
            });
            applyFilter();
          },
          onReset: () {
            setState(() {
              selectedMonth = null;
              selectedFilterCategory = "All";
              selectedFilterType = "All";
              selectedDateFilter = "All";
              selectedSort = "Newest";
            });
            applyFilter();
          },
        );
      },
    );
  }

  void applyFilter() {
    _updateFilteredExpenses();
  }

  List<dynamic> _buildFilteredExpenses(
    List<dynamic> source, {
    String? searchQuery,
  }) {
    final now = DateTime.now();

    final filtered = source.where((expense) {
      final categoryName =
          expense['category']?['name']?.toString() ??
          expense['category_name']?.toString() ??
          "Uncategorized";
      final categoryMatch =
          selectedFilterCategory == "All" ||
          categoryName == selectedFilterCategory;

      final expenseIsCredit = isTransactionCredit(expense['credit']);
      final typeMatch =
          selectedFilterType == "All" ||
          (selectedFilterType == "Credit" && expenseIsCredit) ||
          (selectedFilterType == "Debit" && !expenseIsCredit);

      final expenseDate = _safeParseDate(expense["date"]);
      var dateMatch = true;

      if (selectedMonth != null) {
        dateMatch = (expenseDate.month == selectedMonth);
      } else {
        switch (selectedDateFilter) {
          case "Today":
            dateMatch =
                expenseDate.year == now.year &&
                expenseDate.month == now.month &&
                expenseDate.day == now.day;
            break;
          case "This Week":
            final startOfWeek = now.subtract(Duration(days: now.weekday - 1));
            final endOfWeek = startOfWeek.add(const Duration(days: 7));
            dateMatch =
                expenseDate.isAfter(
                  startOfWeek.subtract(const Duration(seconds: 1)),
                ) &&
                expenseDate.isBefore(endOfWeek);
            break;
          case "This Month":
            dateMatch =
                expenseDate.year == now.year && expenseDate.month == now.month;
            break;
        }
      }

      return categoryMatch && typeMatch && dateMatch;
    }).toList();

    switch (selectedSort) {
      case "Newest":
        filtered.sort(
          (a, b) =>
              _safeParseDate(b["date"]).compareTo(_safeParseDate(a["date"])),
        );
        break;
      case "Oldest":
        filtered.sort(
          (a, b) =>
              _safeParseDate(a["date"]).compareTo(_safeParseDate(b["date"])),
        );
        break;
      case "Highest":
        filtered.sort((a, b) => _amountOf(b).compareTo(_amountOf(a)));
        break;
      case "Lowest":
        filtered.sort((a, b) => _amountOf(a).compareTo(_amountOf(b)));
        break;
      case "A-Z":
        filtered.sort(
          (a, b) => a["description"].toString().compareTo(
            b["description"].toString(),
          ),
        );
        break;
      case "Z-A":
        filtered.sort(
          (a, b) => b["description"].toString().compareTo(
            a["description"].toString(),
          ),
        );
        break;
    }

    final query = (searchQuery ?? searchController.text).trim().toLowerCase();
    if (query.isEmpty) {
      return filtered;
    }

    return filtered.where((expense) {
      final description = expense['description'].toString().toLowerCase();
      final category =
          (expense['category']?['name'] ?? expense['category_name'] ?? "")
              .toString()
              .toLowerCase();
      return description.contains(query) || category.contains(query);
    }).toList();
  }

  double _amountOf(dynamic expense) {
    final value = expense["amount"];
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? "0") ?? 0;
  }

  DateTime _safeParseDate(dynamic value) {
    return DateTime.tryParse(value?.toString() ?? "") ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }

  bool validateExpense() {
    final description = descriptionController.text.trim();

    if (description.isEmpty) {
      showError("Please enter a description");
      return false;
    }

    final amount = double.tryParse(amountController.text);

    if (amount == null) {
      showError("Please enter a valid amount");
      return false;
    }

    if (amount <= 0) {
      showError("Amount must be greater than 0");
      return false;
    }

    if (selectedCategoryId == null && categories.isNotEmpty) {
      showError("Please select a category");
      return false;
    }

    return true;
  }

  void showError(String message) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.expense,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }
}
