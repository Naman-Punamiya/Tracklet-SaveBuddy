import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/custom_widgets/rubber_band_selector.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

class ReportCategoryData {
  final String name;
  final double amount;
  final int count;
  final double percentage;
  final Color color;

  const ReportCategoryData({
    required this.name,
    required this.amount,
    required this.count,
    required this.percentage,
    required this.color,
  });
}

class ReportIntervalData {
  final String label;
  final double income;
  final double expense;

  const ReportIntervalData({
    required this.label,
    required this.income,
    required this.expense,
  });
}

class ReportComponents {
  static const List<Color> chartPalette = [
    Color(0xFF1E4D38), // Forest green
    Color(0xFF84A98C), // Sage green
    Color(0xFFC29B38), // Ochre gold
    Color(0xFFB33927), // Terracotta rust
    Color(0xFF1E6F43), // Income green
    Color(0xFF6B7280), // Slate grey
    Color(0xFF3B82F6), // Blue
    Color(0xFF8B5CF6), // Purple
  ];

  static Color _accent(bool isDark) =>
      isDark ? AppColors.primaryAccent : AppColors.primary;

  static Color _cardBg(bool isDark) =>
      isDark ? AppColors.darkCard : AppColors.lightCard;

  static Color _borderColor(bool isDark) =>
      isDark ? AppColors.borderDark : AppColors.borderLight;

  static Color _textPrimary(bool isDark) =>
      isDark ? AppColors.textPrimaryDark : AppColors.textPrimary;

  static Color _textSecondary(bool isDark) =>
      isDark ? AppColors.textSecondaryDark : AppColors.textSecondary;

  // ---------------------------------------------------------------------------
  // 1. Period Navigator (‹ October 2024 ›)
  // ---------------------------------------------------------------------------
  static Widget buildPeriodNavigator({
    required BuildContext context,
    required bool isDark,
    required int selectedPeriodIndex,
    required DateTime selectedDate,
    required String periodSelectorTitle,
    required String periodWord,
    required VoidCallback onPrevious,
    required VoidCallback onNext,
    required VoidCallback onCurrent,
    required VoidCallback onSelectMonth,
  }) {
    final now = DateTime.now();
    final Color accent = _accent(isDark);
    bool isCurrentPeriod = false;
    if (selectedPeriodIndex == 0) {
      final startNow = now.subtract(Duration(days: now.weekday - 1));
      final startSel = selectedDate.subtract(Duration(days: selectedDate.weekday - 1));
      isCurrentPeriod = startNow.year == startSel.year &&
          startNow.month == startSel.month &&
          startNow.day == startSel.day;
    } else if (selectedPeriodIndex == 1) {
      isCurrentPeriod = now.year == selectedDate.year && now.month == selectedDate.month;
    } else if (selectedPeriodIndex == 2) {
      isCurrentPeriod = now.year == selectedDate.year;
    } else {
      isCurrentPeriod = true;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderColor(isDark), width: 0.8),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left_rounded, size: 22),
            color: _textSecondary(isDark),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onPressed: selectedPeriodIndex == 3 ? null : onPrevious,
            tooltip: "Previous $periodWord",
          ),
          Expanded(
            child: Center(
              child: Semantics(
                button: selectedPeriodIndex == 1,
                label: selectedPeriodIndex == 1
                    ? "Select month, currently $periodSelectorTitle"
                    : periodSelectorTitle,
                child: InkWell(
                  onTap: selectedPeriodIndex == 1 ? onSelectMonth : null,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            Icons.calendar_today_outlined,
                            size: 14,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            periodSelectorTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: _textPrimary(isDark),
                            ),
                          ),
                        ),
                        if (selectedPeriodIndex == 1) ...[
                          const SizedBox(width: 4),
                          ExcludeSemantics(
                            child: Icon(
                              Icons.arrow_drop_down_rounded,
                              size: 18,
                              color: _textSecondary(isDark),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isCurrentPeriod && selectedPeriodIndex != 3)
                TextButton(
                  onPressed: onCurrent,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    minimumSize: const Size(48, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    "Current",
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                ),
              IconButton(
                icon: const Icon(Icons.chevron_right_rounded, size: 22),
                color: _textSecondary(isDark),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                onPressed: selectedPeriodIndex == 3 ? null : onNext,
                tooltip: "Next $periodWord",
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 2. Total Spent Section
  // ---------------------------------------------------------------------------
  static Widget buildTotalSpentSection({
    required bool isDark,
    required String periodWord,
    required double totalExpense,
    required double totalIncome,
    required double balance,
    required String Function(double) formatAmount,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          "Spent this $periodWord",
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: _textSecondary(isDark),
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          formatAmount(totalExpense),
          style: GoogleFonts.newsreader(
            fontSize: 40,
            fontWeight: FontWeight.bold,
            letterSpacing: -0.5,
            color: _textPrimary(isDark),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: (isDark ? AppColors.primaryAccent : AppColors.income).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                "Income: ${formatAmount(totalIncome)}",
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isDark ? AppColors.primaryAccent : AppColors.income,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: (balance >= 0
                        ? (isDark ? AppColors.primaryAccent : AppColors.income)
                        : (isDark ? AppColors.expenseDark : AppColors.expense))
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                "Net: ${balance >= 0 ? '+' : ''}${formatAmount(balance)}",
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: balance >= 0
                      ? (isDark ? AppColors.primaryAccent : AppColors.income)
                      : (isDark ? AppColors.expenseDark : AppColors.expense),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 3. Breakdown Section (Donut Chart + Progress Bars)
  // ---------------------------------------------------------------------------
  static Widget buildBreakdownSection({
    required bool isDark,
    required List<ReportCategoryData> categoryBreakdown,
    required double totalExpense,
    required int expenseEntriesCount,
    required String periodWord,
    required String Function(double) formatAmount,
  }) {
    final topCategories = categoryBreakdown.take(3).toList();
    if (categoryBreakdown.length > 3) {
      final others = categoryBreakdown.skip(3).toList();
      final double othersSum = others.fold(0.0, (acc, item) => acc + item.amount);
      final int othersCount = others.fold(0, (acc, item) => acc + item.count);
      final double othersPct = totalExpense > 0 ? (othersSum / totalExpense) * 100.0 : 0.0;
      topCategories.add(
        ReportCategoryData(
          name: "Others",
          amount: othersSum,
          count: othersCount,
          percentage: othersPct,
          color: const Color(0xFF6B7280),
        ),
      );
    }

    final sections = <PieChartSectionData>[];
    if (topCategories.isNotEmpty && totalExpense > 0) {
      for (var cat in topCategories) {
        sections.add(
          PieChartSectionData(
            value: cat.amount,
            color: cat.color,
            radius: 16,
            showTitle: false,
          ),
        );
      }
    } else {
      sections.add(
        PieChartSectionData(
          value: 1,
          color: isDark ? AppColors.borderDark : const Color(0xFFE5E0D5),
          radius: 16,
          showTitle: false,
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor(isDark), width: 0.8),
      ),
      child: topCategories.isEmpty
          ? Container(
              padding: const EdgeInsets.symmetric(vertical: 20),
              alignment: Alignment.center,
              child: Text(
                "No expense entries found for this $periodWord.",
                style: TextStyle(
                  fontSize: 13,
                  color: _textSecondary(isDark),
                  fontStyle: FontStyle.italic,
                ),
              ),
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: 120,
                  height: 120,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      PieChart(
                        PieChartData(
                          sections: sections,
                          centerSpaceRadius: 36,
                          sectionsSpace: 0,
                          startDegreeOffset: -90,
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            "$expenseEntriesCount",
                            style: GoogleFonts.newsreader(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: _textPrimary(isDark),
                              height: 1.0,
                            ),
                          ),
                          Text(
                            "entries",
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: _textSecondary(isDark),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    children: topCategories.map((cat) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      ExcludeSemantics(
                                        child: Container(
                                          width: 8,
                                          height: 8,
                                          decoration: BoxDecoration(
                                            color: cat.color,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          "${cat.name} · ${cat.percentage.toStringAsFixed(0)}%",
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: _textPrimary(isDark),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  formatAmount(cat.amount),
                                  style: GoogleFonts.newsreader(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: _textPrimary(isDark),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Container(
                              height: 5,
                              width: double.infinity,
                              decoration: BoxDecoration(
                                color: isDark ? AppColors.borderDark : const Color(0xFFEFECE6),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: (cat.percentage / 100.0).clamp(0.02, 1.0),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: cat.color,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
    );
  }

  // ---------------------------------------------------------------------------
  // 4. Income vs Spending Card
  // ---------------------------------------------------------------------------
  static Widget buildIncomeVsSpendingCard({
    required bool isDark,
    required List<ReportIntervalData> intervalData,
    required int? selectedBarIndex,
    required ValueChanged<int?> onBarSelected,
    required String Function(double) formatAmount,
  }) {
    double maxVal = 0.0;
    for (var d in intervalData) {
      if (d.income > maxVal) maxVal = d.income;
      if (d.expense > maxVal) maxVal = d.expense;
    }
    if (maxVal == 0) maxVal = 100.0;
    final Color incomeColor = isDark ? AppColors.primaryAccent : AppColors.primary;
    final Color expenseColor = isDark ? AppColors.expenseDark : AppColors.expense;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor(isDark), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 6,
              children: [
                Text(
                  "Cash flow",
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _textSecondary(isDark),
                  ),
                ),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ExcludeSemantics(
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: incomeColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          "Income",
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: _textSecondary(isDark),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ExcludeSemantics(
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: expenseColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          "Spending",
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: _textSecondary(isDark),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 120,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(intervalData.length, (index) {
                final item = intervalData[index];
                final incomeHeight = (item.income / maxVal).clamp(0.0, 1.0) * 80.0;
                final expenseHeight = (item.expense / maxVal).clamp(0.0, 1.0) * 80.0;
                final isSelected = selectedBarIndex == index;

                return Semantics(
                  button: true,
                  selected: isSelected,
                  label:
                      "${item.label}: Income ${formatAmount(item.income)}, Spending ${formatAmount(item.expense)}",
                  child: GestureDetector(
                    onTap: () {
                      if (selectedBarIndex == index) {
                        onBarSelected(null);
                      } else {
                        onBarSelected(index);
                      }
                    },
                    behavior: HitTestBehavior.opaque,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        ExcludeSemantics(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: isSelected
                                ? BoxDecoration(
                                    color: incomeColor.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  )
                                : null,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Container(
                                  width: 12,
                                  height: incomeHeight > 4 ? incomeHeight : 4,
                                  decoration: BoxDecoration(
                                    color: incomeColor,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Container(
                                  width: 12,
                                  height: expenseHeight > 4 ? expenseHeight : 4,
                                  decoration: BoxDecoration(
                                    color: expenseColor,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          item.label,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                            color: isSelected ? incomeColor : _textSecondary(isDark),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),
          if (selectedBarIndex != null && selectedBarIndex < intervalData.length) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkBackground : const Color(0xFFF5F2EB),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    "${intervalData[selectedBarIndex].label} Details:",
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _textPrimary(isDark),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        "Income: ${formatAmount(intervalData[selectedBarIndex].income)}",
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: incomeColor,
                        ),
                      ),
                      Text(
                        "Spent: ${formatAmount(intervalData[selectedBarIndex].expense)}",
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: expenseColor,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 5. Highlight Quote Card (Cursive Insight)
  // ---------------------------------------------------------------------------
  static Widget buildHighlightCard({
    required bool isDark,
    required List<ReportCategoryData> categoryBreakdown,
    required double totalExpense,
    required String periodWord,
  }) {
    String message;
    if (categoryBreakdown.isNotEmpty && totalExpense > 0) {
      final topCat = categoryBreakdown.first;
      message = "\"${topCat.name} is your biggest expense this $periodWord.\"";
    } else {
      message = "\"No expenses recorded this $periodWord. Great job on keeping costs down!\"";
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : const Color(0xFFF7F4EE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderColor(isDark), width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 4,
              color: isDark ? AppColors.primaryAccent : AppColors.primary,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Text(
                  message,
                  style: GoogleFonts.caveat(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    fontStyle: FontStyle.italic,
                    color: isDark ? AppColors.textPrimaryDark : AppColors.primary,
                    height: 1.25,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 6. Overview Stats (Avg, Highest, Lowest, Total Entries)
  // ---------------------------------------------------------------------------
  static Widget buildOverviewStats({
    required bool isDark,
    required double averageExpense,
    required double highestExpense,
    required double lowestExpense,
    required int expenseEntriesCount,
    required String Function(double) formatAmount,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor(isDark), width: 0.8),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _buildStatColumn(
                  "AVERAGE",
                  formatAmount(averageExpense),
                  isDark,
                ),
              ),
              Container(
                width: 1,
                height: 38,
                color: _borderColor(isDark),
              ),
              Expanded(
                child: _buildStatColumn(
                  "HIGHEST",
                  formatAmount(highestExpense),
                  isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: _borderColor(isDark), thickness: 0.8),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildStatColumn(
                  "LOWEST",
                  formatAmount(lowestExpense),
                  isDark,
                ),
              ),
              Container(
                width: 1,
                height: 38,
                color: _borderColor(isDark),
              ),
              Expanded(
                child: _buildStatColumn(
                  "ENTRIES",
                  "$expenseEntriesCount",
                  isDark,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static Widget _buildStatColumn(String label, String value, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: AppTextTheme.sectionLabel.copyWith(
              fontSize: 10,
              color: _textSecondary(isDark),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: GoogleFonts.newsreader(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: _textPrimary(isDark),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 7. All Categories Breakdown List
  // ---------------------------------------------------------------------------
  static Widget buildAllCategoriesSection({
    required bool isDark,
    required List<ReportCategoryData> categoryBreakdown,
    required bool showAllCategories,
    required VoidCallback onToggle,
    required String Function(double) formatAmount,
  }) {
    if (categoryBreakdown.isEmpty) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor(isDark), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        ExcludeSemantics(
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: _accent(isDark).withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.pie_chart_outline_rounded,
                              color: _accent(isDark),
                              size: 16,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            "All Categories Breakdown",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: _textPrimary(isDark),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        "${categoryBreakdown.length} categories",
                        style: TextStyle(fontSize: 12, color: _textSecondary(isDark)),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        showAllCategories ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                        color: _textSecondary(isDark),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (showAllCategories) ...[
            Divider(height: 1, thickness: 0.8, color: _borderColor(isDark)),
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              itemCount: categoryBreakdown.length,
              separatorBuilder: (context, index) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final cat = categoryBreakdown[index];
                final mono = cat.name.trim().length >= 2
                    ? cat.name.trim().substring(0, 2).toUpperCase()
                    : cat.name.trim().toUpperCase();

                return Row(
                  children: [
                    ExcludeSemantics(
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: cat.color.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          mono,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: cat.color,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cat.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: _textPrimary(isDark),
                            ),
                          ),
                          Text(
                            "${cat.count} ${cat.count == 1 ? 'transaction' : 'transactions'} • ${cat.percentage.toStringAsFixed(1)}%",
                            style: TextStyle(
                              fontSize: 11,
                              color: _textSecondary(isDark),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      formatAmount(cat.amount),
                      style: GoogleFonts.newsreader(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary(isDark),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 8. Month Picker Sheet
  // ---------------------------------------------------------------------------
  static void showMonthPickerSheet({
    required BuildContext context,
    required DateTime selectedDate,
    required ValueChanged<DateTime> onDateSelected,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Color accent = _accent(isDark);
    DateTime tempDate = selectedDate;

    showModalBottomSheet(
      context: context,
      backgroundColor: _cardBg(isDark),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF475569) : Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          onPressed: () {
                            setModalState(() {
                              tempDate = DateTime(tempDate.year - 1, tempDate.month, 1);
                            });
                          },
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Text(
                          "${tempDate.year}",
                          style: GoogleFonts.newsreader(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: _textPrimary(isDark),
                          ),
                        ),
                        IconButton(
                          onPressed: () {
                            setModalState(() {
                              tempDate = DateTime(tempDate.year + 1, tempDate.month, 1);
                            });
                          },
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: 12,
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 2.2,
                      ),
                      itemBuilder: (context, i) {
                        final monthNum = i + 1;
                        final isCurrent = tempDate.month == monthNum;
                        final monthLabel = DateFormat('MMM').format(DateTime(2026, monthNum));
                        return RubberBandSelector(
                          isSelected: isCurrent,
                          child: GestureDetector(
                            onTap: () {
                              Navigator.pop(ctx);
                              onDateSelected(DateTime(tempDate.year, monthNum, 1));
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              decoration: BoxDecoration(
                                color: isCurrent
                                    ? (isDark ? AppColors.primaryButtonDark : accent)
                                    : (isDark ? AppColors.darkBackground : const Color(0xFFF3F0E8)),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                monthLabel,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                                  color: isCurrent
                                      ? Colors.white
                                      : (isDark ? AppColors.textPrimaryDark : _textPrimary(isDark)),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
