import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:flutter/material.dart';

class CategoryBreakdownTile extends StatelessWidget {
  final String category;
  final double amount;
  final double percent;
  final Color color;

  const CategoryBreakdownTile({
    super.key,
    required this.category,
    required this.amount,
    required this.percent,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor =
        isDark ? AppColors.textPrimaryDark : AppColors.textPrimary;
    final accentColor =
        isDark ? Color.lerp(color, Colors.white, 0.35)! : color;

    return Semantics(
      label: '$category, ${CurrencyService.formatCompact(amount)}, ${percent.toStringAsFixed(0)} percent',
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 6.0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ExcludeSemantics(
              child: CircleAvatar(
                radius: 20,
                backgroundColor: color,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          category,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textColor),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        CurrencyService.formatCompact(amount),
                        style: TextStyle(color: textColor),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: (percent / 100).clamp(0.0, 1.0),
                    minHeight: 8,
                    color: color,
                    backgroundColor: isDark
                        ? AppColors.borderDark
                        : AppColors.borderLight,
                    borderRadius: BorderRadius.circular(20),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              "${percent.toStringAsFixed(0)}%",
              style: TextStyle(color: accentColor),
            ),
          ],
        ),
      ),
    );
  }
}
