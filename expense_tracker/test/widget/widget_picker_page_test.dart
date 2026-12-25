import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/pages/HomePage/widget_picker_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WidgetPickerPage', () {
    testWidgets('renders all 5 widgets and dimensions in light mode',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const WidgetPickerPage(defaultBookName: 'Personal'),
        ),
      );

      expect(find.text('Tracklet SaveBuddy'), findsOneWidget);
      expect(find.text('5 widgets'), findsOneWidget);
      expect(find.text('Quick Expense & Income'), findsOneWidget);
      expect(find.text('Quick Expense (Small)'), findsOneWidget);
      expect(find.text('Spent This Month'), findsOneWidget);
      expect(find.text('Recent Entries'), findsOneWidget);
      expect(find.text('Total Balance'), findsOneWidget);
      expect(find.text('4 × 1'), findsOneWidget);
      expect(find.text('2 × 2'), findsNWidgets(2));
      expect(find.text('4 × 2'), findsNWidgets(2));
    });

    testWidgets('renders cleanly in dark mode', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const WidgetPickerPage(defaultBookName: 'Personal'),
        ),
      );

      expect(find.text('Tracklet SaveBuddy'), findsOneWidget);
      expect(find.text('Total Balance'), findsOneWidget);
    });
  });
}
