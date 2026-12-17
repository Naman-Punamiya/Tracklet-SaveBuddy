import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_dimensions.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_shadows.dart';
import 'package:expense_tracker/core/theme/app_spacing.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/core/widgets/app_loading.dart';
import 'package:expense_tracker/pages/Auth/login_page.dart';
import 'package:expense_tracker/pages/Auth/register_page.dart';
import 'package:expense_tracker/pages/home_page.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// First-launch entry point offering Guest Mode, Login, and Account Creation.
class WelcomePage extends StatefulWidget {
  final http.Client? authClient;

  const WelcomePage({super.key, this.authClient});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  bool _isStartingGuest = false;

  Future<void> _continueAsGuest() async {
    if (_isStartingGuest) return;
    setState(() {
      _isStartingGuest = true;
    });

    try {
      await AuthSessionService.instance.startGuestSession();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const HomePage.guest()),
        (route) => false,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isStartingGuest = false;
        });
      }
    }
  }

  void _openLogin() {
    if (_isStartingGuest) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LoginPage(client: widget.authClient),
      ),
    );
  }

  void _openRegister() {
    if (_isStartingGuest) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RegisterPage(client: widget.authClient),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? AppColors.darkBackground : AppColors.lightBackground;
    final cardColor = isDark ? AppColors.darkSurface : AppColors.lightSurface;
    final borderColor = isDark ? AppColors.borderDark : AppColors.borderLight;
    final accentColor = isDark ? AppColors.primaryAccent : AppColors.primary;

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: IntrinsicHeight(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xLarge,
                      vertical: AppSpacing.medium,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Spacer(flex: 1),
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.primaryAccent.withValues(alpha: 0.14)
                                : AppColors.primaryTint,
                            borderRadius: AppRadius.large,
                            border: Border.all(
                              color: isDark
                                  ? AppColors.primaryAccent.withValues(alpha: 0.30)
                                  : AppColors.primary.withValues(alpha: 0.15),
                            ),
                          ),
                          child: Icon(
                            Icons.account_balance_wallet_rounded,
                            color: accentColor,
                            size: 26,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.medium),
                        Text(
                          "Your personal ledger",
                          style: AppTextTheme.scriptSubtitle(
                            fontSize: 20,
                            color: accentColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "Tracklet SaveBuddy",
                          style: AppTextTheme.editorialTitle(
                            fontSize: 34,
                            color: isDark
                                ? AppColors.textPrimaryDark
                                : AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.small),
                        Text(
                          "Manage financial books, daily expenses, and investments cleanly — start immediately on this device or sign in to sync across devices.",
                          style: AppTextTheme.bodyMediumFor(context).copyWith(
                            fontSize: 14.5,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.large),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.medium,
                            vertical: AppSpacing.small + 4,
                          ),
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: AppRadius.large,
                            border: Border.all(color: borderColor),
                            boxShadow:
                                isDark ? null : AppShadows.cardShadowList,
                          ),
                          child: Column(
                            children: [
                              _FeatureLine(
                                icon: Icons.menu_book_rounded,
                                accentColor: accentColor,
                                title: "Structured Books",
                                subtitle:
                                    "Separate personal, household, or trip ledgers",
                              ),
                              Divider(
                                height: 16,
                                color: borderColor.withValues(alpha: 0.7),
                              ),
                              _FeatureLine(
                                icon: Icons.receipt_long_rounded,
                                accentColor: accentColor,
                                title: "Expenses & Reports",
                                subtitle:
                                    "Track categories, summaries, and PDF exports",
                              ),
                              Divider(
                                height: 16,
                                color: borderColor.withValues(alpha: 0.7),
                              ),
                              _FeatureLine(
                                icon: Icons.trending_up_rounded,
                                accentColor: accentColor,
                                title: "Investments Overview",
                                subtitle:
                                    "Monitor holdings alongside your cashflow",
                              ),
                            ],
                          ),
                        ),
                        const Spacer(flex: 1),
                        const SizedBox(height: AppSpacing.medium),
                        SizedBox(
                          width: double.infinity,
                          height: AppDimensions.buttonHeight52,
                          child: ElevatedButton(
                            onPressed:
                                _isStartingGuest ? null : _continueAsGuest,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: context.appButtonBg,
                              disabledBackgroundColor:
                                  context.appButtonBg.withValues(alpha: 0.6),
                              foregroundColor: context.appOnPrimary,
                              elevation: 2,
                              shadowColor: AppColors.shadowPrimary,
                              shape: RoundedRectangleBorder(
                                borderRadius: AppRadius.medium,
                              ),
                            ),
                            child: _isStartingGuest
                                ? const AppButtonLoading()
                                : const Text(
                                    "Continue as Guest",
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.3,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.medium),
                        Row(
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: AppDimensions.buttonHeight52,
                                child: OutlinedButton(
                                  onPressed:
                                      _isStartingGuest ? null : _openLogin,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: accentColor,
                                    side: BorderSide(
                                      color: isDark
                                          ? AppColors.primaryAccent
                                              .withValues(alpha: 0.55)
                                          : AppColors.primary
                                              .withValues(alpha: 0.45),
                                      width: 1.2,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: AppRadius.medium,
                                    ),
                                  ),
                                  child: const Text(
                                    "Login",
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.medium),
                            Expanded(
                              child: SizedBox(
                                height: AppDimensions.buttonHeight52,
                                child: OutlinedButton(
                                  onPressed:
                                      _isStartingGuest ? null : _openRegister,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: isDark
                                        ? AppColors.textPrimaryDark
                                        : AppColors.textPrimary,
                                    side: BorderSide(
                                      color: borderColor,
                                      width: 1.2,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: AppRadius.medium,
                                    ),
                                  ),
                                  child: const Text(
                                    "Create Account",
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.small),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FeatureLine extends StatelessWidget {
  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;

  const _FeatureLine({
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        ExcludeSemantics(child: Icon(icon, size: 22, color: accentColor)),
        const SizedBox(width: AppSpacing.medium),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: AppTextTheme.bodyLargeFor(context).copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: AppTextTheme.bodySmallFor(context),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
