import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_spacing.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/guest_migration_models.dart';
import 'package:flutter/material.dart';

/// Unified non-blocking prompt card shown to authenticated users when local
/// device data requires user attention across two strictly isolated scopes:
/// 1. Guest Mode data (`owner_scope = 'guest'`) awaiting explicit migration.
/// 2. Legacy unresolved records (`owner_scope = 'legacy_unresolved'`).
///
/// Never mixes counts across scopes and never exposes individual transaction
/// descriptions prior to explicit user Review/Preview.
class LocalDataAttentionCard extends StatelessWidget {
  final String currentAccountEmail;
  final int currentUserId;

  // Section 1: Guest Migration
  final bool showGuestSection;
  final GuestMigrationSummary? guestSummary;
  final MigrationCheckpoint? guestCheckpoint;
  final bool isGuestBusy;
  final List<ActiveOperationSnapshot> stalledOperations;
  final VoidCallback? onReviewAndMigrateGuest;
  final VoidCallback? onPostponeGuest;
  final VoidCallback? onResolveCrossAccountGuest;

  // Section 2: Legacy Unresolved Recovery
  final bool showLegacySection;
  final LegacyUnresolvedSummary? legacySummary;
  final bool hasLegacySyncConflict;
  final bool isLegacyBusy;
  final VoidCallback? onReviewLegacy;
  final VoidCallback? onClaimLegacy;
  final VoidCallback? onDiscardLegacy;
  final VoidCallback? onPostponeLegacy;

  const LocalDataAttentionCard({
    super.key,
    required this.currentAccountEmail,
    required this.currentUserId,
    this.showGuestSection = false,
    this.guestSummary,
    this.guestCheckpoint,
    this.isGuestBusy = false,
    this.stalledOperations = const [],
    this.onReviewAndMigrateGuest,
    this.onPostponeGuest,
    this.onResolveCrossAccountGuest,
    this.showLegacySection = false,
    this.legacySummary,
    this.hasLegacySyncConflict = false,
    this.isLegacyBusy = false,
    this.onReviewLegacy,
    this.onClaimLegacy,
    this.onDiscardLegacy,
    this.onPostponeLegacy,
  });

  @override
  Widget build(BuildContext context) {
    if (!showGuestSection && !showLegacySection) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.darkCard : const Color(0xFFFDF8EC);
    final borderColor = isDark
        ? AppColors.warningDark.withValues(alpha: 0.4)
        : const Color(0xFFE7D39F);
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
            children: [
              Icon(Icons.folder_shared_rounded, size: 22, color: warnColor),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Local data needs attention",
                      style: AppTextTheme.bodyLargeFor(context).copyWith(
                        fontWeight: FontWeight.bold,
                        fontSize: 15.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "Local records stored on this device remain isolated until you decide.",
                      style: AppTextTheme.bodySmallFor(context).copyWith(
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (showGuestSection && guestSummary != null) ...[
            const SizedBox(height: 12),
            _buildGuestSection(context, isDark, accent, warnColor),
          ],
          if (showGuestSection && showLegacySection) ...[
            const SizedBox(height: 12),
            Divider(color: borderColor.withValues(alpha: 0.8), height: 1),
            const SizedBox(height: 12),
          ],
          if (!showGuestSection && showLegacySection)
            const SizedBox(height: 12),
          if (showLegacySection && legacySummary != null)
            _buildLegacySection(context, isDark, accent),
        ],
      ),
    );
  }

  Widget _buildGuestSection(
    BuildContext context,
    bool isDark,
    Color accent,
    Color warnColor,
  ) {
    final summary = guestSummary!;
    final cp = guestCheckpoint;
    final bool isCrossAccount =
        cp != null && cp.isCrossAccountConflictFor(currentUserId);
    final bool hasConflicts =
        cp?.state == MigrationStateValue.partialConflicts;
    final bool hasAnomalies = cp?.manifest?.entries.values
            .any((e) => e.submissionState == SubmissionState.missingOrAnomaly) ??
        false;
    final bool isResumableForMe = cp != null &&
        cp.isBoundToUser(currentUserId) &&
        cp.isPending &&
        !isCrossAccount;

    final String titleText;
    final String bodyText;
    if (isCrossAccount) {
      titleText = "Interrupted Migration for Another Account";
      bodyText =
          "A previous migration to ${cp.targetEmail ?? 'another account'} did not complete. Your local guest records were NOT uploaded to $currentAccountEmail.";
    } else if (hasAnomalies) {
      titleText = "Guest Migration Needs Review";
      bodyText =
          "Some tracked local guest records could not be reconciled automatically after an interruption.";
    } else if (hasConflicts) {
      titleText = "Guest Migration Conflicts Need Review";
      bodyText =
          "Some local guest records conflict with existing records on $currentAccountEmail and remain safely stored locally.";
    } else if (isResumableForMe) {
      titleText = "Resume Guest Data Migration";
      bodyText =
          "An earlier migration to $currentAccountEmail was interrupted. Resume safely to verify and complete without duplicates.";
    } else {
      titleText = "Guest Mode Data Ready to Back Up";
      bodyText =
          "You created local records in Guest Mode. Review and migrate them to $currentAccountEmail, or postpone to keep them offline on this device.";
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          titleText,
          style: AppTextTheme.bodyLargeFor(context).copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          bodyText,
          style: AppTextTheme.bodySmallFor(context).copyWith(
            fontSize: 12.5,
            height: 1.35,
          ),
        ),
        if (stalledOperations.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            "Waiting on background operation: ${stalledOperations.first.operationType} (${stalledOperations.first.stage}).",
            style: AppTextTheme.bodySmallFor(context).copyWith(
              color: warnColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _CountChip(label: "${summary.booksCount} guest books"),
            _CountChip(label: "${summary.categoriesCount} guest categories"),
            _CountChip(label: "${summary.expensesCount} guest expenses"),
            _CountChip(label: "${summary.investmentsCount} guest investments"),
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
                    color: accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 10),
        if (isCrossAccount) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ElevatedButton(
                onPressed: isGuestBusy ? null : onPostponeGuest,
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.appButtonBg,
                  foregroundColor: context.appOnPrimary,
                  minimumSize: const Size(48, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: AppRadius.small,
                  ),
                ),
                child: Text(
                  "Keep Pending for ${cp.targetEmail ?? 'Previous Account'}",
                ),
              ),
              OutlinedButton(
                onPressed: isGuestBusy ? null : onResolveCrossAccountGuest,
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.appExpense,
                  side: BorderSide(color: context.appExpense),
                  minimumSize: const Size(48, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: AppRadius.small,
                  ),
                ),
                child: const Text("Migrate as Fresh Copy"),
              ),
            ],
          ),
        ] else ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ElevatedButton(
                onPressed: isGuestBusy ? null : onReviewAndMigrateGuest,
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.appButtonBg,
                  foregroundColor: context.appOnPrimary,
                  minimumSize: const Size(48, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: AppRadius.small,
                  ),
                ),
                child: Text(
                  hasConflicts || hasAnomalies
                      ? "Resolve Conflicts"
                      : (isResumableForMe ? "Resume Migration" : "Review & Migrate"),
                ),
              ),
              TextButton(
                onPressed: isGuestBusy ? null : onPostponeGuest,
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 44),
                ),
                child: const Text("Not now"),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildLegacySection(
    BuildContext context,
    bool isDark,
    Color accent,
  ) {
    final summary = legacySummary!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          "Previous Local Records Need Review",
          style: AppTextTheme.bodyLargeFor(context).copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          hasLegacySyncConflict
              ? "Some older local records could not be linked automatically and conflict with synced server IDs. They remain safely stored on this device until you decide."
              : "Some previously stored local records could not be associated automatically with an account. They remain preserved locally for your review.",
          style: AppTextTheme.bodySmallFor(context).copyWith(
            fontSize: 12.5,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 8),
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
                    color: accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            OutlinedButton(
              onPressed: isLegacyBusy ? null : onReviewLegacy,
              style: OutlinedButton.styleFrom(
                foregroundColor: accent,
                side: BorderSide(color: accent),
                minimumSize: const Size(48, 44),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: AppRadius.small,
                ),
              ),
              child: const Text("Review"),
            ),
            ElevatedButton(
              onPressed: isLegacyBusy ? null : onClaimLegacy,
              style: ElevatedButton.styleFrom(
                backgroundColor: context.appButtonBg,
                foregroundColor: context.appOnPrimary,
                minimumSize: const Size(48, 44),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: AppRadius.small,
                ),
              ),
              child: const Text("Claim"),
            ),
            TextButton(
              onPressed: isLegacyBusy ? null : onDiscardLegacy,
              style: TextButton.styleFrom(
                foregroundColor: context.appExpense,
                minimumSize: const Size(48, 44),
              ),
              child: const Text("Discard"),
            ),
            TextButton(
              onPressed: isLegacyBusy ? null : onPostponeLegacy,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 44),
              ),
              child: const Text("Postpone"),
            ),
          ],
        ),
      ],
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
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: AppTextTheme.bodySmallFor(context).copyWith(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
