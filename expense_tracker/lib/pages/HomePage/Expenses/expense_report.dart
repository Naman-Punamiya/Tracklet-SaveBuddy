import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/core/widgets/app_loading.dart';
import 'package:expense_tracker/custom_widgets/download_pdf_button.dart';
import 'package:expense_tracker/custom_widgets/rubber_band_selector.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/report_components.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/money_utils.dart';

class ExpenseReport extends StatefulWidget {
  final String bookId;
  final String email;
  final String password;
  final String? bookName;

  const ExpenseReport({
    super.key,
    required this.bookId,
    required this.email,
    this.password = '',
    this.bookName,
  });

  @override
  State<ExpenseReport> createState() => _ExpenseReportState();
}

class _ExpenseReportState extends State<ExpenseReport> {
  final ExpenseRepository _expenseRepo = ExpenseRepository();
  final CategoryRepository _categoryRepo = CategoryRepository();

  late Future<void> _reportFuture;
  StreamSubscription<DatabaseChangeEvent>? _dbEventSubscription;
  List<dynamic> _allExpenses = [];

  // Period: 0 = Week, 1 = Month, 2 = Year, 3 = All time
  int _selectedPeriodIndex = 1; // Default to Month
  DateTime _selectedDate = DateTime.now();

  // Metrics
  double _totalExpense = 0.0;
  double _totalIncome = 0.0;
  double _balance = 0.0;
  double _averageExpense = 0.0;
  double _highestExpense = 0.0;
  double _lowestExpense = 0.0;
  int _expenseEntriesCount = 0;
  List<ReportCategoryData> _categoryBreakdown = [];
  List<ReportIntervalData> _intervalData = [];
  List<dynamic> _filteredItems = [];
  int? _selectedBarIndex;
  bool _showAllCategories = false;

  final List<Color> _chartPalette = ReportComponents.chartPalette;

  @override
  void initState() {
    super.initState();
    _reportFuture = _loadData();
    _dbEventSubscription = AppDataEvents.stream.listen((event) {
      if (!mounted) return;
      if (event.bookId == null || event.bookId == widget.bookId) {
        _loadData();
      }
    });
  }

  @override
  void dispose() {
    _dbEventSubscription?.cancel();
    super.dispose();
  }

  Future<void> _loadData() async {
    final items = await _expenseRepo.getExpenses(widget.bookId);
    await _categoryRepo.getCategories();
    if (!mounted) return;
    setState(() {
      _allExpenses = List<dynamic>.from(items);
      _recalculateReport();
    });
  }

  void _recalculateReport() {
    _filteredItems = _filterExpensesBySelectedPeriod(_allExpenses);

    int incMinor = 0;
    int expMinor = 0;
    final Map<String, int> catMinorSums = {};
    final Map<String, int> catCounts = {};
    final List<double> expenseAmounts = [];
    int expCount = 0;

    for (var item in _filteredItems) {
      final int amtMinor = item is Map
          ? MoneyUtils.rowMinorUnits(item)
          : MoneyUtils.toMinorUnits(item['amount']);
      final double amt = MoneyUtils.fromMinorUnits(amtMinor);
      final isCredit = isTransactionCredit(item['credit']);

      if (isCredit) {
        incMinor += amtMinor;
      } else {
        expMinor += amtMinor;
        expCount++;
        expenseAmounts.add(amt);

        final catName = _getCategoryName(item);
        catMinorSums[catName] = (catMinorSums[catName] ?? 0) + amtMinor;
        catCounts[catName] = (catCounts[catName] ?? 0) + 1;
      }
    }

    _totalIncome = MoneyUtils.fromMinorUnits(incMinor);
    _totalExpense = MoneyUtils.fromMinorUnits(expMinor);
    _balance = MoneyUtils.fromMinorUnits(incMinor - expMinor);
    _expenseEntriesCount = expCount;

    if (expenseAmounts.isNotEmpty) {
      _averageExpense = _totalExpense / expenseAmounts.length;
      _highestExpense = expenseAmounts.reduce((a, b) => a > b ? a : b);
      _lowestExpense = expenseAmounts.reduce((a, b) => a < b ? a : b);
    } else {
      _averageExpense = 0.0;
      _highestExpense = 0.0;
      _lowestExpense = 0.0;
    }

    // Build category breakdown sorted descending by minor amount
    final sortedCats = catMinorSums.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final List<ReportCategoryData> breakdown = [];
    for (int i = 0; i < sortedCats.length; i++) {
      final entry = sortedCats[i];
      final double catAmount = MoneyUtils.fromMinorUnits(entry.value);
      final pct = expMinor > 0 ? (entry.value / expMinor) * 100.0 : 0.0;
      final color = _chartPalette[i % _chartPalette.length];
      breakdown.add(
        ReportCategoryData(
          name: entry.key,
          amount: catAmount,
          count: catCounts[entry.key] ?? 1,
          percentage: pct,
          color: color,
        ),
      );
    }
    _categoryBreakdown = breakdown;

    // Calculate Interval Bars (Income vs Spending)
    _intervalData = _buildIntervalData(_filteredItems);
    _selectedBarIndex = null;
  }

  List<dynamic> _filterExpensesBySelectedPeriod(List<dynamic> items) {
    return items.where((item) {
      final date = _parseDate(item['date']);
      if (_selectedPeriodIndex == 0) {
        // Week
        final startOfWeek = _selectedDate.subtract(Duration(days: _selectedDate.weekday - 1));
        final monday = DateTime(startOfWeek.year, startOfWeek.month, startOfWeek.day);
        final sunday = monday.add(const Duration(days: 6, hours: 23, minutes: 59, seconds: 59));
        return date.isAfter(monday.subtract(const Duration(seconds: 1))) &&
            date.isBefore(sunday.add(const Duration(seconds: 1)));
      } else if (_selectedPeriodIndex == 1) {
        // Month
        return date.year == _selectedDate.year && date.month == _selectedDate.month;
      } else if (_selectedPeriodIndex == 2) {
        // Year
        return date.year == _selectedDate.year;
      } else {
        // All time
        return true;
      }
    }).toList();
  }

  List<ReportIntervalData> _buildIntervalData(List<dynamic> items) {
    if (_selectedPeriodIndex == 0) {
      // Week: Mon..Sun (7 bars)
      final List<int> incsMinor = List.filled(7, 0);
      final List<int> expsMinor = List.filled(7, 0);
      for (var item in items) {
        final date = _parseDate(item['date']);
        final dayIndex = (date.weekday - 1) % 7;
        final amtMinor = item is Map
            ? MoneyUtils.rowMinorUnits(item)
            : MoneyUtils.toMinorUnits(item['amount']);
        if (isTransactionCredit(item['credit'])) {
          incsMinor[dayIndex] += amtMinor;
        } else {
          expsMinor[dayIndex] += amtMinor;
        }
      }
      final days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
      return List.generate(
        7,
        (i) => ReportIntervalData(
          label: days[i],
          income: MoneyUtils.fromMinorUnits(incsMinor[i]),
          expense: MoneyUtils.fromMinorUnits(expsMinor[i]),
        ),
      );
    } else if (_selectedPeriodIndex == 1) {
      // Month: W1..W4
      final List<int> incsMinor = List.filled(4, 0);
      final List<int> expsMinor = List.filled(4, 0);
      for (var item in items) {
        final date = _parseDate(item['date']);
        final day = date.day;
        int weekBucket = 0;
        if (day <= 7) {
          weekBucket = 0;
        } else if (day <= 14) {
          weekBucket = 1;
        } else if (day <= 21) {
          weekBucket = 2;
        } else {
          weekBucket = 3;
        }
        final amtMinor = item is Map
            ? MoneyUtils.rowMinorUnits(item)
            : MoneyUtils.toMinorUnits(item['amount']);
        if (isTransactionCredit(item['credit'])) {
          incsMinor[weekBucket] += amtMinor;
        } else {
          expsMinor[weekBucket] += amtMinor;
        }
      }
      return [
        ReportIntervalData(label: "W1", income: MoneyUtils.fromMinorUnits(incsMinor[0]), expense: MoneyUtils.fromMinorUnits(expsMinor[0])),
        ReportIntervalData(label: "W2", income: MoneyUtils.fromMinorUnits(incsMinor[1]), expense: MoneyUtils.fromMinorUnits(expsMinor[1])),
        ReportIntervalData(label: "W3", income: MoneyUtils.fromMinorUnits(incsMinor[2]), expense: MoneyUtils.fromMinorUnits(expsMinor[2])),
        ReportIntervalData(label: "W4", income: MoneyUtils.fromMinorUnits(incsMinor[3]), expense: MoneyUtils.fromMinorUnits(expsMinor[3])),
      ];
    } else if (_selectedPeriodIndex == 2) {
      // Year: Q1..Q4
      final List<int> incsMinor = List.filled(4, 0);
      final List<int> expsMinor = List.filled(4, 0);
      for (var item in items) {
        final date = _parseDate(item['date']);
        final qIndex = ((date.month - 1) ~/ 3).clamp(0, 3);
        final amtMinor = item is Map
            ? MoneyUtils.rowMinorUnits(item)
            : MoneyUtils.toMinorUnits(item['amount']);
        if (isTransactionCredit(item['credit'])) {
          incsMinor[qIndex] += amtMinor;
        } else {
          expsMinor[qIndex] += amtMinor;
        }
      }
      return [
        ReportIntervalData(label: "Q1", income: MoneyUtils.fromMinorUnits(incsMinor[0]), expense: MoneyUtils.fromMinorUnits(expsMinor[0])),
        ReportIntervalData(label: "Q2", income: MoneyUtils.fromMinorUnits(incsMinor[1]), expense: MoneyUtils.fromMinorUnits(expsMinor[1])),
        ReportIntervalData(label: "Q3", income: MoneyUtils.fromMinorUnits(incsMinor[2]), expense: MoneyUtils.fromMinorUnits(expsMinor[2])),
        ReportIntervalData(label: "Q4", income: MoneyUtils.fromMinorUnits(incsMinor[3]), expense: MoneyUtils.fromMinorUnits(expsMinor[3])),
      ];
    } else {
      // All time: Distinct sorted years present in data (or last 4 years if empty)
      final currentYear = DateTime.now().year;
      final Set<int> yearSet = {};
      for (var item in items) {
        yearSet.add(_parseDate(item['date']).year);
      }
      final List<int> years = yearSet.isEmpty
          ? [currentYear - 3, currentYear - 2, currentYear - 1, currentYear]
          : (yearSet.toList()..sort());
      final Map<int, int> incsMinor = {for (final y in years) y: 0};
      final Map<int, int> expsMinor = {for (final y in years) y: 0};
      for (var item in items) {
        final y = _parseDate(item['date']).year;
        final amtMinor = item is Map
            ? MoneyUtils.rowMinorUnits(item)
            : MoneyUtils.toMinorUnits(item['amount']);
        if (isTransactionCredit(item['credit'])) {
          incsMinor[y] = (incsMinor[y] ?? 0) + amtMinor;
        } else {
          expsMinor[y] = (expsMinor[y] ?? 0) + amtMinor;
        }
      }
      return years
          .map(
            (y) => ReportIntervalData(
              label: "$y",
              income: MoneyUtils.fromMinorUnits(incsMinor[y] ?? 0),
              expense: MoneyUtils.fromMinorUnits(expsMinor[y] ?? 0),
            ),
          )
          .toList();
    }
  }

  String _getCategoryName(dynamic item) {
    if (item == null) return "General";
    if (item['category'] is Map && item['category']['name'] != null) {
      return item['category']['name'].toString();
    }
    if (item['category_name'] != null && item['category_name'].toString().trim().isNotEmpty) {
      return item['category_name'].toString();
    }
    return "General";
  }

  DateTime _parseDate(dynamic raw) {
    if (raw == null) return DateTime.now();
    try {
      return DateTime.parse(raw.toString());
    } catch (_) {
      return DateTime.now();
    }
  }

  String _formatAmount(double amount) {
    return CurrencyService.formatCompact(amount);
  }

  void _onPeriodTabChanged(int index) {
    if (_selectedPeriodIndex == index) return;
    setState(() {
      _selectedPeriodIndex = index;
      _recalculateReport();
    });
  }

  void _navigatePeriod(int direction) {
    setState(() {
      if (_selectedPeriodIndex == 0) {
        _selectedDate = _selectedDate.add(Duration(days: direction * 7));
      } else if (_selectedPeriodIndex == 1) {
        _selectedDate = DateTime(_selectedDate.year, _selectedDate.month + direction, 1);
      } else if (_selectedPeriodIndex == 2) {
        _selectedDate = DateTime(_selectedDate.year + direction, 1, 1);
      }
      _recalculateReport();
    });
  }

  String _getPeriodSelectorTitle() {
    if (_selectedPeriodIndex == 0) {
      final startOfWeek = _selectedDate.subtract(Duration(days: _selectedDate.weekday - 1));
      final endOfWeek = startOfWeek.add(const Duration(days: 6));
      return "${DateFormat('d MMM').format(startOfWeek)} – ${DateFormat('d MMM yyyy').format(endOfWeek)}";
    } else if (_selectedPeriodIndex == 1) {
      return DateFormat('MMMM yyyy').format(_selectedDate);
    } else if (_selectedPeriodIndex == 2) {
      return DateFormat('yyyy').format(_selectedDate);
    } else {
      return "All time";
    }
  }

  String _getPeriodWord() {
    if (_selectedPeriodIndex == 0) return "week";
    if (_selectedPeriodIndex == 1) return "month";
    if (_selectedPeriodIndex == 2) return "year";
    return "all time";
  }

  void _showMonthPickerSheet() {
    ReportComponents.showMonthPickerSheet(
      context: context,
      selectedDate: _selectedDate,
      onDateSelected: (newDate) {
        setState(() {
          _selectedDate = newDate;
          _recalculateReport();
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? AppColors.darkBackground : AppColors.lightBackground;

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        child: FutureBuilder<void>(
          future: _reportFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const AppLoading();
            }

            if (snapshot.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline_rounded, size: 48, color: Colors.redAccent),
                      const SizedBox(height: 12),
                      Text(
                        "Unable to load report data",
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: () {
                          setState(() {
                            _reportFuture = _loadData();
                          });
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: context.appButtonBg,
                          foregroundColor: context.appOnPrimary,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        child: const Text("Retry"),
                      ),
                    ],
                  ),
                ),
              );
            }

            return RefreshIndicator(
              color: AppColors.primary,
              onRefresh: () async {
                await _loadData();
              },
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Top Navigation Bar (‹ Book Name)
                    _buildTopNav(isDark),

                    const SizedBox(height: 12),

                    // Editorial Header
                    _buildHeader(isDark),

                    const SizedBox(height: 14),

                    // Period Underlined Tabs: Week | Month | Year | All time
                    _buildPeriodTabs(isDark),

                    const SizedBox(height: 14),

                    // Period Date Navigator
                    ReportComponents.buildPeriodNavigator(
                      context: context,
                      isDark: isDark,
                      selectedPeriodIndex: _selectedPeriodIndex,
                      selectedDate: _selectedDate,
                      periodSelectorTitle: _getPeriodSelectorTitle(),
                      periodWord: _getPeriodWord(),
                      onPrevious: () => _navigatePeriod(-1),
                      onNext: () => _navigatePeriod(1),
                      onCurrent: () {
                        setState(() {
                          _selectedDate = DateTime.now();
                          _recalculateReport();
                        });
                      },
                      onSelectMonth: _showMonthPickerSheet,
                    ),

                    const SizedBox(height: 16),

                    // Total Spent Section
                    ReportComponents.buildTotalSpentSection(
                      isDark: isDark,
                      periodWord: _getPeriodWord(),
                      totalExpense: _totalExpense,
                      totalIncome: _totalIncome,
                      balance: _balance,
                      formatAmount: _formatAmount,
                    ),

                    const SizedBox(height: 22),

                    // Section 1: BY CATEGORY
                    Text(
                      "BY CATEGORY",
                      style: AppTextTheme.sectionLabel.copyWith(
                        color: isDark ? AppColors.textSecondaryDark : AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ReportComponents.buildBreakdownSection(
                      isDark: isDark,
                      categoryBreakdown: _categoryBreakdown,
                      totalExpense: _totalExpense,
                      expenseEntriesCount: _expenseEntriesCount,
                      periodWord: _getPeriodWord(),
                      formatAmount: _formatAmount,
                    ),

                    const SizedBox(height: 22),

                    // Section 2: CASH FLOW
                    Text(
                      _selectedPeriodIndex == 0
                          ? "CASH FLOW BY DAY"
                          : (_selectedPeriodIndex == 1 ? "CASH FLOW BY WEEK" : "CASH FLOW"),
                      style: AppTextTheme.sectionLabel.copyWith(
                        color: isDark ? AppColors.textSecondaryDark : AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ReportComponents.buildIncomeVsSpendingCard(
                      isDark: isDark,
                      intervalData: _intervalData,
                      selectedBarIndex: _selectedBarIndex,
                      onBarSelected: (idx) {
                        setState(() {
                          _selectedBarIndex = idx;
                        });
                      },
                      formatAmount: _formatAmount,
                    ),

                    const SizedBox(height: 18),

                    // Section 3: Highlight Quote Card
                    ReportComponents.buildHighlightCard(
                      isDark: isDark,
                      categoryBreakdown: _categoryBreakdown,
                      totalExpense: _totalExpense,
                      periodWord: _getPeriodWord(),
                    ),

                    const SizedBox(height: 22),

                    // Section 4: OVERVIEW STATS
                    Text(
                      "OVERVIEW STATS",
                      style: AppTextTheme.sectionLabel.copyWith(
                        color: isDark ? AppColors.textSecondaryDark : AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ReportComponents.buildOverviewStats(
                      isDark: isDark,
                      averageExpense: _averageExpense,
                      highestExpense: _highestExpense,
                      lowestExpense: _lowestExpense,
                      expenseEntriesCount: _expenseEntriesCount,
                      formatAmount: _formatAmount,
                    ),

                    const SizedBox(height: 22),

                    // Section 5: All Categories Breakdown List
                    ReportComponents.buildAllCategoriesSection(
                      isDark: isDark,
                      categoryBreakdown: _categoryBreakdown,
                      showAllCategories: _showAllCategories,
                      onToggle: () {
                        setState(() {
                          _showAllCategories = !_showAllCategories;
                        });
                      },
                      formatAmount: _formatAmount,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Top Navigation Bar (‹ Book Name)
  // ---------------------------------------------------------------------------
  Widget _buildTopNav(bool isDark) {
    final backLabel = widget.bookName != null && widget.bookName!.isNotEmpty
        ? widget.bookName!
        : "Books";

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Semantics(
            button: true,
            label: 'Back to $backLabel',
            child: InkWell(
              onTap: () => Navigator.maybePop(context),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.chevron_left_rounded,
                      size: 22,
                      color: isDark ? AppColors.primaryAccent : AppColors.primary,
                    ),
                    const SizedBox(width: 2),
                    Flexible(
                      child: Text(
                        backLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.caveat(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          fontStyle: FontStyle.italic,
                          color: isDark ? AppColors.primaryAccent : AppColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        DownloadPdfButton(
          bookId: widget.bookId,
          bookName: widget.bookName ?? 'Expense Book',
          compact: true,
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Editorial Header
  // ---------------------------------------------------------------------------
  Widget _buildHeader(bool isDark) {
    String cursiveSubtitle;
    if (_selectedPeriodIndex == 0) {
      cursiveSubtitle = "This week at a glance";
    } else if (_selectedPeriodIndex == 1) {
      cursiveSubtitle = "${DateFormat('MMMM').format(_selectedDate)} at a glance";
    } else if (_selectedPeriodIndex == 2) {
      cursiveSubtitle = "${DateFormat('yyyy').format(_selectedDate)} at a glance";
    } else {
      cursiveSubtitle = "All time at a glance";
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          cursiveSubtitle,
          style: GoogleFonts.caveat(
            fontSize: 22,
            fontWeight: FontWeight.w600,
            fontStyle: FontStyle.italic,
            color: isDark ? AppColors.primaryAccent : AppColors.primary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          "Report",
          style: GoogleFonts.newsreader(
            fontSize: 34,
            fontWeight: FontWeight.bold,
            letterSpacing: -0.5,
            color: isDark ? AppColors.textPrimaryDark : AppColors.textPrimary,
            height: 1.1,
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Period Underlined Tabs: Week | Month | Year | All time
  // ---------------------------------------------------------------------------
  Widget _buildPeriodTabs(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: isDark ? AppColors.borderDark : AppColors.borderLight,
            width: 0.8,
          ),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _buildPeriodTab("Week", 0, isDark),
          _buildPeriodTab("Month", 1, isDark),
          _buildPeriodTab("Year", 2, isDark),
          _buildPeriodTab("All time", 3, isDark),
        ],
      ),
    );
  }

  Widget _buildPeriodTab(String label, int index, bool isDark) {
    final isSelected = _selectedPeriodIndex == index;
    final activeColor = isDark ? AppColors.primaryAccent : AppColors.primary;
    final inactiveColor = isDark ? AppColors.textMutedDark : AppColors.textMutedLight;

    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: RubberBandSelector(
        isSelected: isSelected,
        child: InkWell(
          onTap: () => _onPeriodTabChanged(index),
          borderRadius: BorderRadius.circular(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected ? activeColor : inactiveColor,
                  ),
                  child: Text(label),
                ),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: 24,
                height: 2.5,
                decoration: BoxDecoration(
                  color: isSelected ? activeColor : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
