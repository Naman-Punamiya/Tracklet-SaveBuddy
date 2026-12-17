import 'dart:async';

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_dimensions.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_spacing.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/core/widgets/app_loading.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/home_widget_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

/// Fast, focused expense entry screen opened directly from the Android
/// Home Screen Widget (`tracklet://quick-expense`).
class QuickExpensePage extends StatefulWidget {
  final int? widgetId;
  final bool isDialogMode;
  final bool initialIsCredit;
  final ExpenseRepository? expenseRepository;
  final CategoryRepository? categoryRepository;
  final HomeWidgetService? homeWidgetService;
  final VoidCallback? onOpenBooksRequested;

  const QuickExpensePage({
    super.key,
    this.widgetId,
    this.isDialogMode = false,
    this.initialIsCredit = false,
    this.expenseRepository,
    this.categoryRepository,
    this.homeWidgetService,
    this.onOpenBooksRequested,
  });

  @override
  State<QuickExpensePage> createState() => _QuickExpensePageState();
}

class _QuickExpensePageState extends State<QuickExpensePage> {
  static const double _maxAmount = 999999999.99;
  static const Set<String> _incomeOnlyNames = {'cash', 'upi', 'bank'};

  late final ExpenseRepository _expenseRepo;
  late final CategoryRepository _categoryRepo;
  late final HomeWidgetService _widgetService;

  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final FocusNode _amountFocusNode = FocusNode();

  bool _isLoading = true;
  bool _isSaving = false;
  bool _bookWasDeletedNotice = false;
  late bool _isCredit;
  String? _savedConfirmationText;
  String? _errorMessage;

  List<Map<String, dynamic>> _books = [];
  Map<String, dynamic>? _selectedBook;
  List<Map<String, dynamic>> _categories = [];
  Map<String, dynamic>? _selectedCategory;
  DateTime _selectedDate = DateTime.now();

  @override
  void initState() {
    super.initState();
    _expenseRepo = widget.expenseRepository ?? ExpenseRepository();
    _categoryRepo = widget.categoryRepository ?? CategoryRepository();
    _widgetService = widget.homeWidgetService ?? HomeWidgetService.instance;
    _isCredit = widget.initialIsCredit;
    _loadInitialData();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    _amountFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      // Ensure uninitialized fresh installs can still record locally in Guest Mode
      if (AuthSessionService.instance.isUninitialized) {
        await AuthSessionService.instance.startGuestSession();
      }

      final resolution = await _widgetService.resolveBookForQuickExpense(
        widgetId: widget.widgetId,
      );
      final rawCategories = await _categoryRepo.getCategories();
      final filteredCats = rawCategories
          .where((c) =>
              !_incomeOnlyNames.contains((c['name']?.toString() ?? '').trim().toLowerCase()))
          .map((c) => Map<String, dynamic>.from(c))
          .toList();
      final usableCategories = filteredCats.isNotEmpty
          ? filteredCats
          : rawCategories.map((c) => Map<String, dynamic>.from(c)).toList();

      if (!mounted) return;
      setState(() {
        _books = resolution.availableBooks
            .map((b) => Map<String, dynamic>.from(b))
            .toList();
        _selectedBook = resolution.selectedBook != null
            ? Map<String, dynamic>.from(resolution.selectedBook!)
            : null;
        _bookWasDeletedNotice = resolution.configuredBookWasDeleted;
        _categories = usableCategories;
        _selectedCategory =
            usableCategories.isNotEmpty ? usableCategories.first : null;
        _isLoading = false;
      });

      if (_books.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _amountFocusNode.requestFocus();
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Could not load your books or categories.';
      });
    }
  }

  Future<void> _selectBook(Map<String, dynamic> book) async {
    setState(() {
      _selectedBook = book;
      _bookWasDeletedNotice = false;
      _errorMessage = null;
    });
    final bookId = int.tryParse(book['id']?.toString() ?? '');
    if (bookId != null && bookId > 0) {
      unawaited(
        _widgetService.setConfiguredBookId(
          bookId,
          widgetId: widget.widgetId,
        ),
      );
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    final now = DateTime.now();
    setState(() {
      _selectedDate = DateTime(
        picked.year,
        picked.month,
        picked.day,
        now.hour,
        now.minute,
        now.second,
      );
    });
  }

  String _formatDateLabel(DateTime dt) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dt.year, dt.month, dt.day);
    if (target == today) return 'Today';
    if (target == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return DateFormat('d MMM yyyy').format(dt);
  }

  Future<void> _save() async {
    if (_isSaving) return;

    final rawAmount = _amountController.text.trim().replaceAll(',', '');
    final parsed = double.tryParse(rawAmount);
    if (parsed == null) {
      setState(() => _errorMessage = 'Please enter a valid amount.');
      return;
    }
    if (parsed <= 0) {
      setState(() => _errorMessage = 'Amount must be greater than 0.');
      return;
    }
    if (parsed > _maxAmount) {
      setState(() => _errorMessage = 'Amount is too large.');
      return;
    }
    if (_selectedBook == null) {
      setState(() => _errorMessage = 'Please select a book first.');
      return;
    }

    final bookIdStr = _selectedBook!['id']?.toString() ?? '';
    final bookId = int.tryParse(bookIdStr);
    if (bookId == null || bookId <= 0) {
      setState(() => _errorMessage = 'Selected book is invalid.');
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      // Verify the selected book still exists right before writing
      final resolution = await _widgetService.resolveBookForQuickExpense(
        widgetId: widget.widgetId,
      );
      final stillExists = resolution.availableBooks.any(
        (b) => b['id']?.toString() == bookIdStr,
      );
      if (!stillExists) {
        if (!mounted) return;
        setState(() {
          _isSaving = false;
          _books = resolution.availableBooks
              .map((b) => Map<String, dynamic>.from(b))
              .toList();
          _selectedBook = null;
          _bookWasDeletedNotice = true;
          _errorMessage =
              'That book was deleted. Please choose another book.';
        });
        return;
      }

      // Re-validate selected category if categories exist
      String? catId = _selectedCategory?['id']?.toString();
      String? catName = _selectedCategory?['name']?.toString();
      if (catId != null) {
        final latestCats = await _categoryRepo.getCategories();
        final catMatch = latestCats
            .where((c) => c['id']?.toString() == catId)
            .firstOrNull;
        if (catMatch == null) {
          catId = latestCats.isNotEmpty ? latestCats.first['id']?.toString() : null;
          catName =
              latestCats.isNotEmpty ? latestCats.first['name']?.toString() : null;
        }
      }

      final note = _noteController.text.trim();
      final description = note.isNotEmpty
          ? note
          : (catName != null && catName.isNotEmpty ? catName : 'Quick Expense');
      final basicAuth = AuthSessionService.instance.resolveBasicAuthHeader();

      await _expenseRepo.addExpenseReturningId(
        description,
        parsed.toStringAsFixed(2),
        bookIdStr,
        _isCredit,
        catId,
        catName,
        basicAuth,
        date: _selectedDate,
      );

      // Persist selected book preference and refresh widget (failures never undo save)
      try {
        await _widgetService.setConfiguredBookId(
          bookId,
          widgetId: widget.widgetId,
        );
      } catch (_) {}

      if (!mounted) return;
      if (widget.isDialogMode) {
        setState(() {
          _isSaving = false;
          _savedConfirmationText =
              'Saved ${CurrencyService.formatCompact(parsed)} to ${_selectedBook!['name'] ?? 'book'}';
        });
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (!mounted) return;
        await _widgetService.closePopup();
        return;
      }

      final messenger = ScaffoldMessenger.maybeOf(context);
      final navigator = Navigator.of(context);
      if (navigator.canPop()) {
        navigator.pop(true);
      } else {
        setState(() => _isSaving = false);
      }
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            'Added ${CurrencyService.formatCompact(parsed)} to ${_selectedBook!['name'] ?? 'book'}',
          ),
          backgroundColor: AppColors.primary,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = 'Could not save expense. Please try again.';
      });
    }
  }

  void _closePopupOrRoute() {
    if (_isSaving) return;
    if (widget.isDialogMode) {
      unawaited(_widgetService.closePopup());
      return;
    }
    Navigator.of(context).maybePop(false);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? AppColors.darkBackground : AppColors.lightBackground;
    final cardColor = isDark ? AppColors.darkSurface : AppColors.lightSurface;
    final accent = isDark ? AppColors.primaryAccent : AppColors.primary;

    if (widget.isDialogMode) {
      final size = MediaQuery.sizeOf(context);
      final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
      return Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _closePopupOrRoute,
                child: const SizedBox.expand(),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 420,
                      maxHeight: (size.height - bottomInset - 48).clamp(320.0, 680.0),
                    ),
                    child: Material(
                      color: bgColor,
                      elevation: 16,
                      borderRadius: BorderRadius.circular(24),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                            child: Row(
                              children: [
                                IconButton(
                                  icon: Icon(
                                    Icons.close_rounded,
                                    color: isDark
                                        ? Colors.white
                                        : AppColors.textPrimary,
                                  ),
                                  tooltip: 'Close',
                                  onPressed: _closePopupOrRoute,
                                ),
                                Expanded(
                                  child: Text(
                                    'Quick Expense',
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.newsreader(
                                      fontSize: 21,
                                      fontWeight: FontWeight.bold,
                                      color: isDark
                                          ? Colors.white
                                          : AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: _isSaving || _books.isEmpty
                                      ? null
                                      : _pickDate,
                                  icon: Icon(Icons.calendar_today_rounded,
                                      size: 14, color: accent),
                                  label: Text(
                                    _formatDateLabel(_selectedDate),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: accent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Flexible(
                            child: _savedConfirmationText != null
                                ? _buildSavedConfirmation(isDark, accent)
                                : (_isLoading
                                    ? const Padding(
                                        padding: EdgeInsets.all(40),
                                        child: AppLoading(),
                                      )
                                    : (_books.isEmpty
                                        ? SingleChildScrollView(
                                            child: _buildNoBooksState(
                                                isDark, accent),
                                          )
                                        : _buildEntryForm(
                                            isDark, cardColor, accent))),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        elevation: 0,
        leading: IconButton(
          icon: Icon(
            Icons.close_rounded,
            color: isDark ? Colors.white : AppColors.textPrimary,
          ),
          tooltip: 'Close',
          onPressed: _closePopupOrRoute,
        ),
        centerTitle: true,
        title: Text(
          'Quick Expense',
          style: GoogleFonts.newsreader(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : AppColors.textPrimary,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton.icon(
              onPressed: _isSaving || _books.isEmpty ? null : _pickDate,
              icon: Icon(Icons.calendar_today_rounded, size: 15, color: accent),
              label: Text(
                _formatDateLabel(_selectedDate),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: accent,
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: AppLoading())
            : _books.isEmpty
                ? _buildNoBooksState(isDark, accent)
                : _buildEntryForm(isDark, cardColor, accent),
      ),
    );
  }

  Widget _buildSavedConfirmation(bool isDark, Color accent) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.primaryAccent.withValues(alpha: 0.16)
                  : AppColors.primaryTint,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.check_rounded, size: 40, color: accent),
          ),
          const SizedBox(height: 14),
          Text(
            _savedConfirmationText ?? 'Saved!',
            textAlign: TextAlign.center,
            style: AppTextTheme.headlineLargeFor(context).copyWith(fontSize: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildNoBooksState(bool isDark, Color accent) {
    return Center(
      child: Padding(
        padding: AppSpacing.p24,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: AppSpacing.p24,
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.primaryAccent.withValues(alpha: 0.15)
                    : AppColors.primaryTint,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.menu_book_rounded,
                size: 56,
                color: accent,
              ),
            ),
            const SizedBox(height: AppSpacing.xLarge),
            Text(
              'No Books Yet',
              textAlign: TextAlign.center,
              style: AppTextTheme.headlineLargeFor(context),
            ),
            const SizedBox(height: AppSpacing.xSmall),
            Text(
              'Create a book in Tracklet first so Quick Expense knows where to save your entries.',
              textAlign: TextAlign.center,
              style: AppTextTheme.bodyMediumFor(context).copyWith(height: 1.4),
            ),
            const SizedBox(height: AppSpacing.xxLarge),
            ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: 200,
                minHeight: AppDimensions.buttonHeight50,
              ),
              child: ElevatedButton(
                onPressed: () {
                  if (widget.onOpenBooksRequested != null) {
                    widget.onOpenBooksRequested!();
                  } else {
                    Navigator.of(context).pop(false);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.appButtonBg,
                  foregroundColor: context.appOnPrimary,
                  shape: RoundedRectangleBorder(
                    borderRadius: AppRadius.medium,
                  ),
                ),
                child: const Text(
                  'Open Books',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEntryForm(bool isDark, Color cardColor, Color accent) {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_bookWasDeletedNotice)
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.warning
                          .withValues(alpha: isDark ? 0.2 : 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppColors.warning.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.info_outline_rounded,
                            size: 18, color: context.appWarning),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Your previously selected book was deleted. Please choose another book.',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                if (_errorMessage != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.expense
                          .withValues(alpha: isDark ? 0.22 : 0.10),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: context.appExpense.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline_rounded,
                            size: 18, color: context.appExpense),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: context.appExpense,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // Expense / Income Switcher
                Row(
                  children: [
                    ChoiceChip(
                      label: const Text('Expense'),
                      selected: !_isCredit,
                      onSelected: _isSaving
                          ? null
                          : (_) => setState(() => _isCredit = false),
                      selectedColor: accent,
                      backgroundColor: cardColor,
                      labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: !_isCredit
                            ? context.appOnPrimary
                            : (isDark ? Colors.white : AppColors.textPrimary),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Income'),
                      selected: _isCredit,
                      onSelected: _isSaving
                          ? null
                          : (_) => setState(() => _isCredit = true),
                      selectedColor: accent,
                      backgroundColor: cardColor,
                      labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _isCredit
                            ? context.appOnPrimary
                            : (isDark ? Colors.white : AppColors.textPrimary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // 1. Primary Amount Card
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isDark ? AppColors.borderDark : AppColors.borderLight,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Amount (${CurrencyService.currentCurrency})',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? AppColors.textMuted
                              : AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            CurrencyService.symbol,
                            style: GoogleFonts.newsreader(
                              fontSize: 36,
                              fontWeight: FontWeight.bold,
                              color: accent,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const Key('quick_expense_amount_field'),
                              controller: _amountController,
                              focusNode: _amountFocusNode,
                              autofocus: true,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'^\d{0,9}(\.\d{0,2})?$'),
                                ),
                              ],
                              onChanged: (_) {
                                if (_errorMessage != null) {
                                  setState(() => _errorMessage = null);
                                }
                              },
                              style: GoogleFonts.newsreader(
                                fontSize: 38,
                                fontWeight: FontWeight.bold,
                                color: isDark
                                    ? Colors.white
                                    : AppColors.textPrimary,
                              ),
                              decoration: InputDecoration(
                                hintText: '0.00',
                                hintStyle: GoogleFonts.newsreader(
                                  fontSize: 38,
                                  fontWeight: FontWeight.bold,
                                  color: isDark
                                      ? AppColors.textMuted
                                      : const Color(0xFFB8B3A8),
                                ),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                isDense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 18),

                // 2. Book Selector
                Text(
                  'Book',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isDark ? AppColors.textMuted : AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _books.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final book = _books[index];
                      final isSelected = _selectedBook != null &&
                          _selectedBook!['id']?.toString() ==
                              book['id']?.toString();
                      return ChoiceChip(
                        label: Text(book['name']?.toString() ?? 'Book'),
                        selected: isSelected,
                        onSelected: _isSaving ? null : (_) => _selectBook(book),
                        selectedColor: context.appButtonBg,
                        backgroundColor: cardColor,
                        labelStyle: TextStyle(
                          fontSize: 13.5,
                          fontWeight:
                              isSelected ? FontWeight.w600 : FontWeight.w500,
                          color: isSelected
                              ? context.appOnPrimary
                              : (isDark ? AppColors.textPrimaryDark : AppColors.textPrimary),
                        ),
                        side: BorderSide(
                          color: isSelected
                              ? accent
                              : (isDark
                                  ? AppColors.borderDark
                                  : AppColors.borderLight),
                        ),
                      );
                    },
                  ),
                ),

                const SizedBox(height: 18),

                // 3. Category Selector
                Text(
                  'Category',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isDark ? AppColors.textMuted : AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                if (_categories.isEmpty)
                  Text(
                    'No categories found — entry will save uncategorized.',
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark
                          ? AppColors.textMuted
                          : AppColors.textSecondary,
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _categories.map((cat) {
                      final isSelected = _selectedCategory != null &&
                          _selectedCategory!['id']?.toString() ==
                              cat['id']?.toString();
                      return ChoiceChip(
                        label: Text(cat['name']?.toString() ?? 'Category'),
                        selected: isSelected,
                        onSelected: _isSaving
                            ? null
                            : (_) => setState(() => _selectedCategory = cat),
                        selectedColor: context.appButtonBg,
                        backgroundColor: cardColor,
                        labelStyle: TextStyle(
                          fontSize: 13,
                          fontWeight:
                              isSelected ? FontWeight.w600 : FontWeight.w500,
                          color: isSelected
                              ? context.appOnPrimary
                              : (isDark ? AppColors.textPrimaryDark : AppColors.textPrimary),
                        ),
                        side: BorderSide(
                          color: isSelected
                              ? accent
                              : (isDark
                                  ? AppColors.borderDark
                                  : AppColors.borderLight),
                        ),
                      );
                    }).toList(),
                  ),

                const SizedBox(height: 18),

                // 4. Optional Description / Note
                Text(
                  'Note (optional)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isDark ? AppColors.textMuted : AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('quick_expense_note_field'),
                  controller: _noteController,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _save(),
                  style: TextStyle(
                    fontSize: 15,
                    color: isDark ? Colors.white : AppColors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: 'e.g. Coffee, Lunch, Groceries',
                    filled: true,
                    fillColor: cardColor,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: isDark
                            ? AppColors.borderDark
                            : AppColors.borderLight,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: isDark
                            ? AppColors.borderDark
                            : AppColors.borderLight,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Prominent Save Expense CTA
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: SizedBox(
            width: double.infinity,
            height: AppDimensions.buttonHeight52,
            child: ElevatedButton(
              key: const Key('quick_expense_save_button'),
              onPressed: _isSaving ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: context.appButtonBg,
                foregroundColor: context.appOnPrimary,
                elevation: 1,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: _isSaving
                  ? AppButtonLoading(
                      color: context.appOnPrimary,
                    )
                  : const Text(
                      'Save Expense',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}
