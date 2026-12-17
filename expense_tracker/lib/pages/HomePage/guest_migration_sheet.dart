import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_spacing.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/guest_migration_models.dart';
import 'package:expense_tracker/services/money_utils.dart';
import 'package:flutter/material.dart';

class GuestMigrationFlow {
  GuestMigrationFlow._();

  static Future<void> showMigrationPreviewSheet({
    required BuildContext context,
    required String accountEmail,
    required MigrationCheckpoint? checkpoint,
    required VoidCallback onPostpone,
    required Future<void> Function() onMigrateConfirmed,
    required Future<void> Function() onDiscardAllConfirmed,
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
            return FutureBuilder<GuestMigrationPreview>(
              future: DatabaseHelper.instance.getGuestMigrationPreview(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Padding(
                    padding: AppSpacing.p24,
                    child: Text(
                      "Unable to load guest records. Please try again.",
                      style: TextStyle(color: context.appExpense),
                    ),
                  );
                }

                final preview = snapshot.data;
                if (preview == null) return const SizedBox.shrink();
                final s = preview.summary;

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
                        "Migrate Local Guest Data",
                        style: AppTextTheme.titleLargeFor(context),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        "Migrate your locally stored Guest Mode records to $accountEmail. Existing cloud records in your account will be preserved.",
                        style: AppTextTheme.bodySmallFor(context),
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: ListView(
                          controller: scrollController,
                          children: [
                            _PreviewSummaryBox(summary: s),
                            if (preview.books.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              _SectionHeader("Books (${preview.books.length})"),
                              for (final b in preview.books)
                                _ItemTile(
                                  icon: Icons.menu_book_rounded,
                                  title: b['name']?.toString() ?? 'Untitled Book',
                                  subtitle: (b['archived'] == 1)
                                      ? "Archived"
                                      : (b['subtitle']?.toString() ?? ''),
                                ),
                            ],
                            if (preview.categories.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              _SectionHeader(
                                  "Categories (${preview.categories.length})"),
                              for (final c in preview.categories)
                                _ItemTile(
                                  icon: Icons.category_outlined,
                                  title: c['name']?.toString() ?? 'Category',
                                  subtitle: (c['is_default'] == 1)
                                      ? "Default category"
                                      : "Custom category",
                                ),
                            ],
                            if (preview.expenses.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              _SectionHeader(
                                  "Expenses & Income (${preview.expenses.length})"),
                              for (final e in preview.expenses)
                                _ItemTile(
                                  icon: (e['credit'] == true || e['credit'] == 1)
                                      ? Icons.arrow_downward_rounded
                                      : Icons.arrow_upward_rounded,
                                  iconColor:
                                      (e['credit'] == true || e['credit'] == 1)
                                          ? context.appIncome
                                          : context.appExpense,
                                  title: e['description']?.toString().isNotEmpty ==
                                          true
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
                              _SectionHeader(
                                  "Investments (${preview.investments.length})"),
                              for (final inv in preview.investments)
                                _ItemTile(
                                  icon: Icons.trending_up_rounded,
                                  title: inv['description']?.toString() ??
                                      'Investment',
                                  subtitle: "Investment asset",
                                  trailing: CurrencyService.format(
                                    MoneyUtils.fromMinorUnits(
                                      MoneyUtils.rowMinorUnits(inv),
                                    ),
                                  ),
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
                              onPressed: s.hasMigratableData
                                  ? () async {
                                      Navigator.of(sheetCtx).pop();
                                      await onMigrateConfirmed();
                                    }
                                  : null,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: context.appButtonBg,
                                foregroundColor: context.appOnPrimary,
                                shape: RoundedRectangleBorder(
                                  borderRadius: AppRadius.medium,
                                ),
                              ),
                              child: const Text("Migrate Now"),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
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
                              child: const Text("Not now"),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextButton(
                              onPressed: s.hasMigratableData
                                  ? () async {
                                      Navigator.of(sheetCtx).pop();
                                      await showDiscardAllGuestConfirmationDialog(
                                        context: context,
                                        summary: s,
                                        onConfirm: onDiscardAllConfirmed,
                                      );
                                    }
                                  : null,
                              style: TextButton.styleFrom(
                                foregroundColor: context.appExpense,
                              ),
                              child: const Text("Discard Local Guest Data"),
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

  static Future<void> showDiscardAllGuestConfirmationDialog({
    required BuildContext context,
    required GuestMigrationSummary summary,
    required Future<void> Function() onConfirm,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Discard Local Guest Data?"),
        content: Text(
          "This will permanently delete ${summary.booksCount} local guest books, "
          "${summary.expensesCount} transactions, and ${summary.investmentsCount} investments "
          "from this device.\n\n"
          "This removes only the local guest copy on this device. Any existing or previously uploaded record in your cloud account will NOT be deleted.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: ctx.appExpense,
              foregroundColor: ctx.appOnPrimary,
            ),
            child: const Text("Discard Local Copy"),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await onConfirm();
    }
  }

  static Future<void> showCrossAccountAbandonDialog({
    required BuildContext context,
    required String previousAccountLabel,
    required String currentAccountEmail,
    required Future<void> Function() onAbandonAndMigrateConfirmed,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Pending Migration for Another Account"),
        content: Text(
          "An interrupted migration into $previousAccountLabel is still pending. "
          "If records already reached $previousAccountLabel's cloud backup, they will remain in $previousAccountLabel.\n\n"
          "Proceeding will generate fresh local IDs and migrate your current device guest records into $currentAccountEmail as separate entries.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text("Keep Pending"),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: ctx.appExpense,
              foregroundColor: ctx.appOnPrimary,
            ),
            child: const Text("Create Fresh Copies & Migrate"),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await onAbandonAndMigrateConfirmed();
    }
  }

  static Future<void> showConflictResolutionSheet({
    required BuildContext context,
    required int userId,
    required String accountEmail,
    required MigrationManifest manifest,
    required Future<void> Function() onRetryMigration,
    required Future<void> Function(ConflictTargetRef target) onKeepBoth,
    required Future<void> Function(ConflictTargetRef target) onMoveCategoryToOther,
    required Future<void> Function(ConflictTargetRef target) onDiscardEntity,
    required Future<void> Function() onAcknowledgeAnomalies,
  }) async {
    final preview = await DatabaseHelper.instance.getGuestMigrationPreview();
    if (!context.mounted) return;

    final conflicts = manifest.entries.values
        .where((e) => e.submissionState == SubmissionState.conflicted)
        .toList();
    final anomalies = manifest.entries.values
        .where((e) => e.submissionState == SubmissionState.missingOrAnomaly)
        .toList();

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
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.72,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Resolve Migration Conflicts",
                  style: AppTextTheme.titleLargeFor(context),
                ),
                const SizedBox(height: 6),
                Text(
                  "Existing cloud records on $accountEmail were never overwritten. Choose how to handle each local guest item below.",
                  style: AppTextTheme.bodySmallFor(context),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: ListView(
                    children: [
                      for (final c in conflicts) ...[
                        _ConflictCard(
                          entry: c,
                          preview: preview,
                          onKeepBoth: () async {
                            Navigator.of(sheetCtx).pop();
                            await onKeepBoth(
                              ConflictTargetRef(
                                entityType: c.entityType,
                                localId: c.localId,
                                clientId: c.currentClientId,
                              ),
                            );
                          },
                          onMoveToOther: c.entityType ==
                                  MigrationEntityType.category
                              ? () async {
                                  Navigator.of(sheetCtx).pop();
                                  await onMoveCategoryToOther(
                                    ConflictTargetRef(
                                      entityType: c.entityType,
                                      localId: c.localId,
                                      clientId: c.currentClientId,
                                    ),
                                  );
                                }
                              : null,
                          onDiscard: () async {
                            Navigator.of(sheetCtx).pop();
                            await onDiscardEntity(
                              ConflictTargetRef(
                                entityType: c.entityType,
                                localId: c.localId,
                                clientId: c.currentClientId,
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (anomalies.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _SectionHeader(
                            "Missing / Unverified Records (${anomalies.length})"),
                        for (final a in anomalies)
                          _ItemTile(
                            icon: Icons.warning_amber_rounded,
                            iconColor: context.appWarning,
                            title:
                                "${a.entityType.wireName} (${a.expectedName ?? a.currentClientId})",
                            subtitle: a.conflictReason ??
                                'Tracked local record missing or mismatched.',
                          ),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: () async {
                            Navigator.of(sheetCtx).pop();
                            await onAcknowledgeAnomalies();
                          },
                          child: const Text("Acknowledge & Clear Missing Entries"),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () async {
                      Navigator.of(sheetCtx).pop();
                      await onRetryMigration();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: context.appButtonBg,
                      foregroundColor: context.appOnPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: AppRadius.medium,
                      ),
                    ),
                    child: const Text("Retry Migration"),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static Future<void> showStalledOperationsDialog(
    BuildContext context,
    List<ActiveOperationSnapshot> ops,
  ) async {
    final now = DateTime.now().toUtc();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Background Sync Still Finishing"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "To protect local database integrity, migration cannot start while background writes remain active:",
            ),
            const SizedBox(height: 8),
            for (final op in ops)
              Text(
                "• ${op.operationType} (${op.stage}, ${op.elapsedSince(now).inSeconds}s)",
                style: const TextStyle(fontSize: 12.5),
              ),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text("OK"),
          ),
        ],
      ),
    );
  }
}

class _ConflictCard extends StatelessWidget {
  final MigrationManifestEntry entry;
  final GuestMigrationPreview preview;
  final Future<void> Function() onKeepBoth;
  final Future<void> Function()? onMoveToOther;
  final Future<void> Function() onDiscard;

  const _ConflictCard({
    required this.entry,
    required this.preview,
    required this.onKeepBoth,
    this.onMoveToOther,
    required this.onDiscard,
  });

  @override
  Widget build(BuildContext context) {
    final int childExpenseCount = entry.entityType == MigrationEntityType.book
        ? preview.expenses.where((e) => e['book_id'] == entry.localId).length
        : (entry.entityType == MigrationEntityType.category
            ? preview.expenses
                .where((e) => e['category_id'] == entry.localId)
                .length
            : 0);

    return Container(
      padding: AppSpacing.p12,
      decoration: BoxDecoration(
        borderRadius: AppRadius.medium,
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "${entry.entityType.wireName}: ${entry.expectedName ?? entry.currentClientId}",
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
          ),
          const SizedBox(height: 4),
          Text(
            entry.conflictReason ?? "Conflicts with an existing server record.",
            style: AppTextTheme.bodySmallFor(context),
          ),
          if (childExpenseCount > 0) ...[
            const SizedBox(height: 4),
            Text(
              "Includes $childExpenseCount dependent guest expenses.",
              style: AppTextTheme.bodySmallFor(context)
                  .copyWith(fontWeight: FontWeight.w600),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ElevatedButton(
                onPressed: onKeepBoth,
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.appButtonBg,
                  foregroundColor: context.appOnPrimary,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                child: const Text("Keep Both"),
              ),
              if (onMoveToOther != null)
                OutlinedButton(
                  onPressed: onMoveToOther,
                  child: const Text("Move Expenses to Other"),
                ),
              TextButton(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (dCtx) => AlertDialog(
                      title: const Text("Discard Local Guest Copy?"),
                      content: Text(
                        childExpenseCount > 0 &&
                                entry.entityType == MigrationEntityType.book
                            ? "Discarding this local guest book will also permanently remove its $childExpenseCount local guest expenses from this device.\n\n"
                                "This removes only the local guest copy on this device. Any existing or previously uploaded record in your cloud account will NOT be deleted."
                            : "This removes only the local guest copy on this device. Any existing or previously uploaded record in your cloud account will NOT be deleted.",
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(dCtx).pop(false),
                          child: const Text("Cancel"),
                        ),
                        ElevatedButton(
                          onPressed: () => Navigator.of(dCtx).pop(true),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: dCtx.appExpense,
                            foregroundColor: dCtx.appOnPrimary,
                          ),
                          child: const Text("Discard Local Copy"),
                        ),
                      ],
                    ),
                  );
                  if (ok == true) {
                    await onDiscard();
                  }
                },
                style: TextButton.styleFrom(foregroundColor: context.appExpense),
                child: const Text("Discard Local Copy"),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PreviewSummaryBox extends StatelessWidget {
  final GuestMigrationSummary summary;
  const _PreviewSummaryBox({required this.summary});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: AppSpacing.p12,
      decoration: BoxDecoration(
        borderRadius: AppRadius.medium,
        color: context.appPrimary.withValues(alpha: 0.08),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "${summary.booksCount} books · ${summary.categoriesCount} categories · ${summary.expensesCount} expenses · ${summary.investmentsCount} investments",
            style: AppTextTheme.bodyMediumFor(context)
                .copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            "Income: ${CurrencyService.format(summary.totalIncome)}   |   Expenses: ${CurrencyService.format(summary.totalExpenses)}",
            style: AppTextTheme.bodySmallFor(context),
          ),
          const SizedBox(height: 2),
          Text(
            "Net Balance: ${CurrencyService.format(summary.netBalance)}   |   Investments: ${CurrencyService.format(summary.totalInvestments)}",
            style: AppTextTheme.bodySmallFor(context)
                .copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String text;
  const _SectionHeader(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: AppTextTheme.bodyMediumFor(context)
            .copyWith(fontWeight: FontWeight.bold),
      ),
    );
  }
}

class _ItemTile extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String subtitle;
  final String? trailing;

  const _ItemTile({
    required this.icon,
    this.iconColor,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, size: 20, color: iconColor),
      title: Text(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
      subtitle: subtitle.isNotEmpty
          ? Text(subtitle, style: const TextStyle(fontSize: 12))
          : null,
      trailing: trailing != null
          ? Text(trailing!, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5))
          : null,
    );
  }
}
