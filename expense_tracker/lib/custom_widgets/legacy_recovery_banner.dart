import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_spacing.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:flutter/material.dart';

/// Non-blocking prompt shown to authenticated users when unresolved local records
/// or legacy server-ID conflicts are present.
///
/// Deliberately displays only aggregate counts and financial totals before the
/// user explicitly selects [onReview].
class LegacyRecoveryBanner extends StatelessWidget {
  final LegacyUnresolvedSummary summary;
  final bool hasSyncConflict;
  final bool isBusy;
  final VoidCallback onReview;
  final VoidCallback onClaim;
  final VoidCallback onDiscard;
  final VoidCallback onPostpone;

  const LegacyRecoveryBanner({
    super.key,
    required this.summary,
    required this.hasSyncConflict,
    required this.isBusy,
    required this.onReview,
    required this.onClaim,
    required this.onDiscard,
    required this.onPostpone,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.darkCard : const Color(0xFFFDF8EC);
    final borderColor =
        isDark ? AppColors.warningDark.withValues(alpha: 0.4) : const Color(0xFFE7D39F);
    final accent = isDark ? AppColors.primaryAccent : AppColors.primary;
    final warnColor = isDark ? AppColors.warningDark : const Color(0xFFB45309);

    return Container(
      width: double.infinity,
      padding: AppSpacing.p16,
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: AppRadius.large,
        border: Border.all(color: borderColor, width: 1.1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.history_toggle_off_rounded, size: 22, color: warnColor),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Previous Local Records Need Review",
                      style: AppTextTheme.bodyLargeFor(context).copyWith(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      hasSyncConflict
                          ? "Some older local records could not be linked automatically and conflict with synced server IDs. They remain safely stored on this device until you decide."
                          : "Some previously stored local records could not be associated automatically with an account. They remain preserved locally for your review.",
                      style: AppTextTheme.bodySmallFor(context).copyWith(
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _CountChip(label: "${summary.booksCount} books"),
              _CountChip(label: "${summary.categoriesCount} categories"),
              _CountChip(label: "${summary.expensesCount} expenses"),
              _CountChip(label: "${summary.investmentsCount} investments"),
            ],
          ),
          if (summary.expensesCount > 0 || summary.investmentsCount > 0) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (summary.expensesCount > 0) ...[
                  Text(
                    "Income: ${CurrencyService.format(summary.totalIncome)}",
                    style: AppTextTheme.bodySmallFor(context).copyWith(
                      color: context.appIncome,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    "Expenses: ${CurrencyService.format(summary.totalExpenses)}",
                    style: AppTextTheme.bodySmallFor(context).copyWith(
                      color: context.appExpense,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    "Net: ${CurrencyService.format(summary.netBalance)}",
                    style: AppTextTheme.bodySmallFor(context).copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (summary.investmentsCount > 0)
                  Text(
                    "Investments: ${CurrencyService.format(summary.totalInvestments)}",
                    style: AppTextTheme.bodySmallFor(context).copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ElevatedButton(
                onPressed: isBusy ? null : onClaim,
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.appButtonBg,
                  foregroundColor: context.appOnPrimary,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  minimumSize: const Size(48, 44),
                  shape: RoundedRectangleBorder(borderRadius: AppRadius.medium),
                ),
                child: const Text("Claim"),
              ),
              OutlinedButton(
                onPressed: isBusy ? null : onReview,
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: accent.withValues(alpha: 0.45)),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  minimumSize: const Size(48, 44),
                  shape: RoundedRectangleBorder(borderRadius: AppRadius.medium),
                ),
                child: const Text("Review"),
              ),
              TextButton(
                onPressed: isBusy ? null : onDiscard,
                style: TextButton.styleFrom(
                  foregroundColor: context.appExpense,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  minimumSize: const Size(48, 44),
                ),
                child: const Text("Discard"),
              ),
              TextButton(
                onPressed: isBusy ? null : onPostpone,
                style: TextButton.styleFrom(
                  foregroundColor: context.appTextSecondary,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  minimumSize: const Size(48, 44),
                ),
                child: const Text("Later"),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CountChip extends StatelessWidget {
  final String label;

  const _CountChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkBackground : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppColors.borderDark : AppColors.borderLight,
        ),
      ),
      child: Text(
        label,
        style: AppTextTheme.bodySmallFor(context).copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
