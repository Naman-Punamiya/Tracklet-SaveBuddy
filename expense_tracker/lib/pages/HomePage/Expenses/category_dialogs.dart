import 'package:flutter/material.dart';

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/widgets/app_loading.dart';
import 'package:expense_tracker/custom_widgets/category_icon.dart';
import 'package:expense_tracker/custom_widgets/origin_aware_dialog.dart';

class CategoryDialogs {
  static Widget _buildIconPicker({
    required List<CategoryIcon> categoryIcons,
    required CategoryIcon selectedIcon,
    required ValueChanged<CategoryIcon> onSelect,
  }) {
    return SizedBox(
      height: 200,
      child: GridView.builder(
        physics: const BouncingScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: categoryIcons.length,
        itemBuilder: (context, index) {
          final iconItem = categoryIcons[index];
          final isSelected = selectedIcon.name == iconItem.name;
          final primary = context.appPrimary;
          final onPrimary = context.appOnPrimary;
          final isDark = Theme.of(context).brightness == Brightness.dark;

          return Semantics(
            button: true,
            selected: isSelected,
            label: "${iconItem.name} icon",
            child: InkWell(
              onTap: () => onSelect(iconItem),
              customBorder: const CircleBorder(),
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected
                      ? primary
                      : (isDark
                          ? AppColors.primaryAccent.withValues(alpha: 0.16)
                          : AppColors.primaryTint),
                  border: isSelected
                      ? Border.all(color: primary, width: 2)
                      : null,
                ),
                child: Icon(
                  iconItem.icon,
                  color: isSelected ? onPrimary : primary,
                  size: 22,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  static void showAddCategoryDialog({
    required BuildContext context,
    BuildContext? originContext,
    GlobalKey? originKey,
    required TextEditingController nameController,
    required List<CategoryIcon> categoryIcons,
    required Future<void> Function(String name, String icon) onAdd,
  }) {
    nameController.clear();
    CategoryIcon selectedIcon = categoryIcons.first;
    bool isSaving = false;
    String? nameError;

    showOriginDialog(
      context: context,
      originContext: originContext,
      originKey: originKey,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, dialogSetState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
              title: const Text(
                "Add Category",
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: nameController,
                        textCapitalization: TextCapitalization.words,
                        onChanged: (_) {
                          if (nameError != null) {
                            dialogSetState(() => nameError = null);
                          }
                        },
                        decoration: InputDecoration(
                          labelText: "Category Name",
                          errorText: nameError,
                          prefixIcon: Icon(Icons.category_outlined, color: context.appPrimary),
                          border: OutlineInputBorder(borderRadius: AppRadius.medium),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: AppRadius.medium,
                            borderSide: BorderSide(color: context.appPrimary, width: 1.5),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          "Select Icon",
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildIconPicker(
                        categoryIcons: categoryIcons,
                        selectedIcon: selectedIcon,
                        onSelect: (iconItem) {
                          dialogSetState(() => selectedIcon = iconItem);
                        },
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text("Cancel", style: TextStyle(color: context.appTextSecondary)),
                ),
                ElevatedButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final name = nameController.text.trim();
                          if (name.isEmpty) {
                            dialogSetState(() {
                              nameError = "Please enter a category name";
                            });
                            return;
                          }

                          dialogSetState(() => isSaving = true);
                          Navigator.pop(dialogContext);
                          await onAdd(name, selectedIcon.name);
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: context.appButtonBg,
                    foregroundColor: context.appOnPrimary,
                    shape: RoundedRectangleBorder(borderRadius: AppRadius.medium),
                  ),
                  child: isSaving ? const AppButtonLoading() : const Text("Add"),
                ),
              ],
            );
          },
        );
      },
    );
  }

  static void showEditCategoryDialog({
    required BuildContext context,
    BuildContext? originContext,
    GlobalKey? originKey,
    required Map<String, dynamic> item,
    required TextEditingController nameController,
    required List<CategoryIcon> categoryIcons,
    required Future<void> Function(String id, String name, String icon) onUpdate,
  }) {
    nameController.text = item['name']?.toString() ?? '';
    final initialIconName = item['icon']?.toString() ?? 'Food';
    CategoryIcon selectedIcon = categoryIcons.firstWhere(
      (icon) => icon.name == initialIconName,
      orElse: () => categoryIcons.first,
    );
    bool isSaving = false;
    String? nameError;

    showOriginDialog(
      context: context,
      originContext: originContext,
      originKey: originKey,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, dialogSetState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
              title: const Text(
                "Edit Category",
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: nameController,
                        textCapitalization: TextCapitalization.words,
                        onChanged: (_) {
                          if (nameError != null) {
                            dialogSetState(() => nameError = null);
                          }
                        },
                        decoration: InputDecoration(
                          labelText: "Category Name",
                          errorText: nameError,
                          prefixIcon: Icon(Icons.category_outlined, color: context.appPrimary),
                          border: OutlineInputBorder(borderRadius: AppRadius.medium),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: AppRadius.medium,
                            borderSide: BorderSide(color: context.appPrimary, width: 1.5),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          "Select Icon",
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildIconPicker(
                        categoryIcons: categoryIcons,
                        selectedIcon: selectedIcon,
                        onSelect: (iconItem) {
                          dialogSetState(() => selectedIcon = iconItem);
                        },
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text("Cancel", style: TextStyle(color: context.appTextSecondary)),
                ),
                ElevatedButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final name = nameController.text.trim();
                          if (name.isEmpty) {
                            dialogSetState(() {
                              nameError = "Please enter a category name";
                            });
                            return;
                          }

                          dialogSetState(() => isSaving = true);
                          Navigator.pop(dialogContext);
                          await onUpdate(item['id'].toString(), name, selectedIcon.name);
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: context.appButtonBg,
                    foregroundColor: context.appOnPrimary,
                    shape: RoundedRectangleBorder(borderRadius: AppRadius.medium),
                  ),
                  child: isSaving ? const AppButtonLoading() : const Text("Save"),
                ),
              ],
            );
          },
        );
      },
    );
  }

  static void confirmDeleteCategory({
    required BuildContext context,
    BuildContext? originContext,
    GlobalKey? originKey,
    required Map<String, dynamic> item,
    required Future<void> Function(String id) onDelete,
  }) {
    showOriginDialog(
      context: context,
      originContext: originContext,
      originKey: originKey,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
        title: const Text("Delete Category", style: TextStyle(fontWeight: FontWeight.bold)),
        content: Text("Are you sure you want to delete '${item['name']}'?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text("Cancel", style: TextStyle(color: context.appTextSecondary)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(dialogContext);
              await onDelete(item['id'].toString());
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: context.appExpense,
              foregroundColor: context.appOnPrimary,
              shape: RoundedRectangleBorder(borderRadius: AppRadius.medium),
            ),
            child: const Text("Delete"),
          ),
        ],
      ),
    );
  }
}
