import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/expense_page.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/expense_report.dart';
import 'package:expense_tracker/pages/archived_page.dart';
import 'package:expense_tracker/services/book_pdf_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_helpers.dart';

void main() {
  setupTestDatabase();

  setUp(() async {
    setupTestSharedPreferences();
    await resetTestDatabase();
    BookPdfService.testSaveHandler = null;
  });

  tearDown(() {
    BookPdfService.testSaveHandler = null;
  });

  group('Book PDF Download UI Tests', () {
    testWidgets('ExpensePage shows Download PDF button, loading state, and success message', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().toIso8601String();
      int bookId = 1;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Household Ledger',
          'subtitle': 'Daily expenses',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
        });
        await DatabaseHelper.instance.insertLocalExpense({
          'description': 'Monthly Salary',
          'amount': 25000.50,
          'credit': 1,
          'date': now,
          'book_id': bookId,
          'created_at': now,
          'updated_at': now,
        });
        await DatabaseHelper.instance.insertLocalExpense({
          'description': 'Groceries',
          'amount': 1200.25,
          'credit': 0,
          'date': now,
          'book_id': bookId,
          'created_at': now,
          'updated_at': now,
        });
      });

      final completer = Completer<BookPdfExportResult>();
      Uint8List? exportedBytes;
      String? exportedFileName;

      BookPdfService.testSaveHandler = (bytes, fileName) {
        exportedBytes = bytes;
        exportedFileName = fileName;
        return completer.future;
      };

      await tester.pumpWidget(
        MaterialApp(
          home: ExpensePage(
            bookId: bookId.toString(),
            bookName: 'Household Ledger',
            email: 'user@test.com',
            password: 'password',
          ),
        ),
      );

      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Download PDF'), findsOneWidget);

      await tester.tap(find.text('Download PDF'));
      await tester.pump();

      // Loading indicator is displayed while PDF generation/export is in progress
      expect(find.text('Generating...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsWidgets);

      // Pump frames & runAsync until PDF bytes reach testSaveHandler
      for (int i = 0; i < 30 && exportedBytes == null; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(exportedBytes, isNotNull);
      expect(ascii.decode(exportedBytes!.sublist(0, 5)), '%PDF-');
      expect(exportedFileName, contains('Household_Ledger'));

      completer.complete(
        BookPdfExportResult(
          fileName: exportedFileName!,
          savedLocation: 'Downloads/$exportedFileName',
          bytes: exportedBytes!,
          savedToDownloads: true,
        ),
      );

      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Download PDF'), findsOneWidget);
      expect(
        find.text('PDF saved to Downloads ($exportedFileName)'),
        findsOneWidget,
      );
    });

    testWidgets('ExpensePage shows error message when PDF export fails', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now().toIso8601String();
      int bookId = 1;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Failing Export Book',
          'created_at': now,
          'updated_at': now,
        });
      });

      BookPdfService.testSaveHandler = (bytes, fileName) async {
        throw Exception('Storage unavailable');
      };

      await tester.pumpWidget(
        MaterialApp(
          home: ExpensePage(
            bookId: bookId.toString(),
            bookName: 'Failing Export Book',
            email: 'user@test.com',
            password: 'password',
          ),
        ),
      );

      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      await tester.tap(find.text('Download PDF'));
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(
        find.text('Failed to generate PDF report. Please try again.'),
        findsOneWidget,
      );
      expect(find.text('Download PDF'), findsOneWidget);
    });

    testWidgets('ExpenseReport shows Download PDF button', (WidgetTester tester) async {
      final now = DateTime.now().toIso8601String();
      int bookId = 1;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Report Export Book',
          'created_at': now,
          'updated_at': now,
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ExpenseReport(
            bookId: bookId.toString(),
            bookName: 'Report Export Book',
            email: 'user@test.com',
            password: 'password',
          ),
        ),
      );

      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Download PDF'), findsOneWidget);
    });

    testWidgets('ArchivedBooksPage allows downloading PDF for an archived book', (WidgetTester tester) async {
      final now = DateTime.now().toIso8601String();
      int archivedBookId = 1;
      await tester.runAsync(() async {
        archivedBookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Archived Tax Book',
          'subtitle': '2025',
          'archived': 1,
          'created_at': now,
          'updated_at': now,
        });
        await DatabaseHelper.instance.insertLocalExpense({
          'description': 'Tax Refund',
          'amount': 800.50,
          'credit': 1,
          'date': now,
          'book_id': archivedBookId,
          'created_at': now,
          'updated_at': now,
        });
      });

      Uint8List? exportedBytes;
      String? exportedFileName;
      BookPdfService.testSaveHandler = (bytes, fileName) async {
        exportedBytes = bytes;
        exportedFileName = fileName;
        return BookPdfExportResult(
          fileName: fileName,
          savedLocation: 'Downloads/$fileName',
          bytes: bytes,
          savedToDownloads: true,
        );
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: ArchivedBooksPage(
            email: 'user@test.com',
            password: 'password',
          ),
        ),
      );

      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      await tester.tap(find.text('Archived Tax Book'));
      await tester.pumpAndSettle();

      expect(find.text('Book Details'), findsOneWidget);
      expect(find.text('Download PDF'), findsOneWidget);
      expect(find.text('Open Book'), findsOneWidget);

      await tester.tap(find.text('Download PDF'));
      for (int i = 0; i < 12; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(exportedBytes, isNotNull);
      expect(ascii.decode(exportedBytes!.sublist(0, 5)), '%PDF-');
      expect(exportedFileName, contains('Archived_Tax_Book'));
      expect(
        find.text('PDF saved to Downloads ($exportedFileName)'),
        findsOneWidget,
      );
    });
  });
}
