import 'package:flutter/material.dart';

abstract class AppColors {
  // Brand Colors - Editorial Forest Green
  static const Color primary = Color(0xFF1E4D38);
  static const Color primaryLight = Color(0xFF84A98C);
  static const Color primaryTint = Color(0xFFE8F2EC);
  static const Color primaryDark = Color(0xFF143728);
  static const Color primaryAccent = Color(0xFF67AD8B);
  static const Color primaryButtonDark = Color(0xFF438164);
  static const Color amber = Color(0xFFC29B38);

  // Background & Surface - Warm Cream / Parchment
  static const Color lightBackground = Color(0xFFF7F6F1);
  static const Color lightSurface = Colors.white;
  static const Color lightCard = Colors.white;

  // Background & Surface - Dark (Editorial Forest Charcoal)
  static const Color darkBackground = Color(0xFF121714);
  static const Color darkSurface = Color(0xFF1B221E);
  static const Color darkCard = Color(0xFF1B221E);

  // Financial Status Colors
  static const Color income = Color(0xFF1E6F43);
  static const Color incomeDark = Color(0xFF67AD8B);
  static const Color incomeTint = Color(0xFFD1FAE5);
  static const Color expense = Color(0xFFB33927);
  static const Color expenseDark = Color(0xFFD47263);
  static const Color expenseTint = Color(0xFFFEE2E2);
  static const Color warning = Color(0xFFC29B38);
  static const Color warningDark = Color(0xFFC29E56);
  static const Color warningTint = Color(0xFFFEF3C7);

  // Text Colors
  static const Color textPrimary = Color(0xFF141814);
  static const Color textSecondary = Color(0xFF6E736D);
  static const Color textMuted = Color(0xFF8C8C88);
  static const Color textMutedLight = Color(0xFF5C605A);
  static const Color textMutedDark = Color(0xFF879088);
  static const Color textWhite = Colors.white;

  // Text Colors - Dark mode (warm off-white and muted sage-gray)
  static const Color textPrimaryDark = Color(0xFFEBECE6);
  static const Color textSecondaryDark = Color(0xFF9AA29B);

  // Borders & Dividers
  static const Color borderLight = Color(0xFFE5E0D5);
  static const Color borderDark = Color(0xFF2B342E);

  // Shadow Colors
  static const Color shadow = Color(0x0C000000);
  static const Color shadowPrimary = Color(0x33059669);

  // Hero Gradients
  static const LinearGradient emeraldGradient = LinearGradient(
    colors: [Color(0xFF059669), Color(0xFF047857)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient darkCardGradient = LinearGradient(
    colors: [Color(0xFF1B221E), Color(0xFF121714)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  // Chart Category Palette
  static const List<Color> categoryPalette = [
    Color(0xFF059669),
    Color(0xFFF59E0B),
    Color(0xFF8B5CF6),
    Color(0xFF3B82F6),
    Color(0xFF14B8A6),
    Color(0xFFEC4899),
    Color(0xFF6366F1),
    Color(0xFF10B981),
  ];
}

const List<Color> pieColors = [
  AppColors.primary,
  AppColors.primaryDark,
  Color(0xFF10B981),
  Color(0xFF34D399),
  Color(0xFF6EE7B7),
  Color(0xFFA7F3D0),
];

/// Theme-aware color shortcuts.
///
/// Light mode always resolves to the original palette values, so existing
/// light-mode visuals are preserved. Dark mode resolves to the dedicated dark
/// tokens (or a brighter emerald for accents that need contrast on slate).
extension AppThemeColors on BuildContext {
  bool get isDarkMode => Theme.of(this).brightness == Brightness.dark;

  Color get appTextPrimary =>
      isDarkMode ? AppColors.textPrimaryDark : AppColors.textPrimary;

  Color get appTextSecondary =>
      isDarkMode ? AppColors.textSecondaryDark : AppColors.textSecondary;

  /// Muted text tuned per theme to preserve >=4.5:1 contrast on light and dark surfaces.
  Color get appTextMuted =>
      isDarkMode ? AppColors.textMutedDark : AppColors.textMutedLight;

  /// Brand accent that stays legible on the current background (text, icons, links).
  Color get appPrimary =>
      isDarkMode ? AppColors.primaryAccent : AppColors.primary;

  /// Filled button / FAB / active pill background color.
  Color get appButtonBg =>
      isDarkMode ? AppColors.primaryButtonDark : AppColors.primary;

  /// Foreground color with >=4.5:1 contrast on [appButtonBg].
  Color get appOnPrimary => AppColors.textWhite;

  Color get appIncome => isDarkMode ? AppColors.incomeDark : AppColors.income;

  Color get appExpense => isDarkMode ? AppColors.expenseDark : AppColors.expense;

  Color get appWarning => isDarkMode ? AppColors.warningDark : AppColors.warning;

  Color get appSurface =>
      isDarkMode ? AppColors.darkSurface : AppColors.lightSurface;

  Color get appCard => isDarkMode ? AppColors.darkCard : AppColors.lightCard;

  Color get appBorder =>
      isDarkMode ? AppColors.borderDark : AppColors.borderLight;

  Color get appBackground =>
      isDarkMode ? AppColors.darkBackground : AppColors.lightBackground;
}