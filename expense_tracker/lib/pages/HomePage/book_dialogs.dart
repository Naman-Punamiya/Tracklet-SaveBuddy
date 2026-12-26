import 'package:flutter/material.dart';

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/custom_widgets/origin_aware_dialog.dart';

/// Reusable Book name & subtitle input fields shared by [BookDialogs] and onboarding.
class BookFormFields extends StatelessWidget {
  final TextEditingController nameController;
  final TextEditingController subtitleController;
  final String? nameError;
  final String? nameHelperText;
  final bool autofocusName;
  final ValueChanged<String>? onNameChanged;

  const BookFormFields({
    super.key,
    required this.nameController,
    required this.subtitleController,
    this.nameError,
    this.nameHelperText,
    this.autofocusName = true,
    this.onNameChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: nameController,
          autofocus: autofocusName,
          onChanged: onNameChanged,
          decoration: InputDecoration(
            labelText: "Book Name",
            hintText: "e.g. Personal Expenses, Travel",
            helperText: nameHelperText,
            helperMaxLines: 2,
            errorText: nameError,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide(color: context.appPrimary, width: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: subtitleController,
          decoration: InputDecoration(
            labelText: "Book Subtitle",
            hintText: "Optional short note or tag",
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide(color: context.appPrimary, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}

class BookDialogs {
  static String? validateBookName(String rawName) {
    if (rawName.trim().isEmpty) {
      return "Book name must not be empty";
    }
    return null;
  }

  static void showAddBookDialog({
    required BuildContext context,
    BuildContext? originContext,
    GlobalKey? originKey,
    required TextEditingController nameController,
    required TextEditingController subtitleController,
    required Future<void> Function(String name, String subtitle) onAdd,
  }) {
    nameController.clear();
    subtitleController.clear();
    String? nameError;

    showOriginDialog(
      context: context,
      originContext: originContext,
      originKey: originKey,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, dialogSetState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: const Text(
              "Add Book",
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
            ),
            content: BookFormFields(
              nameController: nameController,
              subtitleController: subtitleController,
              nameError: nameError,
              onNameChanged: (_) {
                if (nameError != null) {
                  dialogSetState(() {
                    nameError = null;
                  });
                }
              },
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text("Cancel", style: TextStyle(color: context.appTextSecondary)),
              ),
              ElevatedButton(
                onPressed: () async {
                  final trimmedName = nameController.text.trim();
                  final validationError = validateBookName(trimmedName);
                  if (validationError != null) {
                    dialogSetState(() {
                      nameError = validationError;
                    });
                    return;
                  }

                  Navigator.pop(dialogContext);
                  await onAdd(trimmedName, subtitleController.text.trim());
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.appButtonBg,
                  foregroundColor: context.appOnPrimary,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text("Add"),
              ),
            ],
          );
        },
      ),
    );
  }

  static void showEditBookDialog({
    required BuildContext context,
    BuildContext? originContext,
    GlobalKey? originKey,
    required String id,
    required String currentName,
    required String currentSubtitle,
    required TextEditingController nameController,
    required TextEditingController subtitleController,
    required Future<void> Function(String id, String name, String subtitle) onUpdate,
  }) {
    nameController.text = currentName;
    subtitleController.text = currentSubtitle;
    String? nameError;

    showOriginDialog(
      context: context,
      originContext: originContext,
      originKey: originKey,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, dialogSetState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: const Text(
              "Edit Book",
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  decoration: InputDecoration(
                    labelText: "Book Name",
                    errorText: nameError,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: context.appPrimary, width: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: subtitleController,
                  decoration: InputDecoration(
                    labelText: "Book Subtitle",
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: context.appPrimary, width: 1.5),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text("Cancel", style: TextStyle(color: context.appTextSecondary)),
              ),
              ElevatedButton(
                onPressed: () async {
                  final trimmedName = nameController.text.trim();
                  if (trimmedName.isEmpty) {
                    dialogSetState(() {
                      nameError = "Book name must not be empty";
                    });
                    return;
                  }

                  Navigator.pop(dialogContext);
                  await onUpdate(id, trimmedName, subtitleController.text.trim());
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.appButtonBg,
                  foregroundColor: context.appOnPrimary,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text("Save"),
              ),
            ],
          );
        },
      ),
    );
  }

  static void showBookDetails({
    required BuildContext context,
    BuildContext? originContext,
    GlobalKey? originKey,
    required Map<String, dynamic> item,
    required VoidCallback onEdit,
    required VoidCallback onArchive,
    required VoidCallback onDelete,
  }) {
    final String bookName = item['name']?.toString() ?? '';
    final String bookSubtitle = item['subtitle']?.toString() ?? '';

    showOriginDialog(
      context: context,
      originContext: originContext,
      originKey: originKey,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text(
          "Book Options",
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text("Book Name: $bookName", style: AppTextTheme.bodyLargeFor(context)),
            if (bookSubtitle.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text("Subtitle: $bookSubtitle", style: AppTextTheme.bodyMediumFor(context)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              onEdit();
            },
            child: Text("Edit", style: TextStyle(color: context.appPrimary, fontWeight: FontWeight.bold)),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              showOriginDialog(
                context: context,
                originContext: originContext,
                originKey: originKey,
                builder: (confirmContext) => AlertDialog(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                  title: const Text("Manage Book", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                  content: const Text("Choose an action for this expense book:", style: TextStyle(fontSize: 15)),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(confirmContext),
                      child: Text("Cancel", style: TextStyle(color: context.appTextSecondary)),
                    ),
                      TextButton(
                        onPressed: () {
                          Navigator.pop(confirmContext);
                          onArchive();
                        },
                        child: Text("Archive", style: TextStyle(color: context.appWarning, fontWeight: FontWeight.bold)),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.pop(confirmContext);
                          onDelete();
                        },
                        child: Text("Delete", style: TextStyle(color: context.appExpense, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                );
              },
              child: Text("Delete / Archive", style: TextStyle(color: context.appExpense, fontWeight: FontWeight.bold)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text("Close", style: TextStyle(color: context.appTextSecondary)),
          ),
        ],
      ),
    );
  }
}
