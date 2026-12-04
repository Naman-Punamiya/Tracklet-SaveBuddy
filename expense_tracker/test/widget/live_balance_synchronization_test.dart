import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/pages/HomePage/book_page.dart';
import 'package:expense_tracker/pages/home_page.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_helpers.dart';

void main() {
  setupTestDatabase();

  setUp(() async {
    setupTestSharedPreferences();
    await resetTestDatabase();
    ConnectivityService.mockStatus = ConnectivityStatus.offline;
  });

  Future<void> pumpAndFlush(WidgetTester tester, [int iterations = 6]) async {
    for (int i = 0; i < iterations; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  group('Live Balance & Total Updates in Books Section', () {
    const basicAuth = 'Basic dGVzdEB0ZXN0LmNvbTpwYXNzd29yZA==';

    testWidgets('1. Adding a transaction immediately updates its book balance', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().toIso8601String();
      int bookId = 0;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Trip Wallet',
          'subtitle': 'Vacation fund',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
        });
      });

      // Pump BookPage
      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user@test.com', password: 'password'),
        ),
      );
      await pumpAndFlush(tester);

      // Book card initially shows 0.00
      expect(find.text(CurrencyService.format(0.0)), findsNWidgets(2)); // total balance and card

      // Add transaction via ExpenseRepository
      await tester.runAsync(() async {
        await ExpenseRepository().addExpense(
          'Flight Ticket',
          '2500',
          bookId.toString(),
          true, // credit (+2500)
          null,
          null,
          basicAuth,
        );
      });
      await pumpAndFlush(tester);

      // Immediately reflects ₹2,500.00 on the book card and total without reopening
      expect(find.text(CurrencyService.format(2500.0)), findsNWidgets(2));
    });

    testWidgets('2. Editing a transaction immediately updates its book balance', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().toIso8601String();
      int bookId = 0;
      int expenseId = 0;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Household Budget',
          'subtitle': 'Bills',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
        });
        expenseId = await DatabaseHelper.instance.insertLocalExpense({
          'description': 'Electricity Bill',
          'amount': 1000.0,
          'credit': 0, // debit (-1000)
          'date': now,
          'book_id': bookId,
          'created_at': now,
          'updated_at': now,
        });
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user@test.com', password: 'password'),
        ),
      );
      await pumpAndFlush(tester);

      // Initial balance is -1000.0
      expect(find.text(CurrencyService.format(-1000.0)), findsNWidgets(2));

      // Edit transaction from 1000 to 1500
      await tester.runAsync(() async {
        await ExpenseRepository().updateExpense(
          expenseId.toString(),
          'Electricity Bill High',
          '1500',
          false,
          null,
          basicAuth,
        );
      });
      await pumpAndFlush(tester);

      // Immediately reflects -1500.0 without reopening
      expect(find.text(CurrencyService.format(-1500.0)), findsNWidgets(2));
    });

    testWidgets('3. Deleting a transaction immediately updates its book balance', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().toIso8601String();
      int bookId = 0;
      int expenseId = 0;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Grocery Book',
          'subtitle': 'Food',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
        });
        expenseId = await DatabaseHelper.instance.insertLocalExpense({
          'description': 'Supermarket',
          'amount': 800.0,
          'credit': 1,
          'date': now,
          'book_id': bookId,
          'created_at': now,
          'updated_at': now,
        });
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user@test.com', password: 'password'),
        ),
      );
      await pumpAndFlush(tester);

      expect(find.text(CurrencyService.format(800.0)), findsNWidgets(2));

      // Delete transaction
      await tester.runAsync(() async {
        await ExpenseRepository().deleteExpense(expenseId.toString(), basicAuth);
      });
      await pumpAndFlush(tester);

      // Immediately updates to 0.00
      expect(find.text(CurrencyService.format(0.0)), findsNWidgets(2));
    });

    testWidgets('4. The combined total of all books updates immediately after each operation', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().toIso8601String();
      int bookA = 0;
      int bookB = 0;
      await tester.runAsync(() async {
        bookA = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Book A',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
        });
        bookB = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Book B',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
        });
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user@test.com', password: 'password'),
        ),
      );
      await pumpAndFlush(tester);

      // Initial combined total = 0.0
      expect(find.text(CurrencyService.format(0.0)), findsNWidgets(3)); // Total balance + Book A + Book B

      // 4a. Add transaction to Book A (+3000)
      int expId = 0;
      await tester.runAsync(() async {
        await ExpenseRepository().addExpense(
          'Salary A',
          '3000',
          bookA.toString(),
          true,
          null,
          null,
          basicAuth,
        );
        final exps = await ExpenseRepository().getExpenses(bookA.toString());
        expId = exps.first['id'] as int;
      });
      await pumpAndFlush(tester);

      // Combined total is immediately 3000
      expect(find.text(CurrencyService.format(3000.0)), findsNWidgets(2)); // Total balance + Book A

      // 4b. Add transaction to Book B (+2000)
      await tester.runAsync(() async {
        await ExpenseRepository().addExpense(
          'Income B',
          '2000',
          bookB.toString(),
          true,
          null,
          null,
          basicAuth,
        );
      });
      await pumpAndFlush(tester);

      // Combined total is immediately 5000
      expect(find.text(CurrencyService.format(5000.0)), findsOneWidget); // Total balance

      // 4c. Edit Book A transaction from 3000 to 1000
      await tester.runAsync(() async {
        await ExpenseRepository().updateExpense(
          expId.toString(),
          'Salary A Reduced',
          '1000',
          true,
          null,
          basicAuth,
        );
      });
      await pumpAndFlush(tester);

      // Combined total is immediately 3000 (1000 + 2000)
      expect(find.text(CurrencyService.format(3000.0)), findsOneWidget); // Total balance

      // 4d. Delete Book A transaction
      await tester.runAsync(() async {
        await ExpenseRepository().deleteExpense(expId.toString(), basicAuth);
      });
      await pumpAndFlush(tester);

      // Combined total is immediately 2000 (0 + 2000)
      expect(find.text(CurrencyService.format(2000.0)), findsNWidgets(2)); // Total balance + Book B
    });

    testWidgets('5. Creating, archiving, restoring or deleting a book updates the combined total correctly', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().toIso8601String();
      int book1 = 0;
      await tester.runAsync(() async {
        book1 = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Active Book 1',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
        });
        await DatabaseHelper.instance.insertLocalExpense({
          'description': 'Deposit',
          'amount': 5000.0,
          'credit': 1,
          'date': now,
          'book_id': book1,
          'created_at': now,
          'updated_at': now,
        });
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user@test.com', password: 'password'),
        ),
      );
      await pumpAndFlush(tester);

      expect(find.text(CurrencyService.format(5000.0)), findsNWidgets(2));

      // 5a. Create a second book with 2000 balance
      int book2 = 0;
      await tester.runAsync(() async {
        await BookRepository().addBook('Active Book 2', 'Sub 2', basicAuth);
        final books = await BookRepository().getBooks(archived: 0);
        book2 = books.firstWhere((b) => b['name'] == 'Active Book 2')['id'] as int;
        await ExpenseRepository().addExpense(
          'Bonus',
          '2000',
          book2.toString(),
          true,
          null,
          null,
          basicAuth,
        );
      });
      await pumpAndFlush(tester);

      // Combined total is immediately 7000
      expect(find.text(CurrencyService.format(7000.0)), findsOneWidget);

      // 5b. Archive Book 1
      await tester.runAsync(() async {
        await BookRepository().archiveBook(book1.toString(), basicAuth);
      });
      await pumpAndFlush(tester);

      // Combined total is immediately 2000 (Book 1 is archived, excluded)
      expect(find.text(CurrencyService.format(2000.0)), findsNWidgets(2)); // Total + Book 2

      // 5c. Restore Book 1
      await tester.runAsync(() async {
        await BookRepository().restoreBook(book1.toString(), basicAuth);
      });
      await pumpAndFlush(tester);

      // Combined total is back to 7000
      expect(find.text(CurrencyService.format(7000.0)), findsOneWidget);

      // 5d. Delete Book 2
      await tester.runAsync(() async {
        await BookRepository().deleteBook(book2.toString(), basicAuth);
      });
      await pumpAndFlush(tester);

      // Combined total is immediately 5000 (Book 1 remains)
      expect(find.text(CurrencyService.format(5000.0)), findsNWidgets(2));
    });

    testWidgets('6. Navigating between tabs does not affect the correctness of displayed totals', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().toIso8601String();
      await tester.runAsync(() async {
        final bId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Savings Wallet',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
        });
        await DatabaseHelper.instance.insertLocalExpense({
          'description': 'Interest',
          'amount': 1200.0,
          'credit': 1,
          'date': now,
          'book_id': bId,
          'created_at': now,
          'updated_at': now,
        });
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: HomePage(
            userId: 1,
            email: 'test@example.com',
            password: 'password123',
          ),
        ),
      );
      await pumpAndFlush(tester);

      // Verify on Books tab
      expect(find.text(CurrencyService.format(1200.0)), findsNWidgets(2));

      // Navigate to Investments tab
      await tester.tap(find.text('Investments'));
      await pumpAndFlush(tester);

      // Navigate to Settings tab
      await tester.tap(find.text('Settings'));
      await pumpAndFlush(tester);

      // Navigate back to Books tab
      await tester.tap(find.text('Books'));
      await pumpAndFlush(tester);

      // Total is intact and fully correct
      expect(find.text(CurrencyService.format(1200.0)), findsNWidgets(2));
    });

    testWidgets('7. Offline transaction operations also update totals immediately', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Explicitly offline
      ConnectivityService.mockStatus = ConnectivityStatus.offline;

      final now = DateTime.now().toIso8601String();
      int bookId = 0;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Offline Ledger',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
        });
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user@test.com', password: 'password'),
        ),
      );
      await pumpAndFlush(tester);

      expect(find.text(CurrencyService.format(0.0)), findsNWidgets(2));

      // Offline add
      await tester.runAsync(() async {
        await ExpenseRepository().addExpense(
          'Offline Cash',
          '450',
          bookId.toString(),
          true,
          null,
          null,
          basicAuth,
        );
      });
      await pumpAndFlush(tester);

      // Immediately updates totals offline
      expect(find.text(CurrencyService.format(450.0)), findsNWidgets(2));
    });

    testWidgets('8. Reopening the app displays the correct persisted totals', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().toIso8601String();
      await tester.runAsync(() async {
        final b1 = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Persisted Book 1',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
        });
        final b2 = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Persisted Book 2',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
        });
        await DatabaseHelper.instance.insertLocalExpense({
          'description': 'Salary',
          'amount': 15000.0,
          'credit': 1,
          'date': now,
          'book_id': b1,
          'created_at': now,
          'updated_at': now,
        });
        await DatabaseHelper.instance.insertLocalExpense({
          'description': 'Rent',
          'amount': 5000.0,
          'credit': 0,
          'date': now,
          'book_id': b2,
          'created_at': now,
          'updated_at': now,
        });
      });

      // Simulate app launch
      await tester.pumpWidget(
        const MaterialApp(
          home: HomePage(
            userId: 1,
            email: 'test@example.com',
            password: 'password123',
          ),
        ),
      );
      await pumpAndFlush(tester);

      // Combined total: 15000 - 5000 = 10000.0
      expect(find.text(CurrencyService.format(10000.0)), findsOneWidget); // Total balance card
      expect(find.text(CurrencyService.format(15000.0)), findsOneWidget); // Book 1 card
      expect(find.text(CurrencyService.format(-5000.0)), findsOneWidget); // Book 2 card
    });
  });
}
