import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_spacing.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/money_utils.dart';
import 'package:flutter/material.dart';

class LegacyRecoveryFlow {
  LegacyRecoveryFlow._();

  static Future<void> showReviewSheet({
    required BuildContext context,
    required LegacyUnresolvedSummary summary,
    required String accountEmail,
    required bool hasSyncConflict,
    required VoidCallback onPostpone,
    required Future<void> Function() onClaimConfirmed,
    required Future<void> Function() onDiscardConfirmed,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? AppColors.darkSurface
          : AppColors.lightBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.92,
          builder: (_, scrollController) {
            return FutureBuilder<LegacyUnresolvedPreview>(
              future: DatabaseHelper.instance.getLegacyUnresolvedPreview(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Padding(
                    padding: AppSpacing.p24,
                    child: Text(
                      "Unable to load unresolved records. Please try again.",
                      style: TextStyle(color: context.appExpense),
                    ),
                  );
                }

                final preview = snapshot.data;
                if (preview == null) {
                  return const SizedBox.shrink();
                }

                return SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.textMuted.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        "Review Unresolved Local Records",
                        style: AppTextTheme.titleLargeFor(context),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        hasSyncConflict
                            ? "Active account: $accountEmail. Some records below also share server IDs encountered during sync."
                            : "Active account: $accountEmail. Inspect these local records before deciding to claim or discard them.",
                        style: AppTextTheme.bodySmallFor(context),
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: ListView(
                          controller: scrollController,
                          children: [
                            _SummaryBox(summary: preview.summary),
                            if (preview.books.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              _SectionTitle("Books (${preview.books.length})"),
                              for (final b in preview.books)
                                _DetailTile(
                                  icon: Icons.menu_book_rounded,
                                  title: b['name']?.toString() ?? 'Untitled Book',
                                  subtitle: (b['archived'] == 1)
                                      ? "Archived${(b['subtitle']?.toString().isNotEmpty ?? false) ? ' · ${b['subtitle']}' : ''}"
                                      : (b['subtitle']?.toString() ?? ''),
                                ),
                            ],
                            if (preview.categories.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              _SectionTitle("Categories (${preview.categories.length})"),
                              for (final c in preview.categories)
                                _DetailTile(
                                  icon: Icons.category_outlined,
                                  title: c['name']?.toString() ?? 'Category',
                                  subtitle: (c['is_default'] == 1)
                                      ? "Default category"
                                      : "Custom category",
                                ),
                            ],
                            if (preview.expenses.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              _SectionTitle("Expenses & Income (${preview.expenses.length})"),
                              for (final e in preview.expenses)
                                _DetailTile(
                                  icon: (e['credit'] == true || e['credit'] == 1)
                                      ? Icons.arrow_downward_rounded
                                      : Icons.arrow_upward_rounded,
                                  iconColor: (e['credit'] == true || e['credit'] == 1)
                                      ? context.appIncome
                                      : context.appExpense,
                                  title: e['description']?.toString().isNotEmpty == true
                                      ? e['description'].toString()
                                      : 'Transaction',
                                  subtitle:
                                      "${e['book_name'] ?? 'Book'} · ${e['category']?['name'] ?? 'Uncategorized'}",
                                  trailing: CurrencyService.format(
                                    MoneyUtils.fromMinorUnits(
                                      MoneyUtils.rowMinorUnits(e),
                                    ),
                                  ),
                                ),
                            ],
                            if (preview.investments.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              _SectionTitle("Investments (${preview.investments.length})"),
                              for (final inv in preview.investments)
                                _DetailTile(
                                  icon: Icons.trending_up_rounded,
                                  title: inv['description']?.toString() ?? 'Investment',
                                  subtitle: "Investment asset",
                                  trailing: CurrencyService.format(
                                    MoneyUtils.fromMinorUnits(
                                      MoneyUtils.rowMinorUnits(inv),
                                    ),
                                  ),
                                ),
                            ],
                            if (preview.pendingDeletes.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              _SectionTitle(
                                  "Pending Sync Operations (${preview.pendingDeletes.length})"),
                              for (final p in preview.pendingDeletes)
                                _DetailTile(
                                  icon: Icons.sync_problem_rounded,
                                  title: "${p['action']} · ${p['table_name']}",
                                  subtitle: "Server ID: ${p['server_id'] ?? 'N/A'}",
                                ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton(
                              onPressed: () async {
                                Navigator.of(sheetCtx).pop();
                                await showClaimConfirmationDialog(
                                  context: context,
                                  summary: preview.summary,
                                  accountEmail: accountEmail,
                                  onConfirm: onClaimConfirmed,
                                );
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: context.appButtonBg,
                                foregroundColor: context.appOnPrimary,
                                shape: RoundedRectangleBorder(
                                  borderRadius: AppRadius.medium,
                                ),
                              ),
                              child: const Text("Claim for this account"),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () async {
                                Navigator.of(sheetCtx).pop();
                                await showDiscardConfirmationDialog(
                                  context: context,
                                  summary: preview.summary,
                                  onConfirm: onDiscardConfirmed,
                                );
                              },
                              style: OutlinedButton.styleFrom(
                                foregroundColor: context.appExpense,
                                side: BorderSide(color: context.appExpense),
                                shape: RoundedRectangleBorder(
                                  borderRadius: AppRadius.medium,
                                ),
                              ),
                              child: const Text("Discard"),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () {
                                Navigator.of(sheetCtx).pop();
                                onPostpone();
                              },
                              style: OutlinedButton.styleFrom(
                                shape: RoundedRectangleBorder(
                                  borderRadius: AppRadius.medium,
                                ),
                              ),
                              child: const Text("Postpone"),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  static Future<void> showClaimConfirmationDialog({
    required BuildContext context,
    required LegacyUnresolvedSummary summary,
    required String accountEmail,
    required Future<void> Function() onConfirm,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
        title: const Text("Claim Records to Account?"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Receiving account: $accountEmail",
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              "These local records will become part of this authenticated account and may be synchronized to the cloud.",
            ),
            const SizedBox(height: 12),
            _SummaryBox(summary: summary),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: dialogCtx.appButtonBg,
              foregroundColor: dialogCtx.appOnPrimary,
            ),
            child: const Text("Confirm Claim"),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await onConfirm();
    }
  }

  static Future<void> showDiscardConfirmationDialog({
    required BuildContext context,
    required LegacyUnresolvedSummary summary,
    required Future<void> Function() onConfirm,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
        title: const Text("Discard Unresolved Records?"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "These unresolved local records will be permanently deleted from this device. Records already belonging to your active account or guest mode will not be affected.",
            ),
            const SizedBox(height: 12),
            _SummaryBox(summary: summary),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: dialogCtx.appExpense,
              foregroundColor: dialogCtx.appOnPrimary,
            ),
            child: const Text("Discard Permanently"),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await onConfirm();
    }
  }

  static Future<void> showClaimConflictDialog(
    BuildContext context,
    LegacyClaimConflictException error,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
        title: const Text("Unable to Claim Automatically"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "Claiming was safely rolled back so no existing account or unresolved local records were overwritten or lost.",
            ),
            const SizedBox(height: 10),
            Text(
              error.reason,
              style: AppTextTheme.bodySmallFor(context),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text("OK"),
          ),
        ],
      ),
    );
  }
}

class _SummaryBox extends StatelessWidget {
  final LegacyUnresolvedSummary summary;

  const _SummaryBox({required this.summary});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: AppSpacing.p12,
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkBackground : AppColors.lightSurface,
        borderRadius: AppRadius.medium,
        border: Border.all(
          color: isDark ? AppColors.borderDark : AppColors.borderLight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "${summary.booksCount} books · ${summary.categoriesCount} categories · ${summary.expensesCount} expenses · ${summary.investmentsCount} investments",
            style: AppTextTheme.bodySmallFor(context).copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            "Income: ${CurrencyService.format(summary.totalIncome)} · Expenses: ${CurrencyService.format(summary.totalExpenses)}",
            style: AppTextTheme.bodySmallFor(context),
          ),
          Text(
            "Net balance: ${CurrencyService.format(summary.netBalance)} · Investments: ${CurrencyService.format(summary.totalInvestments)}",
            style: AppTextTheme.bodySmallFor(context),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;
  const _SectionTitle(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        title,
        style: AppTextTheme.bodyLargeFor(context).copyWith(
          fontWeight: FontWeight.bold,
          fontSize: 14,
        ),
      ),
    );
  }
}

class _DetailTile extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String subtitle;
  final String? trailing;

  const _DetailTile({
    required this.icon,
    this.iconColor,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkBackground : AppColors.lightSurface,
        borderRadius: AppRadius.medium,
        border: Border.all(
          color: isDark ? AppColors.borderDark : AppColors.borderLight,
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: iconColor ?? context.appPrimary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTextTheme.bodyMediumFor(context).copyWith(
                    fontWeight: FontWeight.w600,
                    color: isDark ? AppColors.textPrimaryDark : AppColors.textPrimary,
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Text(subtitle, style: AppTextTheme.bodySmallFor(context)),
              ],
            ),
          ),
          if (trailing != null)
            Text(
              trailing!,
              style: AppTextTheme.bodyMediumFor(context).copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
        ],
      ),
    );
  }
}
