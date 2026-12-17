import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:flutter/material.dart';

class CustomCard extends StatefulWidget {
  final IconData leadingIcon;
  final String title;
  final String subtitle;
  final IconData trailingIcon;
  final Function()? onTap;
  const CustomCard({
    super.key,
    required this.leadingIcon,
    required this.title,
    required this.subtitle,
    required this.trailingIcon,
    this.onTap,
  });

  @override
  State<CustomCard> createState() => _CustomCardState();
}

class _CustomCardState extends State<CustomCard> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Semantics(
      button: widget.onTap != null,
      child: AnimatedScale(
        scale: (_isPressed && !reduceMotion && widget.onTap != null) ? 0.98 : 1.0,
        duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 150),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkCard : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: isDark
                ? Border.all(color: AppColors.borderDark)
                : null,
            boxShadow: isDark
                ? null
                : const [
                    BoxShadow(
                      color: Color(0x0C000000),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTapDown: widget.onTap != null ? (_) => setState(() => _isPressed = true) : null,
              onTapUp: widget.onTap != null ? (_) => setState(() => _isPressed = false) : null,
              onTapCancel: widget.onTap != null ? () => setState(() => _isPressed = false) : null,
              onTap: widget.onTap,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                leading: ExcludeSemantics(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.primaryAccent.withValues(alpha: 0.16)
                          : AppColors.primaryTint,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      widget.leadingIcon,
                      color: isDark ? AppColors.primaryAccent : AppColors.primary,
                      size: 24,
                    ),
                  ),
                ),
                title: Text(
                  widget.title,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    color: isDark ? AppColors.textPrimaryDark : AppColors.textPrimary,
                  ),
                ),
                subtitle: Text(
                  widget.subtitle,
                  style: TextStyle(
                    fontSize: 14,
                    color: isDark ? AppColors.textSecondaryDark : AppColors.textSecondary,
                  ),
                ),
                trailing: ExcludeSemantics(
                  child: Icon(
                    widget.trailingIcon,
                    color: context.appTextMuted,
                    size: 20,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
