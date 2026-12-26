import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/custom_widgets/origin_aware_dialog.dart';
import 'package:expense_tracker/services/review_prompt_service.dart';
import 'package:flutter/material.dart';

/// Editorial-styled review prompt dialog matching the Tracklet SaveBuddy
/// notebook aesthetic.
class RateAppDialog extends StatefulWidget {
  final ReviewPromptService service;

  const RateAppDialog({
    super.key,
    required this.service,
  });

  /// Checks [ReviewPromptService.shouldShowPrompt] and displays [RateAppDialog]
  /// if the user has reached the entry threshold and has not rated, snoozed,
  /// or opted out.
  static Future<void> showIfEligible(
    BuildContext context, {
    ReviewPromptService? service,
  }) async {
    final svc = service ?? ReviewPromptService.instance;
    if (!await svc.shouldShowPrompt()) return;
    if (!context.mounted) return;

    svc.setDialogShowing(true);
    try {
      final result = await showOriginDialog<String>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => RateAppDialog(service: svc),
      );
      // If dismissed by tapping outside or hardware back button, snooze so we
      // don't immediately re-prompt on the next navigation.
      if (result == null) {
        await svc.markMaybeLater();
      }
    } finally {
      svc.setDialogShowing(false);
    }
  }

  @override
  State<RateAppDialog> createState() => _RateAppDialogState();
}

class _RateAppDialogState extends State<RateAppDialog> {
  int _selectedRating = 0;
  bool _isSubmitting = false;

  Future<void> _handleRateOnPlayStore() async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);
    try {
      await widget.service.markRated(
        stars: _selectedRating > 0 ? _selectedRating : null,
      );
      await widget.service.openPlayStore();
    } finally {
      if (mounted) {
        Navigator.of(context).pop('rated');
      }
    }
  }

  Future<void> _handleMaybeLater() async {
    if (_isSubmitting) return;
    await widget.service.markMaybeLater();
    if (mounted) {
      Navigator.of(context).pop('later');
    }
  }

  Future<void> _handleDontAskAgain() async {
    if (_isSubmitting) return;
    await widget.service.markOptedOut();
    if (mounted) {
      Navigator.of(context).pop('opt_out');
    }
  }

  @override
  Widget build(BuildContext context) {
    final Color surfaceColor =
        context.isDarkMode ? AppColors.darkSurface : const Color(0xFFFAF9F5);
    final Color primaryColor = context.appPrimary;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 360),
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: BorderRadius.circular(28),
          border: context.isDarkMode
              ? Border.all(color: AppColors.borderDark)
              : null,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.topRight,
                child: IconButton(
                  key: const Key('rate_dialog_close_button'),
                  onPressed: _handleMaybeLater,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: context.appTextSecondary,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Close',
                ),
              ),
              const _NotebookBadgeIcon(),
              const SizedBox(height: 16),
              Text(
                'Enjoying your notebook?',
                textAlign: TextAlign.center,
                style: AppTextTheme.scriptSubtitle(
                  fontSize: 22,
                  color: primaryColor,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Rate Tracklet SaveBuddy',
                textAlign: TextAlign.center,
                style: AppTextTheme.editorialTitle(
                  fontSize: 23,
                  color: context.appTextPrimary,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'A quick rating helps others find the app and helps us keep making it better.',
                textAlign: TextAlign.center,
                style: AppTextTheme.bodyMediumFor(context).copyWith(
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(5, (index) {
                  final int starValue = index + 1;
                  final bool isSelected = _selectedRating >= starValue;
                  return Semantics(
                    button: true,
                    selected: isSelected,
                    label: 'Rate $starValue of 5 stars',
                    child: InkWell(
                      key: Key('rate_dialog_star_$starValue'),
                      borderRadius: BorderRadius.circular(20),
                      onTap: () {
                        setState(() {
                          _selectedRating = starValue;
                        });
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 6,
                        ),
                        child: Icon(
                          isSelected
                              ? Icons.star_rounded
                              : Icons.star_outline_rounded,
                          size: 36,
                          color: isSelected
                              ? (context.isDarkMode
                                  ? AppColors.amber
                                  : AppColors.primary)
                              : primaryColor,
                        ),
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 6),
              Text(
                _selectedRating == 0
                    ? 'Tap a star to rate'
                    : 'You rated $_selectedRating of 5 stars',
                style: AppTextTheme.bodySmallFor(context).copyWith(
                  color: _selectedRating == 0
                      ? context.appTextMuted
                      : primaryColor,
                  fontWeight:
                      _selectedRating == 0 ? FontWeight.w400 : FontWeight.w600,
                ),
              ),
              const SizedBox(height: 20),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 50),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    key: const Key('rate_dialog_play_store_button'),
                    onPressed: _isSubmitting ? null : _handleRateOnPlayStore,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: context.appButtonBg,
                      foregroundColor: context.appOnPrimary,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      'Rate on Play Store',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const Key('rate_dialog_maybe_later_button'),
                onPressed: _isSubmitting ? null : _handleMaybeLater,
                style: TextButton.styleFrom(
                  foregroundColor: primaryColor,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  minimumSize: const Size(48, 44),
                ),
                child: const Text(
                  'Maybe later',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                key: const Key('rate_dialog_dont_ask_button'),
                onPressed: _isSubmitting ? null : _handleDontAskAgain,
                style: TextButton.styleFrom(
                  foregroundColor: context.appTextSecondary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  minimumSize: const Size(48, 44),
                ),
                child: const Text(
                  "Don't ask again",
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotebookBadgeIcon extends StatelessWidget {
  const _NotebookBadgeIcon();

  @override
  Widget build(BuildContext context) {
    final bool isDark = context.isDarkMode;
    final Color bookColor = isDark ? AppColors.primaryButtonDark : AppColors.primary;
    return Container(
      width: 44,
      height: 54,
      decoration: BoxDecoration(
        color: bookColor,
        borderRadius: BorderRadius.circular(6),
        boxShadow: [
          BoxShadow(
            color: bookColor.withValues(alpha: 0.2),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Stack(
          children: [
            // Subtle notebook spine on the left edge
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 8,
              child: Container(
                color: isDark
                    ? AppColors.primaryAccent.withValues(alpha: 0.35)
                    : AppColors.primaryDark.withValues(alpha: 0.45),
              ),
            ),
            // Two embossed cover lines
            Positioned(
              left: 15,
              right: 9,
              top: 16,
              child: Container(
                height: 2.5,
                decoration: BoxDecoration(
                  color: AppColors.primaryLight.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Positioned(
              left: 15,
              right: 15,
              top: 23,
              child: Container(
                height: 2.5,
                decoration: BoxDecoration(
                  color: AppColors.primaryLight.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
