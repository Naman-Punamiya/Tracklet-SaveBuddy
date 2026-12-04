import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/add_edit_expense_sheet.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final db = await DatabaseHelper.instance.database;
    await db.delete('categories');
    await db.delete('expenses');
    await db.delete('books');
  });

  final sampleCategories = [
    {'id': 1, 'name': 'Food', 'icon': 'Food'},
    {'id': 2, 'name': 'Education', 'icon': 'Education'},
    {'id': 3, 'name': 'Cash', 'icon': 'Money'},
    {'id': 4, 'name': 'UPI', 'icon': 'Receipt'},
    {'id': 5, 'name': 'Bank', 'icon': 'Investment'},
  ];

  testWidgets('Income mode shows Cash, UPI, and Bank in Category tab', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AddEditExpenseSheet(
            bookId: '1',
            basicAuth: 'test',
            categories: sampleCategories,
            onExpenseSaved: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Default mode is Expense -> Selected category is Food
    expect(find.text('Food'), findsOneWidget);

    // Toggle to Income
    await tester.tap(find.text('Income'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // In Income mode, category should automatically switch to Cash
    expect(find.text('Cash'), findsOneWidget);

    // Tap Category picker
    await tester.tap(find.text('Category'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // Modal sheet should display "Select payment method", with Cash, UPI, Bank
    expect(find.text('Select payment method'), findsOneWidget);
    expect(find.text('Cash'), findsWidgets);
    expect(find.text('UPI'), findsOneWidget);
    expect(find.text('Bank'), findsOneWidget);
    // Normal expense categories should NOT be shown in the sheet
    expect(find.text('Food'), findsNothing);
    expect(find.text('Education'), findsNothing);

    // Select UPI
    await tester.tap(find.text('UPI'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // Sheet dismissed, selected category is now UPI
    expect(find.text('UPI'), findsOneWidget);

    // Toggle back to Expense -> Should restore Food
    await tester.tap(find.text('Expense'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Food'), findsOneWidget);

    // Toggle to Income again -> Should restore UPI
    await tester.tap(find.text('Income'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('UPI'), findsOneWidget);
  });
}
