import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:flutter/material.dart';

typedef ToggleCallback = void Function(bool isCredit);

class ToggleButton extends StatefulWidget {
  final ToggleCallback? onToggle;
  final bool initialIsCredit;

  const ToggleButton({super.key, this.onToggle, this.initialIsCredit = false});

  @override
  State<ToggleButton> createState() => _ToggleButtonState();
}

class _ToggleButtonState extends State<ToggleButton> {
  late bool isCredit;

  @override
  void initState() {
    super.initState();
    isCredit = widget.initialIsCredit;
  }

  void _toggle(bool credit) {
    setState(() {
      isCredit = credit;
    });

    if (widget.onToggle != null) {
      widget.onToggle!(isCredit);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final unselectedBg = isDark ? AppColors.darkCard : Colors.white;
    final selectedBg =
        isDark ? AppColors.primaryButtonDark : Colors.grey.shade700;
    final selectedText = Colors.white;
    final unselectedText =
        isDark ? AppColors.textPrimaryDark : Colors.grey.shade700;

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 260, minHeight: 48),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: isDark ? AppColors.borderDark : Colors.grey.shade400,
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        child: IntrinsicHeight(
          child: Row(
            children: [
              // DEBIT BUTTON
              Expanded(
                child: Semantics(
                  button: true,
                  selected: !isCredit,
                  label: 'Debit',
                  child: InkWell(
                    onTap: () => _toggle(false),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      color: !isCredit ? selectedBg : unselectedBg,
                      child: Center(
                        child: Text(
                          "DEBIT",
                          style: TextStyle(
                            color: !isCredit ? selectedText : unselectedText,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // CREDIT BUTTON
              Expanded(
                child: Semantics(
                  button: true,
                  selected: isCredit,
                  label: 'Credit',
                  child: InkWell(
                    onTap: () => _toggle(true),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      color: isCredit ? selectedBg : unselectedBg,
                      child: Center(
                        child: Text(
                          "CREDIT",
                          style: TextStyle(
                            color: isCredit ? selectedText : unselectedText,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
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
