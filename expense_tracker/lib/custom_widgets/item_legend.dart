import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:flutter/material.dart';

class LegendBox extends StatelessWidget {
  final Color color;
  final String name;
  final double amount;

  const LegendBox({
    super.key,
    required this.color,
    required this.name,
    required this.amount,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            "$name (${CurrencyService.formatCompact(amount)})",
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Theme.of(context).brightness == Brightness.dark
                  ? AppColors.textPrimaryDark
                  : AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
