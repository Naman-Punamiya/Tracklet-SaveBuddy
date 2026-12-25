import 'dart:math' as math;

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/home_widget_service.dart';
import 'package:flutter/material.dart';

class WidgetPickerPage extends StatefulWidget {
  final String defaultBookName;
  final VoidCallback? onChangeDefaultBook;

  const WidgetPickerPage({
    super.key,
    this.defaultBookName = 'Personal',
    this.onChangeDefaultBook,
  });

  @override
  State<WidgetPickerPage> createState() => _WidgetPickerPageState();
}

class _WidgetPickerPageState extends State<WidgetPickerPage> {
  Future<void> _pinWidget(String label, String qualifiedName) async {
    final pinned = await HomeWidgetService.instance.requestPinWidget(
      qualifiedName,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          pinned
              ? 'Adding "$label" to your home screen…'
              : 'Long-press your home screen and open Widgets to add "$label".',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    final symbol = CurrencyService.symbol;
    final bookName =
        widget.defaultBookName.trim().isEmpty ? 'Personal' : widget.defaultBookName;
    final pageBg = isDark ? AppColors.darkBackground : const Color(0xFFFDFBFA);

    return Scaffold(
      backgroundColor: pageBg,
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header: Tracklet SaveBuddy  |  5 widgets
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  InkWell(
                    onTap: () => Navigator.of(context).pop(),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
                      child: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        size: 18,
                        color: context.appTextPrimary,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      'Tracklet SaveBuddy',
                      style: AppTextTheme.editorialTitle(
                        fontSize: 22,
                        color: context.appTextPrimary,
                      ),
                    ),
                  ),
                  if (widget.onChangeDefaultBook != null)
                    IconButton(
                      onPressed: widget.onChangeDefaultBook,
                      tooltip: 'Change default book ($bookName)',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.menu_book_rounded,
                        size: 18,
                        color: context.appPrimary,
                      ),
                    ),
                  Text(
                    '5 widgets',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: context.appTextSecondary,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 18),

              // 1. Quick Expense & Income (4 x 1)
              _WidgetPreviewItem(
                title: 'Quick Expense & Income',
                sizeLabel: '4 × 1',
                onTap: () => _pinWidget(
                  'Quick Expense & Income',
                  HomeWidgetService.quickActionsWidgetQualifiedName,
                ),
                preview: _PreviewCardFrame(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                  child: Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 44,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isDark
                                  ? const Color(0xFFA86055)
                                  : context.appExpense,
                              width: 1.2,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '– Expense',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: context.appExpense,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Container(
                          height: 44,
                          decoration: BoxDecoration(
                            color: context.appButtonBg,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '+ Income',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: context.appOnPrimary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 24),

              // 2 & 3. Quick Expense (Small) (2 x 2)  &  Spent This Month (2 x 2)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _WidgetPreviewItem(
                      title: 'Quick Expense (Small)',
                      sizeLabel: '2 × 2',
                      description:
                          'Quickly add an expense to your default Tracklet book',
                      onTap: () => _pinWidget(
                        'Quick Expense (Small)',
                        HomeWidgetService.smallWidgetQualifiedName,
                      ),
                      preview: _PreviewCardFrame(
                        height: 204,
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              bookName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextTheme.scriptSubtitle(
                                fontSize: 23,
                                color: context.appPrimary,
                              ),
                            ),
                            Text(
                              'Quick expense',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: context.appTextSecondary,
                              ),
                            ),
                            Expanded(
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 56,
                                      height: 56,
                                      decoration: BoxDecoration(
                                        color: context.appButtonBg,
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      alignment: Alignment.center,
                                      child: Icon(
                                        Icons.add_rounded,
                                        color: context.appOnPrimary,
                                        size: 30,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Add expense',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: context.appTextSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: _WidgetPreviewItem(
                      title: 'Spent This Month',
                      sizeLabel: '2 × 2',
                      onTap: () => _pinWidget(
                        'Spent This Month',
                        HomeWidgetService.spentThisMonthWidgetQualifiedName,
                      ),
                      preview: _PreviewCardFrame(
                        height: 204,
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'Spent this month',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: context.appTextSecondary,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Center(
                                child: SizedBox(
                                  width: 116,
                                  height: 116,
                                  child: CustomPaint(
                                    painter: _DonutPreviewPainter(isDark: isDark),
                                  ),
                                ),
                              ),
                            ),
                            Text(
                              '${symbol}23,600',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextTheme.editorialAmount(
                                fontSize: 26,
                                color: context.appTextPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 24),

              // 4. Recent Entries (4 x 2)
              _WidgetPreviewItem(
                title: 'Recent Entries',
                sizeLabel: '4 × 2',
                onTap: () => _pinWidget(
                  'Recent Entries',
                  HomeWidgetService.recentEntriesWidgetQualifiedName,
                ),
                preview: _PreviewCardFrame(
                  height: 196,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Recent entries',
                            style: AppTextTheme.scriptSubtitle(
                              fontSize: 24,
                              color: context.appPrimary,
                            ),
                          ),
                          Text(
                            bookName,
                            style: TextStyle(
                              fontSize: 14,
                              color: context.appTextSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _RecentEntryRow(
                        label: 'Groceries',
                        amount: '–${symbol}1,240',
                        amountColor: context.appExpense,
                      ),
                      Divider(height: 14, color: context.appBorder),
                      _RecentEntryRow(
                        label: 'Metro card',
                        amount: '–${symbol}300',
                        amountColor: context.appExpense,
                      ),
                      Divider(height: 14, color: context.appBorder),
                      _RecentEntryRow(
                        label: 'Freelance payment',
                        amount: '+${symbol}12,000',
                        amountColor: context.appIncome,
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 24),

              // 5. Total Balance (4 x 2)
              _WidgetPreviewItem(
                title: 'Total Balance',
                sizeLabel: '4 × 2',
                description:
                    'Your balance, income and spending at a glance, with one tap to add',
                onTap: () => _pinWidget(
                  'Total Balance',
                  HomeWidgetService.mediumWidgetQualifiedName,
                ),
                preview: _PreviewCardFrame(
                  height: 196,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Total balance',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    color: context.appTextSecondary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${symbol}48,250.00',
                                  style: AppTextTheme.editorialAmount(
                                    fontSize: 34,
                                    color: context.appTextPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: context.appButtonBg,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.add_rounded,
                              color: context.appOnPrimary,
                              size: 26,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Divider(height: 1, color: context.appBorder),
                      const Spacer(),
                      IntrinsicHeight(
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Income',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: context.appTextSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${symbol}45,000',
                                    style: AppTextTheme.editorialAmount(
                                      fontSize: 19.5,
                                      color: context.appIncome,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            VerticalDivider(
                              width: 24,
                              thickness: 1,
                              color: context.appBorder,
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Spent',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: context.appTextSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${symbol}23,600',
                                    style: AppTextTheme.editorialAmount(
                                      fontSize: 19.5,
                                      color: context.appExpense,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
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

class _PreviewCardFrame extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double? height;

  const _PreviewCardFrame({
    required this.child,
    required this.padding,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    final widgetBg = isDark ? AppColors.darkCard : const Color(0xFFFBF9F4);
    final widgetBorder = isDark ? AppColors.borderDark : const Color(0xFFE5E0D5);

    return Container(
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        color: widgetBg,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: widgetBorder, width: 1),
      ),
      child: child,
    );
  }
}

class _WidgetPreviewItem extends StatelessWidget {
  final Widget preview;
  final String title;
  final String sizeLabel;
  final String? description;
  final VoidCallback onTap;

  const _WidgetPreviewItem({
    required this.preview,
    required this.title,
    required this.sizeLabel,
    required this.onTap,
    this.description,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(24),
            child: preview,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: context.appTextPrimary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          sizeLabel,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            color: context.appTextSecondary,
          ),
        ),
        if (description != null) ...[
          const SizedBox(height: 4),
          Text(
            description!,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: context.appTextSecondary,
            ),
          ),
        ],
      ],
    );
  }
}

class _RecentEntryRow extends StatelessWidget {
  final String label;
  final String amount;
  final Color amountColor;

  const _RecentEntryRow({
    required this.label,
    required this.amount,
    required this.amountColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              color: context.appTextPrimary,
            ),
          ),
        ),
        Text(
          amount,
          style: AppTextTheme.editorialAmount(
            fontSize: 16,
            color: amountColor,
          ),
        ),
      ],
    );
  }
}

class _DonutPreviewPainter extends CustomPainter {
  final bool isDark;

  const _DonutPreviewPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 22.0;
    final rect = Rect.fromCircle(
      center: Offset(size.width / 2, size.height / 2),
      radius: (size.width - strokeWidth) / 2,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.butt;

    final palette = isDark
        ? const [
            Color(0xFF5EA080),
            Color(0xFFA5B2A3),
            Color(0xFFBFA065),
            Color(0xFF3C453E),
          ]
        : const [
            Color(0xFF1E4D38),
            Color(0xFF8FA896),
            Color(0xFFA89166),
            Color(0xFFE5E1D7),
          ];

    const weights = [0.46, 0.27, 0.14, 0.13];
    double startAngle = -math.pi / 2;
    for (int i = 0; i < weights.length; i++) {
      final sweep = weights[i] * 2 * math.pi;
      paint.color = palette[i];
      canvas.drawArc(rect, startAngle, sweep, false, paint);
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPreviewPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}
