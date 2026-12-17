import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_dimensions.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_spacing.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:flutter/material.dart';

class AppEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final String? buttonLabel;
  final VoidCallback? onButtonPressed;
  final Key? buttonKey;

  const AppEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.buttonLabel,
    this.onButtonPressed,
    this.buttonKey,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bool isCompact = MediaQuery.sizeOf(context).height < 700;
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: isCompact ? AppSpacing.p16 : AppSpacing.p24,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: isCompact ? AppSpacing.p16 : AppSpacing.p24,
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.primaryAccent.withValues(alpha: 0.15)
                    : AppColors.primaryTint,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: isCompact ? 48 : AppDimensions.icon72,
                color: isDark ? AppColors.primaryAccent : AppColors.primary,
              ),
            ),
            SizedBox(height: isCompact ? AppSpacing.medium : AppSpacing.xLarge),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppTextTheme.headlineLargeFor(context),
            ),
            const SizedBox(height: AppSpacing.xSmall),
            Text(
              description,
              textAlign: TextAlign.center,
              style: AppTextTheme.bodyMediumFor(context).copyWith(height: 1.4),
            ),
            if (buttonLabel != null && onButtonPressed != null) ...[
              SizedBox(height: isCompact ? AppSpacing.large : AppSpacing.xxLarge),
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: 180,
                  minHeight: AppDimensions.buttonHeight50,
                ),
                child: ElevatedButton.icon(
                  key: buttonKey,
                  onPressed: onButtonPressed,
                  icon: Icon(
                    Icons.add_rounded,
                    color: AppColors.textWhite,
                    size: AppDimensions.icon22,
                  ),
                  label: Text(
                    buttonLabel!,
                    style: AppTextTheme.buttonText.copyWith(
                      color: AppColors.textWhite,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isDark ? AppColors.primaryButtonDark : AppColors.primary,
                    elevation: 2,
                    shape: RoundedRectangleBorder(
                      borderRadius: AppRadius.medium,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
