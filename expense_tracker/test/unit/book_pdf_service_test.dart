import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/services/book_pdf_service.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;

import '../helpers/test_helpers.dart';

/// Decodes PDF stream blocks (supporting FlateDecode/zlib and raw ASCII)
/// and extracts rendered text tokens for unit test assertions.
String extractPdfContentStreams(Uint8List pdfBytes) {
  final rawLatin1 = latin1.decode(pdfBytes);
  final rawStreams = StringBuffer();
  final streamRegex = RegExp(r'stream\r?\n([\s\S]*?)\r?\nendstream');

  for (final match in streamRegex.allMatches(rawLatin1)) {
    final streamLatin1 = match.group(1);
    if (streamLatin1 == null) continue;
    final rawStreamBytes = latin1.encode(streamLatin1);
    try {
      final decoded = zlib.decode(rawStreamBytes);
      rawStreams.writeln(latin1.decode(decoded, allowInvalid: true));
    } catch (_) {
      rawStreams.writeln(streamLatin1);
    }
  }

  // Extract PDF text operator strings like [(Word)]TJ
  final tokenRegex = RegExp(r'\[\((.*?)\)\]TJ');
  final tokens = <String>[];
  for (final m in tokenRegex.allMatches(rawStreams.toString())) {
    final text = m.group(1);
    if (text != null && text.isNotEmpty) {
      tokens.add(text.replaceAll(r'\(', '(').replaceAll(r'\)', ')').replaceAll(r'\\', r'\'));
    }
  }
  return tokens.join(' ');
}

int countPdfPages(Uint8List pdfBytes) {
  final rawLatin1 = latin1.decode(pdfBytes);
  return RegExp(r'/Type\s*/Page(?!s)\b').allMatches(rawLatin1).length;
}

void main() {
  setupTestDatabase();

  late BookPdfService pdfService;

  setUp(() async {
    setupTestSharedPreferences();
    await resetTestDatabase();
    CurrencyService.currencyNotifier.value = 'INR (₹)';
    pdfService = BookPdfService();
  });

  group('BookPdfService Calculations & Formatting', () {
    test('rounds and formats amounts consistently using 2-decimal minor-unit precision', () {
      expect(BookPdfService.formatAmount(100, currencySymbol: '₹'), '₹100.00');
      expect(BookPdfService.formatAmount(1234.5, currencySymbol: '₹'), '₹1,234.50');
      expect(BookPdfService.formatAmount(99.75, currencySymbol: '₹'), '₹99.75');
      expect(BookPdfService.formatAmount(12.345, currencySymbol: '₹'), '₹12.35');
      expect(BookPdfService.formatAmount(12.344, currencySymbol: '₹'), '₹12.34');
      expect(BookPdfService.formatAmount(-45.25, currencySymbol: '₹'), '-₹45.25');
      expect(BookPdfService.formatAmount(10.5, currencySymbol: '\$'), '\$10.50');
    });

    test('calculates totals using isTransactionCredit and MoneyUtils minor units accurately', () {
      final summary = BookPdfService.calculateSummary([
        {'amount': 5000.50, 'credit': 1},
        {'amount': '1250.25', 'credit': true},
        {'amount': 250.00, 'isCredit': 'income'},
        {'amount': 1100.40, 'credit': 0},
        {'amount': 399.60, 'credit': false},
        {'amount': '100.125', 'credit': null},
      ]);

      expect(summary.totalIncome, 6500.75);
      expect(summary.totalExpenses, 1600.13);
      expect(summary.netBalance, 4900.62);
      expect(summary.incomeCount, 3);
      expect(summary.expenseCount, 3);
      expect(summary.transactionCount, 6);
    });
  });

  group('BookPdfService Data Fetching & Isolation', () {
    test('fetches only transactions for the selected book', () async {
      final now = DateTime(2026, 12, 8, 10, 30).toIso8601String();
      final db = DatabaseHelper.instance;

      final bookAId = await db.insertLocalBook({
        'name': 'Book Alpha',
        'subtitle': 'Personal',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
      });
      final bookBId = await db.insertLocalBook({
        'name': 'Book Beta',
        'subtitle': 'Business',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
      });

      final cat = await db.getOrCreateCategoryByName('Salary');
      final foodCat = await db.getOrCreateCategoryByName('Food');

      await db.insertLocalExpense({
        'description': 'Alpha Salary',
        'amount': 2500.75,
        'credit': 1,
        'date': now,
        'book_id': bookAId,
        'category_id': cat['id'],
        'created_at': now,
        'updated_at': now,
      });
      await db.insertLocalExpense({
        'description': 'Alpha Lunch',
        'amount': 350.25,
        'credit': 0,
        'date': now,
        'book_id': bookAId,
        'category_id': foodCat['id'],
        'created_at': now,
        'updated_at': now,
      });
      await db.insertLocalExpense({
        'description': 'Beta Expense Should Not Appear',
        'amount': 9999.00,
        'credit': 0,
        'date': now,
        'book_id': bookBId,
        'category_id': foodCat['id'],
        'created_at': now,
        'updated_at': now,
      });

      final data = await pdfService.buildReportData(
        bookId: bookAId.toString(),
        fallbackBookName: 'Fallback',
      );

      expect(data.bookName, 'Book Alpha');
      expect(data.transactions.length, 2);
      expect(
        data.transactions.map((t) => t.description),
        containsAll(['Alpha Salary', 'Alpha Lunch']),
      );
      expect(
        data.transactions.any((t) => t.description.contains('Beta')),
        isFalse,
      );
      expect(data.summary.totalIncome, closeTo(2500.75, 1e-6));
      expect(data.summary.totalExpenses, closeTo(350.25, 1e-6));
      expect(data.summary.netBalance, closeTo(2150.50, 1e-6));
    });

    test('supports archived books and includes all archived book transactions', () async {
      final now = DateTime(2025, 11, 20, 14, 0).toIso8601String();
      final db = DatabaseHelper.instance;

      final archivedBookId = await db.insertLocalBook({
        'name': 'Archived 2025 Ledger',
        'subtitle': 'Old Records',
        'archived': 1,
        'created_at': now,
        'updated_at': now,
      });

      await db.insertLocalExpense({
        'description': 'Archived Refund',
        'amount': 1200.50,
        'credit': 1,
        'date': now,
        'book_id': archivedBookId,
        'created_at': now,
        'updated_at': now,
      });
      await db.insertLocalExpense({
        'description': 'Archived Electricity Bill',
        'amount': 450.25,
        'credit': 0,
        'date': now,
        'book_id': archivedBookId,
        'created_at': now,
        'updated_at': now,
      });

      final data = await pdfService.buildReportData(
        bookId: archivedBookId.toString(),
        fallbackBookName: 'Archived 2025 Ledger',
      );

      expect(data.isArchived, isTrue);
      expect(data.bookName, 'Archived 2025 Ledger');
      expect(data.transactions.length, 2);
      expect(data.summary.totalIncome, closeTo(1200.50, 1e-6));
      expect(data.summary.totalExpenses, closeTo(450.25, 1e-6));
      expect(data.summary.netBalance, closeTo(750.25, 1e-6));
    });

    test('throws ArgumentError for invalid bookId', () async {
      expect(
        () => pdfService.buildReportData(
          bookId: 'not-an-id',
          fallbackBookName: 'Invalid',
        ),
        throwsArgumentError,
      );
    });
  });

  group('BookPdfService PDF Binary Generation', () {
    test('generates valid PDF with Newsreader fonts and Rupee symbol', () async {
      final now = DateTime(2026, 12, 8, 17, 30);
      final data = BookPdfReportData(
        bookId: '1',
        bookName: 'Household Budget',
        bookSubtitle: 'Monthly',
        isArchived: false,
        generatedAt: now,
        currencySymbol: '₹',
        summary: const BookPdfSummary(
          totalIncome: 5000.75,
          totalExpenses: 1234.50,
          netBalance: 3766.25,
          transactionCount: 2,
          incomeCount: 1,
          expenseCount: 1,
        ),
        transactions: [
          BookPdfTransaction(
            dateText: '08 Dec 2026\n10:00 AM',
            description: 'Freelance Payment',
            category: 'Income',
            isCredit: true,
            typeLabel: 'Income',
            amount: 5000.75,
            formattedAmount: BookPdfService.formatAmount(5000.75, currencySymbol: '₹'),
          ),
          BookPdfTransaction(
            dateText: '08 Dec 2026\n5:30 PM',
            description: 'Grocery Shopping',
            category: 'Food',
            isCredit: false,
            typeLabel: 'Expense',
            amount: 1234.50,
            formattedAmount: BookPdfService.formatAmount(1234.50, currencySymbol: '₹'),
          ),
        ],
      );

      final bytes = await pdfService.generatePdfBytes(data);
      expect(bytes, isNotEmpty);
      expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
      expect(ascii.decode(bytes.sublist(bytes.length - 10)), contains('%%EOF'));
      expect(countPdfPages(bytes), 1);
    });

    test('includes header, financial summary, transactions, decimals, and footer in generated PDF', () async {
      final now = DateTime(2026, 12, 8, 17, 30);
      final data = BookPdfReportData(
        bookId: '1',
        bookName: 'Travel Fund',
        isArchived: false,
        generatedAt: now,
        currencySymbol: 'USD ',
        summary: const BookPdfSummary(
          totalIncome: 1500.25,
          totalExpenses: 345.67,
          netBalance: 1154.58,
          transactionCount: 2,
          incomeCount: 1,
          expenseCount: 1,
        ),
        transactions: [
          BookPdfTransaction(
            dateText: '08 Dec 2026',
            description: 'Client Bonus',
            category: 'Salary',
            isCredit: true,
            typeLabel: 'Income',
            amount: 1500.25,
            formattedAmount: BookPdfService.formatAmount(1500.25, currencySymbol: 'USD '),
          ),
          BookPdfTransaction(
            dateText: '08 Dec 2026',
            description: 'Train Ticket',
            category: 'Travel',
            isCredit: false,
            typeLabel: 'Expense',
            amount: 345.67,
            formattedAmount: BookPdfService.formatAmount(345.67, currencySymbol: 'USD '),
          ),
        ],
      );

      final bytes = await pdfService.generatePdfBytes(
        data,
        regularFont: pw.Font.helvetica(),
        boldFont: pw.Font.helveticaBold(),
      );

      final content = extractPdfContentStreams(bytes);
      expect(content, contains('APNA HISAB'));
      expect(content, contains('Book Expense Report'));
      expect(content, contains('Travel Fund'));
      expect(content, contains('Total Income'));
      expect(content, contains('Total Expenses'));
      expect(content, contains('Current Balance'));
      expect(content, contains('USD 1,500.25'));
      expect(content, contains('USD 345.67'));
      expect(content, contains('USD 1,154.58'));
      expect(content, contains('Client Bonus'));
      expect(content, contains('Train Ticket'));
      expect(content, contains('Income'));
      expect(content, contains('Expense'));
      expect(content, contains('Apna Hisab'));
      expect(content, contains('Page 1 of 1'));
    });

    test('generates PDF gracefully when book has no transactions', () async {
      final data = BookPdfReportData(
        bookId: '1',
        bookName: 'Empty Ledger',
        isArchived: false,
        generatedAt: DateTime(2026, 12, 8, 9, 0),
        currencySymbol: 'USD ',
        summary: const BookPdfSummary(
          totalIncome: 0,
          totalExpenses: 0,
          netBalance: 0,
          transactionCount: 0,
          incomeCount: 0,
          expenseCount: 0,
        ),
        transactions: const [],
      );

      final bytes = await pdfService.generatePdfBytes(
        data,
        regularFont: pw.Font.helvetica(),
        boldFont: pw.Font.helveticaBold(),
      );

      expect(countPdfPages(bytes), 1);
      final content = extractPdfContentStreams(bytes);
      expect(content, contains('Empty Ledger'));
      expect(content, contains('No transactions recorded in this book yet.'));
      expect(content, contains('USD 0.00'));
    });

    test('spans multiple pages with repeated table headers and page numbers for large lists', () async {
      final transactions = List.generate(90, (index) {
        final isCredit = index % 3 == 0;
        final amount = 10.25 + index;
        return BookPdfTransaction(
          dateText: '08 Dec 2026\n12:00 PM',
          description: 'Transaction Entry #$index with detailed note',
          category: isCredit ? 'Salary' : 'Utilities',
          isCredit: isCredit,
          typeLabel: isCredit ? 'Income' : 'Expense',
          amount: amount,
          formattedAmount: BookPdfService.formatAmount(amount, currencySymbol: 'USD '),
        );
      });

      final data = BookPdfReportData(
        bookId: '2',
        bookName: 'Annual Ledger',
        isArchived: false,
        generatedAt: DateTime(2026, 12, 8, 18, 0),
        currencySymbol: 'USD ',
        summary: const BookPdfSummary(
          totalIncome: 1500.00,
          totalExpenses: 3000.00,
          netBalance: -1500.00,
          transactionCount: 90,
          incomeCount: 30,
          expenseCount: 60,
        ),
        transactions: transactions,
      );

      final bytes = await pdfService.generatePdfBytes(
        data,
        regularFont: pw.Font.helvetica(),
        boldFont: pw.Font.helveticaBold(),
      );

      final pageCount = countPdfPages(bytes);
      expect(pageCount, greaterThan(1));

      final content = extractPdfContentStreams(bytes);
      // Table header 'Description' is repeated across every page
      expect('Description'.allMatches(content).length, greaterThanOrEqualTo(pageCount));
      expect(content, contains('Page 1 of $pageCount'));
      expect(content, contains('Page $pageCount of $pageCount'));
    });

    test('handles missing fields, malformed dates, and ultra-long descriptions safely', () async {
      final veryLongDescription = List.filled(250, 'Very long expense description note ').join();
      final normalizedMissing = BookPdfService.normalizeTransaction({
        'description': null,
        'amount': null,
        'credit': null,
        'date': 'not-a-date',
        'category': null,
      }, currencySymbol: 'USD ');

      expect(normalizedMissing.description, 'Untitled Transaction');
      expect(normalizedMissing.category, 'Uncategorized');
      expect(normalizedMissing.typeLabel, 'Expense');
      expect(normalizedMissing.formattedAmount, 'USD 0.00');
      expect(normalizedMissing.dateText, 'not-a-date');

      final normalizedLong = BookPdfService.normalizeTransaction({
        'description': veryLongDescription,
        'amount': '42.125',
        'credit': 1,
        'date': null,
      }, currencySymbol: 'USD ');

      final data = BookPdfReportData(
        bookId: '3',
        bookName: 'Edge Case Book',
        isArchived: false,
        generatedAt: DateTime(2026, 12, 8),
        currencySymbol: 'USD ',
        summary: const BookPdfSummary(
          totalIncome: 42.125,
          totalExpenses: 0,
          netBalance: 42.125,
          transactionCount: 2,
          incomeCount: 1,
          expenseCount: 1,
        ),
        transactions: [normalizedMissing, normalizedLong],
      );

      final bytes = await pdfService.generatePdfBytes(
        data,
        regularFont: pw.Font.helvetica(),
        boldFont: pw.Font.helveticaBold(),
      );

      expect(bytes, isNotEmpty);
      expect(countPdfPages(bytes), greaterThanOrEqualTo(1));
    });
  });
}
