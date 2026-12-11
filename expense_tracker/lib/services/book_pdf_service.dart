import 'dart:io';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/money_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

/// Aggregated financial summary for a book's PDF report.
class BookPdfSummary {
  final double totalIncome;
  final double totalExpenses;
  final double netBalance;
  final int transactionCount;
  final int incomeCount;
  final int expenseCount;

  const BookPdfSummary({
    required this.totalIncome,
    required this.totalExpenses,
    required this.netBalance,
    required this.transactionCount,
    required this.incomeCount,
    required this.expenseCount,
  });
}

/// Normalized transaction row for PDF rendering.
class BookPdfTransaction {
  final String dateText;
  final String description;
  final String category;
  final bool isCredit;
  final String typeLabel;
  final double amount;
  final String formattedAmount;

  const BookPdfTransaction({
    required this.dateText,
    required this.description,
    required this.category,
    required this.isCredit,
    required this.typeLabel,
    required this.amount,
    required this.formattedAmount,
  });
}

/// Complete data payload required to render a book's expense PDF report.
class BookPdfReportData {
  final String bookId;
  final String bookName;
  final String? bookSubtitle;
  final bool isArchived;
  final DateTime generatedAt;
  final String currencySymbol;
  final BookPdfSummary summary;
  final List<BookPdfTransaction> transactions;

  const BookPdfReportData({
    required this.bookId,
    required this.bookName,
    this.bookSubtitle,
    required this.isArchived,
    required this.generatedAt,
    required this.currencySymbol,
    required this.summary,
    required this.transactions,
  });
}

/// Result returned when exporting and saving a book PDF report.
class BookPdfExportResult {
  final String fileName;
  final String savedLocation;
  final Uint8List bytes;
  final bool savedToDownloads;

  const BookPdfExportResult({
    required this.fileName,
    required this.savedLocation,
    required this.bytes,
    required this.savedToDownloads,
  });
}

/// Generates and exports professionally formatted PDF reports for a single book.
class BookPdfService {
  BookPdfService({
    ExpenseRepository? expenseRepository,
    DatabaseHelper? databaseHelper,
  })  : _expenseRepo = expenseRepository ?? ExpenseRepository(),
        _dbHelper = databaseHelper ?? DatabaseHelper.instance;

  static const MethodChannel _pdfChannel = MethodChannel('expense_tracker/pdf');

  /// Optional test hook to override platform save/share behavior in widget tests.
  @visibleForTesting
  static Future<BookPdfExportResult> Function(
    Uint8List bytes,
    String fileName,
  )? testSaveHandler;

  final ExpenseRepository _expenseRepo;
  final DatabaseHelper _dbHelper;

  static const PdfColor _primaryGreen = PdfColor.fromInt(0xFF1E4D38);
  static const PdfColor _incomeGreen = PdfColor.fromInt(0xFF1E6F43);
  static const PdfColor _incomeTint = PdfColor.fromInt(0xFFE8F2EC);
  static const PdfColor _expenseRed = PdfColor.fromInt(0xFFB33927);
  static const PdfColor _expenseTint = PdfColor.fromInt(0xFFFEE2E2);
  static const PdfColor _creamBg = PdfColor.fromInt(0xFFF7F6F1);
  static const PdfColor _zebraBg = PdfColor.fromInt(0xFFFAF9F5);
  static const PdfColor _borderColor = PdfColor.fromInt(0xFFE5E0D5);
  static const PdfColor _textPrimary = PdfColor.fromInt(0xFF141814);
  static const PdfColor _textSecondary = PdfColor.fromInt(0xFF6E736D);

  /// Safely parses a transaction amount from num or String using exact
  /// 2-decimal integer minor-unit rounding (`MoneyUtils`).
  static double parseAmount(dynamic rawAmount) {
    return MoneyUtils.roundToTwoDecimals(rawAmount);
  }

  /// Formats a numeric amount with currency symbol using consistent 2-decimal
  /// minor-unit precision (`#,##0.00`).
  static String formatAmount(num amount, {String? currencySymbol}) {
    final symbol = currencySymbol ?? CurrencyService.symbol;
    final int minor = MoneyUtils.toMinorUnits(amount);
    final bool isNegative = minor < 0;
    final double absVal = MoneyUtils.fromMinorUnits(minor.abs());
    final formattedNum = NumberFormat('#,##0.00').format(absVal);

    return '${isNegative ? '-' : ''}$symbol$formattedNum';
  }

  /// Calculates income, expense, and net totals from raw transaction maps
  /// using exact 2-decimal integer minor-unit arithmetic (`MoneyUtils.rowMinorUnits`)
  /// and the project's [isTransactionCredit] logic so PDF totals always match UI & SQLite.
  static BookPdfSummary calculateSummary(List<dynamic> rawTransactions) {
    int incomeMinor = 0;
    int expensesMinor = 0;
    int incomeCount = 0;
    int expenseCount = 0;

    for (final item in rawTransactions) {
      if (item is! Map) continue;
      final minor = MoneyUtils.rowMinorUnits(item);
      final isCredit = isTransactionCredit(item['credit'] ?? item['isCredit']);
      if (isCredit) {
        incomeMinor += minor;
        incomeCount++;
      } else {
        expensesMinor += minor;
        expenseCount++;
      }
    }

    final income = MoneyUtils.fromMinorUnits(incomeMinor);
    final expenses = MoneyUtils.fromMinorUnits(expensesMinor);
    final netBalance = MoneyUtils.fromMinorUnits(incomeMinor - expensesMinor);

    return BookPdfSummary(
      totalIncome: income,
      totalExpenses: expenses,
      netBalance: netBalance,
      transactionCount: incomeCount + expenseCount,
      incomeCount: incomeCount,
      expenseCount: expenseCount,
    );
  }

  /// Normalizes a raw transaction map into a display-safe [BookPdfTransaction].
  static BookPdfTransaction normalizeTransaction(
    dynamic rawItem, {
    String? currencySymbol,
  }) {
    final Map<dynamic, dynamic> item =
        rawItem is Map ? rawItem : const <dynamic, dynamic>{};

    final rawDescription = item['description']?.toString().trim() ?? '';
    final description =
        rawDescription.isEmpty ? 'Untitled Transaction' : rawDescription;

    String category = 'Uncategorized';
    final nestedCategory = item['category'];
    if (nestedCategory is Map && nestedCategory['name'] != null) {
      final name = nestedCategory['name'].toString().trim();
      if (name.isNotEmpty) category = name;
    } else if (item['category_name'] != null) {
      final name = item['category_name'].toString().trim();
      if (name.isNotEmpty) category = name;
    }

    final isCredit = isTransactionCredit(item['credit'] ?? item['isCredit']);
    final amountMinor = MoneyUtils.rowMinorUnits(item);
    final amount = MoneyUtils.fromMinorUnits(amountMinor);
    final dateText = _formatTransactionDate(item['date']);

    return BookPdfTransaction(
      dateText: dateText,
      description: description,
      category: category,
      isCredit: isCredit,
      typeLabel: isCredit ? 'Income' : 'Expense',
      amount: amount,
      formattedAmount: formatAmount(amount, currencySymbol: currencySymbol),
    );
  }

  static String _formatTransactionDate(dynamic rawDate) {
    if (rawDate == null) return 'Unknown date';
    final str = rawDate.toString().trim();
    if (str.isEmpty) return 'Unknown date';
    final parsed = DateTime.tryParse(str);
    if (parsed == null) return str;
    return DateFormat('dd MMM yyyy\nh:mm a').format(parsed);
  }

  /// Loads the selected book's metadata and ALL of its transactions from storage.
  Future<BookPdfReportData> buildReportData({
    required String bookId,
    required String fallbackBookName,
    String? currencySymbol,
    DateTime? generatedAt,
  }) async {
    final parsedBookId = int.tryParse(bookId.trim());
    if (parsedBookId == null) {
      throw ArgumentError.value(bookId, 'bookId', 'Invalid book identifier.');
    }

    final bookRecord = await _dbHelper.getLocalBookById(parsedBookId);
    if (bookRecord == null) {
      throw StateError(
        'Book $parsedBookId was not found in the active owner scope.',
      );
    }
    final rawExpenses = await _expenseRepo.getExpenses(parsedBookId.toString());

    final resolvedBookName =
        (bookRecord['name']?.toString().trim().isNotEmpty ?? false)
            ? bookRecord['name'].toString().trim()
            : (fallbackBookName.trim().isNotEmpty
                ? fallbackBookName.trim()
                : 'Expense Book');

    final subtitleRaw = bookRecord['subtitle']?.toString().trim();
    final bookSubtitle =
        (subtitleRaw != null && subtitleRaw.isNotEmpty) ? subtitleRaw : null;
    final isArchived =
        bookRecord['archived'] == 1 || bookRecord['archived'] == true;

    final symbol = currencySymbol ?? CurrencyService.symbol;
    final summary = calculateSummary(rawExpenses);
    final transactions = rawExpenses
        .map((tx) => normalizeTransaction(tx, currencySymbol: symbol))
        .toList();

    return BookPdfReportData(
      bookId: parsedBookId.toString(),
      bookName: resolvedBookName,
      bookSubtitle: bookSubtitle,
      isArchived: isArchived,
      generatedAt: generatedAt ?? DateTime.now(),
      currencySymbol: symbol,
      summary: summary,
      transactions: transactions,
    );
  }

  /// Generates the PDF binary document for [data].
  Future<Uint8List> generatePdfBytes(
    BookPdfReportData data, {
    pw.Font? regularFont,
    pw.Font? boldFont,
  }) async {
    final fonts = await _loadFonts(
      regularOverride: regularFont,
      boldOverride: boldFont,
    );

    final doc = pw.Document(
      title: 'Book Expense Report - ${data.bookName}',
      author: 'Apna Hisab',
      creator: 'Apna Hisab',
    );

    final theme = pw.ThemeData.withFont(
      base: fonts.$1,
      bold: fonts.$2,
      fontFallback: [pw.Font.helvetica()],
    );

    final int estimatedMaxPages =
        (data.transactions.length / 12).ceil().clamp(20, 2000);

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(32, 32, 32, 40),
        maxPages: estimatedMaxPages,
        theme: theme,
        header: (context) {
          if (context.pageNumber == 1) return pw.SizedBox();
          return pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 8),
            margin: const pw.EdgeInsets.only(bottom: 10),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: _borderColor, width: 0.7),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Apna Hisab  |  Book Expense Report',
                  style: const pw.TextStyle(
                    fontSize: 9,
                    color: _textSecondary,
                  ),
                ),
                pw.Text(
                  data.bookName,
                  style: pw.TextStyle(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                    color: _primaryGreen,
                  ),
                ),
              ],
            ),
          );
        },
        footer: (context) {
          return pw.Container(
            padding: const pw.EdgeInsets.only(top: 8),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(color: _borderColor, width: 0.7),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Apna Hisab',
                  style: pw.TextStyle(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                    color: _textSecondary,
                  ),
                ),
                pw.Text(
                  'Page ${context.pageNumber} of ${context.pagesCount}',
                  style: const pw.TextStyle(
                    fontSize: 9,
                    color: _textSecondary,
                  ),
                ),
              ],
            ),
          );
        },
        build: (context) => [
          _buildReportHeader(data),
          pw.SizedBox(height: 16),
          _buildSummarySection(data),
          pw.SizedBox(height: 18),
          _buildTransactionsSectionTitle(data),
          pw.SizedBox(height: 8),
          if (data.transactions.isEmpty)
            _buildEmptyTransactionsState()
          else
            _buildTransactionsTable(data.transactions),
        ],
      ),
    );

    return doc.save();
  }

  /// Generates and saves/shares the PDF for the given [bookId].
  Future<BookPdfExportResult> exportBookPdf({
    required String bookId,
    required String fallbackBookName,
  }) async {
    final data = await buildReportData(
      bookId: bookId,
      fallbackBookName: fallbackBookName,
    );
    final bytes = await generatePdfBytes(data);
    final fileName = buildFileName(data.bookName, data.generatedAt);

    if (testSaveHandler != null) {
      return await testSaveHandler!(bytes, fileName);
    }

    return await _saveOrSharePdf(bytes: bytes, fileName: fileName);
  }

  /// Shares PDF bytes via the system share sheet.
  Future<void> sharePdf({
    required Uint8List bytes,
    required String fileName,
  }) async {
    await Printing.sharePdf(bytes: bytes, filename: fileName);
  }

  /// Builds a filesystem-safe PDF file name for a book report.
  static String buildFileName(String bookName, DateTime generatedAt) {
    final sanitized = bookName
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '')
        .replaceAll(RegExp(r'\s+'), '_');
    final safeBook = sanitized.isEmpty ? 'book' : sanitized;
    final timestamp = DateFormat('yyyyMMdd_HHmmss').format(generatedAt);
    return 'ApnaHisab_${safeBook}_$timestamp.pdf';
  }

  Future<BookPdfExportResult> _saveOrSharePdf({
    required Uint8List bytes,
    required String fileName,
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final savedPath = await _pdfChannel.invokeMethod<String>(
          'savePdfToDownloads',
          <String, dynamic>{
            'fileName': fileName,
            'bytes': bytes,
          },
        );
        if (savedPath != null && savedPath.isNotEmpty) {
          return BookPdfExportResult(
            fileName: fileName,
            savedLocation: savedPath,
            bytes: bytes,
            savedToDownloads: true,
          );
        }
      } on PlatformException catch (e) {
        debugPrint('Android native PDF save failed, falling back to share: $e');
      } on MissingPluginException {
        debugPrint('Android PDF channel unavailable, falling back to share.');
      }
    }

    final shared = await Printing.sharePdf(bytes: bytes, filename: fileName);
    if (!shared) {
      throw Exception('Unable to export PDF report.');
    }

    return BookPdfExportResult(
      fileName: fileName,
      savedLocation: fileName,
      bytes: bytes,
      savedToDownloads: false,
    );
  }

  Future<(pw.Font, pw.Font)> _loadFonts({
    pw.Font? regularOverride,
    pw.Font? boldOverride,
  }) async {
    if (regularOverride != null && boldOverride != null) {
      return (regularOverride, boldOverride);
    }

    try {
      final regData =
          await rootBundle.load('assets/google_fonts/Newsreader-Regular.ttf');
      final boldData =
          await rootBundle.load('assets/google_fonts/Newsreader-Bold.ttf');
      return (
        regularOverride ?? pw.Font.ttf(regData),
        boldOverride ?? pw.Font.ttf(boldData),
      );
    } catch (e) {
      debugPrint('Falling back to built-in PDF fonts: $e');
      return (
        regularOverride ?? pw.Font.helvetica(),
        boldOverride ?? pw.Font.helveticaBold(),
      );
    }
  }

  pw.Widget _buildReportHeader(BookPdfReportData data) {
    final generatedStr =
        DateFormat('dd MMM yyyy, h:mm a').format(data.generatedAt);

    return pw.Container(
      padding: const pw.EdgeInsets.all(16),
      decoration: pw.BoxDecoration(
        color: _creamBg,
        borderRadius: pw.BorderRadius.circular(10),
        border: pw.Border.all(color: _borderColor, width: 1),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Text(
                'APNA HISAB',
                style: pw.TextStyle(
                  fontSize: 10,
                  fontWeight: pw.FontWeight.bold,
                  color: _primaryGreen,
                  letterSpacing: 1.4,
                ),
              ),
              if (data.isArchived)
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: pw.BoxDecoration(
                    color: _borderColor,
                    borderRadius: pw.BorderRadius.circular(6),
                  ),
                  child: pw.Text(
                    'ARCHIVED BOOK',
                    style: pw.TextStyle(
                      fontSize: 8,
                      fontWeight: pw.FontWeight.bold,
                      color: _textSecondary,
                    ),
                  ),
                ),
            ],
          ),
          pw.SizedBox(height: 6),
          pw.Text(
            'Book Expense Report',
            style: pw.TextStyle(
              fontSize: 22,
              fontWeight: pw.FontWeight.bold,
              color: _textPrimary,
            ),
          ),
          pw.SizedBox(height: 8),
          pw.Container(height: 0.8, color: _borderColor),
          pw.SizedBox(height: 8),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Book Name',
                      style: const pw.TextStyle(
                        fontSize: 9,
                        color: _textSecondary,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      data.bookName,
                      style: pw.TextStyle(
                        fontSize: 13,
                        fontWeight: pw.FontWeight.bold,
                        color: _textPrimary,
                      ),
                    ),
                    if (data.bookSubtitle != null) ...[
                      pw.SizedBox(height: 2),
                      pw.Text(
                        data.bookSubtitle!,
                        style: const pw.TextStyle(
                          fontSize: 9.5,
                          color: _textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              pw.SizedBox(width: 16),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'Generated On',
                    style: const pw.TextStyle(
                      fontSize: 9,
                      color: _textSecondary,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    generatedStr,
                    style: pw.TextStyle(
                      fontSize: 10.5,
                      fontWeight: pw.FontWeight.bold,
                      color: _textPrimary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  pw.Widget _buildSummarySection(BookPdfReportData data) {
    final summary = data.summary;
    final netColor = summary.netBalance >= 0 ? _incomeGreen : _expenseRed;

    return pw.Row(
      children: [
        pw.Expanded(
          child: _buildSummaryCard(
            label: 'Total Income',
            value: formatAmount(
              summary.totalIncome,
              currencySymbol: data.currencySymbol,
            ),
            subtitle:
                '${summary.incomeCount} ${summary.incomeCount == 1 ? 'entry' : 'entries'}',
            bgColor: _incomeTint,
            borderColor: const PdfColor.fromInt(0xFFA7F3D0),
            valueColor: _incomeGreen,
          ),
        ),
        pw.SizedBox(width: 10),
        pw.Expanded(
          child: _buildSummaryCard(
            label: 'Total Expenses',
            value: formatAmount(
              summary.totalExpenses,
              currencySymbol: data.currencySymbol,
            ),
            subtitle:
                '${summary.expenseCount} ${summary.expenseCount == 1 ? 'entry' : 'entries'}',
            bgColor: _expenseTint,
            borderColor: const PdfColor.fromInt(0xFFFECACA),
            valueColor: _expenseRed,
          ),
        ),
        pw.SizedBox(width: 10),
        pw.Expanded(
          child: _buildSummaryCard(
            label: 'Current Balance',
            value: formatAmount(
              summary.netBalance,
              currencySymbol: data.currencySymbol,
            ),
            subtitle:
                '${summary.transactionCount} total ${summary.transactionCount == 1 ? 'entry' : 'entries'}',
            bgColor: _creamBg,
            borderColor: _borderColor,
            valueColor: netColor,
          ),
        ),
      ],
    );
  }

  pw.Widget _buildSummaryCard({
    required String label,
    required String value,
    required String subtitle,
    required PdfColor bgColor,
    required PdfColor borderColor,
    required PdfColor valueColor,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: pw.BoxDecoration(
        color: bgColor,
        borderRadius: pw.BorderRadius.circular(8),
        border: pw.Border.all(color: borderColor, width: 0.8),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            label,
            style: const pw.TextStyle(
              fontSize: 9,
              color: _textSecondary,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 13.5,
              fontWeight: pw.FontWeight.bold,
              color: valueColor,
            ),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            subtitle,
            style: const pw.TextStyle(
              fontSize: 8,
              color: _textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  pw.Widget _buildTransactionsSectionTitle(BookPdfReportData data) {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          'Transaction Details',
          style: pw.TextStyle(
            fontSize: 13,
            fontWeight: pw.FontWeight.bold,
            color: _textPrimary,
          ),
        ),
        pw.Text(
          '${data.transactions.length} ${data.transactions.length == 1 ? 'transaction' : 'transactions'}',
          style: const pw.TextStyle(
            fontSize: 9.5,
            color: _textSecondary,
          ),
        ),
      ],
    );
  }

  pw.Widget _buildEmptyTransactionsState() {
    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: pw.BoxDecoration(
        color: _creamBg,
        borderRadius: pw.BorderRadius.circular(8),
        border: pw.Border.all(color: _borderColor, width: 0.8),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Text(
            'No transactions recorded in this book yet.',
            style: pw.TextStyle(
              fontSize: 12,
              fontWeight: pw.FontWeight.bold,
              color: _textPrimary,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Income and expense entries added to this book will appear here.',
            style: const pw.TextStyle(
              fontSize: 9.5,
              color: _textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  pw.Widget _buildTransactionsTable(List<BookPdfTransaction> transactions) {
    return pw.Table(
      border: pw.TableBorder.all(color: _borderColor, width: 0.6),
      columnWidths: const {
        0: pw.FixedColumnWidth(76),
        1: pw.FlexColumnWidth(3.0),
        2: pw.FlexColumnWidth(1.5),
        3: pw.FixedColumnWidth(58),
        4: pw.FixedColumnWidth(88),
      },
      defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
      children: [
        pw.TableRow(
          repeat: true,
          decoration: const pw.BoxDecoration(color: _primaryGreen),
          children: [
            _buildHeaderCell('Date'),
            _buildHeaderCell('Description'),
            _buildHeaderCell('Category'),
            _buildHeaderCell('Type', align: pw.TextAlign.center),
            _buildHeaderCell('Amount', align: pw.TextAlign.right),
          ],
        ),
        for (int i = 0; i < transactions.length; i++)
          ..._buildTransactionRows(transactions[i], isEven: i.isEven),
      ],
    );
  }

  pw.Widget _buildHeaderCell(
    String label, {
    pw.TextAlign align = pw.TextAlign.left,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 7),
      child: pw.Text(
        label,
        textAlign: align,
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.white,
        ),
      ),
    );
  }

  List<pw.TableRow> _buildTransactionRows(
    BookPdfTransaction tx, {
    required bool isEven,
  }) {
    const int maxChunkLength = 1500;
    if (tx.description.length <= maxChunkLength) {
      return [
        _buildSingleTransactionRow(
          tx,
          descriptionChunk: tx.description,
          showMetadata: true,
          isEven: isEven,
        ),
      ];
    }

    final List<pw.TableRow> rows = [];
    for (int start = 0; start < tx.description.length; start += maxChunkLength) {
      final end = (start + maxChunkLength < tx.description.length)
          ? start + maxChunkLength
          : tx.description.length;
      rows.add(
        _buildSingleTransactionRow(
          tx,
          descriptionChunk: tx.description.substring(start, end),
          showMetadata: start == 0,
          isEven: isEven,
        ),
      );
    }
    return rows;
  }

  pw.TableRow _buildSingleTransactionRow(
    BookPdfTransaction tx, {
    required String descriptionChunk,
    required bool showMetadata,
    required bool isEven,
  }) {
    final rowBg = isEven ? PdfColors.white : _zebraBg;
    final typeColor = tx.isCredit ? _incomeGreen : _expenseRed;
    final typeBg = tx.isCredit ? _incomeTint : _expenseTint;

    return pw.TableRow(
      decoration: pw.BoxDecoration(color: rowBg),
      children: [
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 6),
          child: pw.Text(
            showMetadata ? tx.dateText : '',
            style: const pw.TextStyle(
              fontSize: 8.5,
              color: _textSecondary,
            ),
          ),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 6),
          child: pw.Text(
            descriptionChunk,
            softWrap: true,
            style: const pw.TextStyle(
              fontSize: 9.5,
              color: _textPrimary,
            ),
          ),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 6),
          child: pw.Text(
            showMetadata ? tx.category : '',
            softWrap: true,
            style: const pw.TextStyle(
              fontSize: 9,
              color: _textSecondary,
            ),
          ),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 6),
          child: showMetadata
              ? pw.Center(
                  child: pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: pw.BoxDecoration(
                      color: typeBg,
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: pw.Text(
                      tx.typeLabel,
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(
                        fontSize: 8,
                        fontWeight: pw.FontWeight.bold,
                        color: typeColor,
                      ),
                    ),
                  ),
                )
              : pw.SizedBox(),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 6),
          child: pw.Text(
            showMetadata ? tx.formattedAmount : '',
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              fontSize: 9.5,
              fontWeight: pw.FontWeight.bold,
              color: typeColor,
            ),
          ),
        ),
      ],
    );
  }
}
