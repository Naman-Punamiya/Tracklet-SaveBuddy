import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_dimensions.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_spacing.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/custom_widgets/password_peek_controller.dart';
import 'package:flutter/material.dart';

class CustomTextfield extends StatefulWidget {
  final TextEditingController textEditingController;
  final String hintText;
  final IconData icon;
  final bool isPassword;
  final String? errorText;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Iterable<String>? autofillHints;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;

  const CustomTextfield({
    super.key,
    required this.textEditingController,
    required this.hintText,
    required this.icon,
    required this.isPassword,
    this.errorText,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.autofillHints,
    this.focusNode,
    this.keyboardType,
  });

  @override
  State<CustomTextfield> createState() => _CustomTextfieldState();
}

class _CustomTextfieldState extends State<CustomTextfield> {
  late bool _obscureText;
  PeekTextEditingController? _peekController;

  @override
  void initState() {
    super.initState();
    _obscureText = widget.isPassword;
    if (widget.isPassword) {
      _peekController = PeekTextEditingController(
        externalController: widget.textEditingController,
        onPeekStateChanged: _handlePeekStateChanged,
      );
    }
  }

  void _handlePeekStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant CustomTextfield oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPassword && _peekController == null) {
      _obscureText = true;
      _peekController = PeekTextEditingController(
        externalController: widget.textEditingController,
        onPeekStateChanged: _handlePeekStateChanged,
      );
    } else if (!widget.isPassword && _peekController != null) {
      _peekController?.dispose();
      _peekController = null;
      _obscureText = false;
    } else if (_peekController != null &&
        !identical(widget.textEditingController, oldWidget.textEditingController)) {
      _peekController!.updateExternalController(widget.textEditingController);
    }
  }

  @override
  void dispose() {
    _peekController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondary;
    TextInputType effectiveKeyboardType =
        widget.keyboardType ?? TextInputType.text;
    if (widget.keyboardType == null) {
      if (widget.isPassword) {
        effectiveKeyboardType = TextInputType.visiblePassword;
      } else if (widget.hintText.toLowerCase().contains('email')) {
        effectiveKeyboardType = TextInputType.emailAddress;
      }
    }

    return Semantics(
      textField: true,
      label: widget.hintText,
      child: TextField(
        controller:
            widget.isPassword ? _peekController : widget.textEditingController,
        focusNode: widget.focusNode,
        obscureText: widget.isPassword
            ? (_obscureText && !(_peekController?.isPeeking ?? false))
            : false,
        autocorrect: !widget.isPassword,
        enableSuggestions: !widget.isPassword,
        keyboardType: effectiveKeyboardType,
        textInputAction: widget.textInputAction,
        autofillHints: widget.autofillHints,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        style: AppTextTheme.bodyLarge.copyWith(
          color: isDark ? AppColors.textPrimaryDark : AppColors.textPrimary,
        ),
        cursorColor: isDark ? AppColors.primaryAccent : AppColors.primary,
        decoration: InputDecoration(
          hintText: widget.hintText,
          errorText: widget.errorText,
          errorMaxLines: 2,
          hintStyle: AppTextTheme.bodyMedium.copyWith(
            color: context.appTextMuted,
          ),
          filled: true,
          fillColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
          prefixIcon: ExcludeSemantics(
            child: Container(
              margin: const EdgeInsets.only(
                  left: AppSpacing.medium, right: AppSpacing.xSmall),
              child: Icon(widget.icon,
                  color: iconColor, size: AppDimensions.icon22),
            ),
          ),
          suffixIcon: widget.isPassword
              ? IconButton(
                  tooltip:
                      _obscureText ? 'Show password' : 'Hide password',
                  icon: Icon(
                    _obscureText
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    color: iconColor,
                    size: AppDimensions.icon22,
                  ),
                  onPressed: () {
                    setState(() {
                      _obscureText = !_obscureText;
                      _peekController?.isPasswordVisible = !_obscureText;
                    });
                  },
                )
              : null,
          contentPadding: const EdgeInsets.symmetric(
            vertical: AppSpacing.medium,
            horizontal: AppSpacing.medium,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: AppRadius.medium,
            borderSide: BorderSide(
              color: isDark ? AppColors.borderDark : AppColors.borderLight,
              width: 1,
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: AppRadius.medium,
            borderSide: BorderSide(
              color: isDark ? AppColors.primaryAccent : AppColors.primary,
              width: 1.5,
            ),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: AppRadius.medium,
            borderSide: BorderSide(
              color: context.appExpense,
              width: 1,
            ),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: AppRadius.medium,
            borderSide: BorderSide(
              color: context.appExpense,
              width: 1.5,
            ),
          ),
        ),
      ),
    );
  }
}
