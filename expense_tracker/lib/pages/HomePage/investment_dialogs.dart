import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_dimensions.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_spacing.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/custom_widgets/origin_aware_dialog.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

const List<String> investmentCategories = [
  'Mutual fund',
  'Stocks',
  'Crypto',
  'Gold',
  'Silver',
  'Real estate',
  'Fixed Income',
  'Other',
];

class InvestmentCategoryHelper {
  /// Extracts the clean display name if a category tag was appended in parentheses
  static String extractDisplayName(String rawName) {
    final trimmed = rawName.trim();
    final match = RegExp(r'^(.*?)\s*\((.*?)\)$').firstMatch(trimmed);
    if (match != null) {
      final prefix = match.group(1)?.trim();
      if (prefix != null && prefix.isNotEmpty) {
        return prefix;
      }
    }
    return trimmed;
  }

  /// Maps any investment name to a clean, proper category for grouping and donut chart.
  static String resolveCategory(String rawName) {
    final clean = rawName.trim();
    if (clean.isEmpty) return 'Other';
    final lower = clean.toLowerCase();

    // Check if category tag was embedded in parentheses, e.g. "Tata Motors (Stocks)" or "Gold Bar (Other)"
    final match = RegExp(r'\((.*?)\)$').firstMatch(clean);
    if (match != null) {
      final inside = match.group(1)?.trim().toLowerCase() ?? '';
      if (inside == 'other') {
        // When 'Other' was explicitly selected, the category is taken same as the name!
        return _capitalizeWords(extractDisplayName(clean));
      }
      if (inside.contains('crypto') || inside.contains('btc')) return 'Crypto';
      if (inside.contains('gold')) return 'Gold';
      if (inside.contains('silver')) return 'Silver';
      if (inside.contains('real estate') || inside.contains('property')) return 'Real Estate';
      if (inside.contains('fixed') || inside.contains('fd') || inside.contains('bond')) return 'Fixed Income';
      if (inside.contains('mutual') || inside.contains('sip') || inside.contains('fund')) return 'Mutual funds';
      if (inside.contains('stock') || inside.contains('equity') || inside.contains('share')) return 'Stocks';
    }

    // 1. Crypto
    if (lower.contains('crypto') ||
        lower.contains('btc') ||
        lower.contains('bitcoin') ||
        lower.contains('eth') ||
        lower.contains('ethereum') ||
        lower.contains('solana') ||
        lower.contains('usdt') ||
        lower.contains('doge')) {
      return 'Crypto';
    }

    // 2. Gold
    if (lower.contains('gold') ||
        lower.contains('sovereign') ||
        lower.contains('sgb')) {
      return 'Gold';
    }

    // 3. Silver
    if (lower.contains('silver')) {
      return 'Silver';
    }

    // 4. Real Estate
    if (lower.contains('real estate') ||
        lower.contains('property') ||
        lower.contains('land') ||
        lower.contains('reit')) {
      return 'Real Estate';
    }

    // 5. Fixed Income / Deposits
    if (lower.contains('fixed deposit') ||
        lower == 'fd' ||
        lower.contains(' fd') ||
        lower.contains('bond') ||
        lower.contains('bonds') ||
        lower.contains('ppf') ||
        lower.contains('epf') ||
        lower.contains('treasury')) {
      return 'Fixed Income';
    }

    // 6. Mutual Funds / ETFs
    if (lower.contains('mutual fund') ||
        lower.contains('index fund') ||
        lower.contains('flexi-cap') ||
        lower.contains('large cap') ||
        lower.contains('mid cap') ||
        lower.contains('small cap') ||
        lower.contains('sip') ||
        lower.contains('etf') ||
        lower.contains('elss') ||
        lower.contains('fund')) {
      return 'Mutual funds';
    }

    // 7. Stocks / Equities
    if (lower.contains('stock') ||
        lower.contains('stocks') ||
        lower.contains('share') ||
        lower.contains('shares') ||
        lower.contains('equity') ||
        lower.contains('equities') ||
        lower.contains('blue-chip') ||
        lower.contains('nifty') ||
        lower.contains('sensex')) {
      return 'Stocks';
    }

    // 8. If the name is any custom name (e.g. "Iffnvesnnv", "Startup", etc.):
    // Use the clean display name itself as the category!
    return _capitalizeWords(extractDisplayName(clean));
  }

  /// Label used in item subtitle (e.g. "Mutual fund", "Stock", "Crypto", "Gold", "Silver", "Iffnvesnnv")
  static String resolveSubtitleType(String rawName) {
    final cat = resolveCategory(rawName);
    if (cat == 'Mutual funds') return 'Mutual fund';
    if (cat == 'Stocks') return 'Stock';
    return cat;
  }

  static String _capitalizeWords(String str) {
    if (str.isEmpty) return str;
    return str.split(' ').map((word) {
      if (word.isEmpty) return '';
      return word[0].toUpperCase() + word.substring(1);
    }).join(' ');
  }
}

class InvestmentDialogs {
  static void showAddInvestmentDialog({
    required BuildContext context,
    required TextEditingController descriptionController,
    required TextEditingController amountController,
    required Future<void> Function(String description, double amount) onAdd,
  }) {
    descriptionController.clear();
    amountController.clear();
    String selectedCategory = 'Mutual fund';
    String? descriptionError;
    String? amountError;

    showOriginDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, dialogSetState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
            title: Row(
              children: [
                Icon(
                  Icons.add_chart_rounded,
                  color: context.appPrimary,
                  size: AppDimensions.icon24,
                ),
                const SizedBox(width: AppSpacing.small),
                Text("Add Investment", style: AppTextTheme.titleLargeFor(context)),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: descriptionController,
                    style: AppTextTheme.bodyLargeFor(context),
                    decoration: InputDecoration(
                      labelText: 'Investment Name',
                      errorText: descriptionError,
                      prefixIcon: const Icon(
                        Icons.description_outlined,
                        size: AppDimensions.icon20,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.medium),
                  DropdownButtonFormField<String>(
                    initialValue: selectedCategory,
                    style: AppTextTheme.bodyLargeFor(context),
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      prefixIcon: Icon(
                        Icons.category_outlined,
                        size: AppDimensions.icon20,
                      ),
                    ),
                    items: investmentCategories.map((cat) {
                      return DropdownMenuItem<String>(
                        value: cat,
                        child: Text(cat),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        dialogSetState(() {
                          selectedCategory = val;
                          final currentName = descriptionController.text.trim();
                          if (currentName.isEmpty || investmentCategories.contains(currentName)) {
                            if (val != 'Other') {
                              descriptionController.text = val;
                            } else {
                              descriptionController.clear();
                            }
                          }
                        });
                      }
                    },
                  ),
                  const SizedBox(height: AppSpacing.medium),
                  TextField(
                    controller: amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: AppTextTheme.bodyLargeFor(context),
                    decoration: InputDecoration(
                      labelText: 'Invested Amount (${CurrencyService.symbol})',
                      errorText: amountError,
                      prefixIcon: const Icon(
                        Icons.payments_outlined,
                        size: AppDimensions.icon20,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(
                  "Cancel",
                  style: AppTextTheme.bodyMediumFor(context).copyWith(
                    color: context.appTextSecondary,
                  ),
                ),
              ),
              ElevatedButton(
                onPressed: () async {
                  dialogSetState(() {
                    descriptionError = null;
                    amountError = null;
                  });

                  final description = descriptionController.text.trim();
                  final amountText = amountController.text.trim();
                  final amount = double.tryParse(amountText);

                  bool isValid = true;
                  if (description.isEmpty) {
                    dialogSetState(() {
                      descriptionError = "Investment name must not be empty";
                    });
                    isValid = false;
                  }
                  if (amountText.isEmpty) {
                    dialogSetState(() {
                      amountError = "Amount must not be empty";
                    });
                    isValid = false;
                  } else if (amount == null || amount <= 0) {
                    dialogSetState(() {
                      amountError = "Enter a valid amount";
                    });
                    isValid = false;
                  }

                  if (!isValid) return;

                  Navigator.pop(dialogContext);

                  // If 'Other' is selected, category is taken same as name.
                  // Save as '$description (Other)' so category is always preserved as the name itself!
                  String finalDescription = description;
                  if (selectedCategory == 'Other') {
                    finalDescription = '$description (Other)';
                  } else {
                    final detectedCat = InvestmentCategoryHelper.resolveCategory(description);
                    if (detectedCat.toLowerCase() != selectedCategory.toLowerCase() &&
                        !(selectedCategory == 'Mutual fund' && detectedCat == 'Mutual funds')) {
                      finalDescription = '$description ($selectedCategory)';
                    }
                  }

                  await onAdd(finalDescription, amount!);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.appButtonBg,
                  foregroundColor: context.appOnPrimary,
                  shape: RoundedRectangleBorder(borderRadius: AppRadius.medium),
                ),
                child: const Text("Add"),
              ),
            ],
          );
        },
      ),
    );
  }

  static void showEditInvestmentDialog({
    required BuildContext context,
    required String id,
    required String currentInvestmentDescription,
    required double currentInvestmentAmount,
    required TextEditingController descriptionController,
    required TextEditingController amountController,
    required Future<void> Function(String id, String description, double amount) onUpdate,
  }) {
    final displayName = InvestmentCategoryHelper.extractDisplayName(currentInvestmentDescription);
    descriptionController.text = displayName;
    amountController.text = currentInvestmentAmount.toString();

    String selectedCategory = 'Mutual fund';
    final tagMatch = RegExp(r'\((.*?)\)$').firstMatch(currentInvestmentDescription.trim());
    if (tagMatch != null && tagMatch.group(1)?.trim().toLowerCase() == 'other') {
      selectedCategory = 'Other';
    } else {
      final resolved = InvestmentCategoryHelper.resolveCategory(currentInvestmentDescription);
      for (final cat in investmentCategories) {
        if (cat.toLowerCase() == resolved.toLowerCase() ||
            (cat == 'Mutual fund' && resolved == 'Mutual funds') ||
            (cat == 'Fixed Income' && resolved == 'Fixed Income')) {
          selectedCategory = cat;
          break;
        }
      }
    }

    String? descriptionError;
    String? amountError;

    showOriginDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, dialogSetState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
            title: Row(
              children: [
                Icon(
                  Icons.edit_note_rounded,
                  color: context.appPrimary,
                  size: AppDimensions.icon24,
                ),
                const SizedBox(width: AppSpacing.small),
                Text("Edit Investment", style: AppTextTheme.titleLargeFor(context)),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: descriptionController,
                    style: AppTextTheme.bodyLargeFor(context),
                    decoration: InputDecoration(
                      labelText: 'Investment Name / Type',
                      errorText: descriptionError,
                      prefixIcon: const Icon(
                        Icons.description_outlined,
                        size: AppDimensions.icon20,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.medium),
                  DropdownButtonFormField<String>(
                    initialValue: selectedCategory,
                    style: AppTextTheme.bodyLargeFor(context),
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      prefixIcon: Icon(
                        Icons.category_outlined,
                        size: AppDimensions.icon20,
                      ),
                    ),
                    items: investmentCategories.map((cat) {
                      return DropdownMenuItem<String>(
                        value: cat,
                        child: Text(cat),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        dialogSetState(() {
                          selectedCategory = val;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: AppSpacing.medium),
                  TextField(
                    controller: amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: AppTextTheme.bodyLargeFor(context),
                    decoration: InputDecoration(
                      labelText: 'Invested Amount (${CurrencyService.symbol})',
                      errorText: amountError,
                      prefixIcon: const Icon(
                        Icons.payments_outlined,
                        size: AppDimensions.icon20,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(
                  "Cancel",
                  style: AppTextTheme.bodyMediumFor(context).copyWith(
                    color: context.appTextSecondary,
                  ),
                ),
              ),
              ElevatedButton(
                onPressed: () async {
                  dialogSetState(() {
                    descriptionError = null;
                    amountError = null;
                  });

                  final description = descriptionController.text.trim();
                  final amountText = amountController.text.trim();
                  final amount = double.tryParse(amountText);

                  bool isValid = true;
                  if (description.isEmpty) {
                    dialogSetState(() {
                      descriptionError = "Investment name must not be empty";
                    });
                    isValid = false;
                  }
                  if (amountText.isEmpty) {
                    dialogSetState(() {
                      amountError = "Amount must not be empty";
                    });
                    isValid = false;
                  } else if (amount == null || amount <= 0) {
                    dialogSetState(() {
                      amountError = "Enter a valid amount";
                    });
                    isValid = false;
                  }

                  if (!isValid) return;

                  Navigator.pop(dialogContext);

                  String finalDescription = description;
                  if (selectedCategory == 'Other') {
                    finalDescription = '$description (Other)';
                  } else {
                    final detectedCat = InvestmentCategoryHelper.resolveCategory(description);
                    if (detectedCat.toLowerCase() != selectedCategory.toLowerCase() &&
                        !(selectedCategory == 'Mutual fund' && detectedCat == 'Mutual funds')) {
                      finalDescription = '$description ($selectedCategory)';
                    }
                  }

                  await onUpdate(id, finalDescription, amount!);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.appButtonBg,
                  foregroundColor: context.appOnPrimary,
                  shape: RoundedRectangleBorder(borderRadius: AppRadius.medium),
                ),
                child: const Text("Save"),
              ),
            ],
          );
        },
      ),
    );
  }

  static void showInvestmentDetailsDialog({
    required BuildContext context,
    required Map<String, dynamic> item,
    required NumberFormat currencyFormat,
    required VoidCallback onEdit,
    required VoidCallback onDelete,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final String rawDescription = item['description']?.toString() ?? '';
    final String displayName = InvestmentCategoryHelper.extractDisplayName(rawDescription);
    final String category = InvestmentCategoryHelper.resolveCategory(rawDescription);
    final double amount = (item['amount'] as num?)?.toDouble() ?? 0.0;

    showOriginDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
        title: Row(
          children: [
            Expanded(
              child: Text(
                displayName,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: isDark ? AppColors.textWhite : AppColors.textPrimary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: AppSpacing.small),
            Container(
              padding: AppSpacing.p12,
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : AppColors.lightBackground,
                borderRadius: AppRadius.medium,
              ),
              child: Column(
                children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            "Category:",
                            style: TextStyle(
                              color: context.appTextSecondary,
                            ),
                          ),
                          Flexible(
                            child: Text(
                              category,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                                color: isDark ? AppColors.textWhite : AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            "Invested Amount:",
                            style: TextStyle(
                              color: context.appTextSecondary,
                            ),
                          ),
                          Text(
                            CurrencyService.format(amount),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: isDark ? AppColors.textWhite : AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              onEdit();
            },
            child: Text(
              "Edit",
              style: TextStyle(
                color: isDark ? AppColors.primaryAccent : AppColors.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(dialogContext);
              final confirmed = await showOriginDialog<bool>(
                context: context,
                builder: (confirmCtx) => AlertDialog(
                  shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
                  title: const Text(
                    "Delete Investment?",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  content: Text(
                    "Are you sure you want to delete '$displayName'?",
                  ),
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
                        backgroundColor: AppColors.expense,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: AppRadius.medium,
                        ),
                      ),
                      child: const Text("Delete"),
                    ),
                  ],
                ),
              );
              if (confirmed == true) {
                onDelete();
              }
            },
            child: Text(
              "Delete",
              style: TextStyle(color: context.appExpense, fontWeight: FontWeight.bold),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(
              "Close",
              style: TextStyle(
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
