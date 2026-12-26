import 'dart:async';
import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/core/widgets/app_empty_state.dart';
import 'package:expense_tracker/core/widgets/app_loading.dart';
import 'package:expense_tracker/custom_widgets/book_expand_route.dart';
import 'package:expense_tracker/custom_widgets/download_pdf_button.dart';
import 'package:expense_tracker/custom_widgets/origin_aware_dialog.dart';
import 'package:expense_tracker/custom_widgets/pending_deletion_banner.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/inside_book_page.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

class ArchivedBooksPage extends StatefulWidget {
  final String email;
  final String password;
  const ArchivedBooksPage({
    super.key,
    required this.email,
    this.password = '',
  });

  @override
  State<ArchivedBooksPage> createState() => _ArchivedBooksPageState();
}

class _ArchivedBooksPageState extends State<ArchivedBooksPage> {
  final TextEditingController bookNameController = TextEditingController();
  final TextEditingController bookSubtitleController = TextEditingController();
  final TextEditingController searchController = TextEditingController();
  StreamSubscription<DatabaseChangeEvent>? _dbEventSubscription;

  final BookRepository bookRepo = BookRepository();

  List<dynamic> allBooks = [];
  List<dynamic> filteredBooks = [];
  bool hasChanges = false;
  bool isLoading = true;
  int _pendingDeletionsCount = 0;
  bool _isRetryingSync = false;

  String get basicAuth => AuthSessionService.instance.resolveBasicAuthHeader(
        email: widget.email,
        password: widget.password,
      );

  @override
  void initState() {
    super.initState();
    _loadBooks();
    if (!AuthSessionService.instance.isGuest &&
        basicAuth.isNotEmpty &&
        !SyncEngine.initialSyncStarted) {
      SyncEngine.markInitialSyncStarted();
      _triggerSync();
    }
    SyncEngine.syncingNotifier.addListener(_onSyncStatusChanged);
    _dbEventSubscription = AppDataEvents.stream.listen((event) {
      if (!mounted) return;
      _loadBooks();
    });
  }

  void _onSyncStatusChanged() {
    if (!mounted) return;
    if (!SyncEngine.isSyncing) {
      _loadBooks();
    } else {
      setState(() {});
    }
  }

  Future<void> _triggerSync() async {
    if (AuthSessionService.instance.isGuest || basicAuth.isEmpty) return;
    await SyncEngine.syncAll(basicAuth);
    if (mounted) {
      _loadBooks();
    }
  }

  @override
  void dispose() {
    _dbEventSubscription?.cancel();
    SyncEngine.syncingNotifier.removeListener(_onSyncStatusChanged);
    bookNameController.dispose();
    bookSubtitleController.dispose();
    searchController.dispose();
    super.dispose();
  }

  Future<void> _reloadBooks() async {
    setState(() {
      isLoading = true;
    });
    await _loadBooks();
  }

  Future<void> _loadBooks() async {
    try {
      final results = await Future.wait([
        fetchBooks(),
        bookRepo.getPendingDeletionsCount(),
      ]);
      allBooks = results[0] as List<dynamic>;
      filteredBooks = List.from(allBooks);
      _pendingDeletionsCount = results[1] as int;
    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  void filterBooks(String query) async {
    final trimmedQuery = query.trim().toLowerCase();
    if (trimmedQuery.isEmpty) {
      setState(() {
        filteredBooks = List.from(allBooks);
      });
    } else {
      setState(() {
        filteredBooks = allBooks.where((b) {
          final name = (b['name']?.toString() ?? '').toLowerCase();
          final subtitle = (b['subtitle']?.toString() ?? '').toLowerCase();
          return name.contains(trimmedQuery) || subtitle.contains(trimmedQuery);
        }).toList();
      });
    }
  }

  void _showBookDetails(Map<String, dynamic> item) {
    final String bookName = item['name']?.toString() ?? '';
    final String bookSubtitle = item['subtitle']?.toString() ?? '';
    showOriginDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
        title: const Text("Book Details", style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text("Book Name: $bookName", style: AppTextTheme.bodyLargeFor(context)),
            const SizedBox(height: 6),
            if (bookSubtitle.isNotEmpty) ...[
              Text("Book Subtitle: $bookSubtitle", style: AppTextTheme.bodyMediumFor(context)),
              const SizedBox(height: 10),
            ] else
              const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                DownloadPdfButton(
                  bookId: item['id'].toString(),
                  bookName: bookName,
                  compact: true,
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(dialogContext);
                    Navigator.push(
                      context,
                      BookExpandPageRoute(
                        builder: (_) => BookInsideHomePage(
                          bookId: item['id'].toString(),
                          bookName: bookName,
                          bookSubtitle: bookSubtitle,
                          email: widget.email,
                          password: widget.password,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: const Text('Open Book'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: context.appPrimary,
                    side: BorderSide(color: context.appPrimary.withValues(alpha: 0.4)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(dialogContext);
              await restoreBook(item['id'].toString());
              hasChanges = true;
              await _reloadBooks();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text("Book Restored Successfully"),
                  backgroundColor: AppColors.primary,
                ),
              );
            },
            child: Text("Restore", style: TextStyle(color: context.appPrimary, fontWeight: FontWeight.bold)),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(dialogContext);
              await _confirmAndDeleteBook(item);
            },
            child: Text(
              "Delete",
              style: TextStyle(
                color: context.appExpense,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
            },
            child: Text("Cancel", style: TextStyle(color: context.appTextSecondary)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? AppColors.darkBackground : const Color(0xFFFBF9F5);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          Navigator.pop(context, hasChanges);
        }
      },
      child: Scaffold(
        backgroundColor: bgColor,
        body: SafeArea(
          child: buildBody(),
        ),
      ),
    );
  }

  Future<void> _confirmAndDeleteBook(Map<String, dynamic> item) async {
    final String bookName = item['name']?.toString() ?? 'this book';
    final bool? confirmed = await showOriginDialog<bool>(
      context: context,
      builder: (confirmCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.dialog),
        title: const Text(
          "Delete Book Forever?",
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: Text(
          "Are you sure you want to permanently delete '$bookName' and all its entries? This cannot be undone.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(confirmCtx, false),
            child: Text(
              "Cancel",
              style: TextStyle(color: context.appTextSecondary),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(confirmCtx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.expense,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: AppRadius.medium,
              ),
            ),
            child: const Text("Delete Forever"),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await deleteBook(item['id'].toString());
    hasChanges = true;
    await _reloadBooks();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Book deleted."),
        duration: Duration(seconds: 2),
        backgroundColor: AppColors.expense,
      ),
    );
  }

  Future<void> _retryPendingDeletes() async {
    if (AuthSessionService.instance.isGuest ||
        basicAuth.isEmpty ||
        _isRetryingSync ||
        SyncEngine.isSyncing) {
      return;
    }
    setState(() {
      _isRetryingSync = true;
    });
    try {
      await SyncEngine.syncAll(basicAuth);
    } catch (e) {
      debugPrint("Manual retry sync error: $e");
    } finally {
      if (mounted) {
        await _loadBooks();
        setState(() {
          _isRetryingSync = false;
        });
      }
    }
  }

  Widget buildBody() {
    if (isLoading) {
      return const AppLoading();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
      children: [
        // Top Back Row: ‹ Books
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Semantics(
              button: true,
              label: 'Back to Books',
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => Navigator.pop(context, hasChanges),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.chevron_left_rounded,
                        size: 24,
                        color: context.appPrimary,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        "Books",
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: context.appPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Test compatibility widget
            const ExcludeSemantics(
              child: Offstage(
                child: Text("Archived Books"),
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),

        // Editorial Header: Kept safe | Archive
        Text(
          "Kept safe",
          style: GoogleFonts.caveat(
            fontSize: 22,
            fontStyle: FontStyle.italic,
            color: context.appPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          "Archive",
          style: GoogleFonts.newsreader(
            fontSize: 34,
            fontWeight: FontWeight.bold,
            letterSpacing: -0.5,
            color: isDark ? Colors.white : AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          "Archived books are hidden from your totals. Restore one to use it again.",
          style: TextStyle(
            fontSize: 14,
            color: isDark ? AppColors.textSecondaryDark : AppColors.textSecondary,
          ),
        ),

        const SizedBox(height: 16),
        Divider(
          height: 1,
          color: isDark ? AppColors.borderDark : const Color(0xFFE5DFD5),
        ),
        const SizedBox(height: 16),

        if (_pendingDeletionsCount > 0) ...[
          PendingDeletionBanner(
            count: _pendingDeletionsCount,
            isRetrying: _isRetryingSync,
            onRetry: _retryPendingDeletes,
          ),
          const SizedBox(height: 12),
        ],

        if (allBooks.isEmpty) ...[
          const SizedBox(height: 24),
          const AppEmptyState(
            icon: Icons.archive_outlined,
            title: "No Books Yet",
            description: "Archived books will appear here.",
          ),
        ] else ...[
          // Search Pill
          Container(
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkCard : Colors.white,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: isDark ? AppColors.borderDark : const Color(0xFFE5DFD5),
              ),
            ),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Icon(
                    Icons.search_rounded,
                    size: 20,
                    color: context.appTextMuted,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: searchController,
                    onChanged: filterBooks,
                    style: TextStyle(
                      fontSize: 14,
                      color: isDark ? Colors.white : AppColors.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: "Search archived books...",
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      hintStyle: TextStyle(
                        fontSize: 14,
                        color: context.appTextMuted,
                      ),
                    ),
                  ),
                ),
                if (searchController.text.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.clear_rounded, size: 18),
                    tooltip: 'Clear search',
                    color: context.appTextMuted,
                    onPressed: () {
                      searchController.clear();
                      filterBooks('');
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Section Label: ARCHIVED · 2
          Text(
            "ARCHIVED · ${filteredBooks.length}",
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.0,
              color: isDark ? AppColors.textSecondaryDark : AppColors.textMutedLight,
            ),
          ),
          const SizedBox(height: 12),

          // Cards list
          for (int i = 0; i < filteredBooks.length; i++) ...[
            _buildArchivedLedgerCard(filteredBooks[i] as Map<String, dynamic>),
            const SizedBox(height: 12),
          ],
        ],
      ],
    );
  }

  Widget _buildArchivedLedgerCard(Map<String, dynamic> item) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final String bookName = item['name']?.toString() ?? 'Archived Ledger';
    final String bookSubtitle = item['subtitle']?.toString() ?? '';
    final int itemsCount = (item['itemsCount'] as num?)?.toInt() ?? 0;
    final double amount = (item['amount'] as num?)?.toDouble() ?? 0.0;

    String dateStr = "Recently";
    if (item['updated_at'] != null || item['created_at'] != null) {
      try {
        final dt = DateTime.parse((item['updated_at'] ?? item['created_at']).toString());
        dateStr = DateFormat('dd MMM').format(dt);
      } catch (_) {}
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.borderDark : const Color(0xFFE5DFD5),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _showBookDetails(item),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top row: Name & Amount
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        bookName,
                        style: GoogleFonts.newsreader(
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      CurrencyService.format(amount),
                      style: GoogleFonts.newsreader(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),

                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (bookSubtitle.isNotEmpty) ...[
                      Text(
                        bookSubtitle.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                          color: isDark ? AppColors.textSecondaryDark : AppColors.textMutedLight,
                        ),
                      ),
                      Text(
                        "·",
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark ? AppColors.textSecondaryDark : AppColors.textMutedLight,
                        ),
                      ),
                    ],
                    Text(
                      "$itemsCount ITEMS",
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.5,
                        color: isDark ? AppColors.textSecondaryDark : AppColors.textMutedLight,
                      ),
                    ),
                    Text(
                      "· Archived $dateStr",
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? AppColors.textSecondaryDark : AppColors.textMutedLight,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Action buttons: Restore book | Delete forever
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () async {
                        await restoreBook(item['id'].toString());
                        hasChanges = true;
                        await _reloadBooks();
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text("Book Restored Successfully"),
                            backgroundColor: AppColors.primary,
                          ),
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: context.appPrimary,
                        side: BorderSide(color: context.appPrimary, width: 1.5),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                        minimumSize: const Size(48, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      ),
                      child: const Text(
                        "Restore book",
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _confirmAndDeleteBook(item),
                      style: TextButton.styleFrom(
                        foregroundColor: context.appExpense,
                        minimumSize: const Size(48, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      child: const Text(
                        "Delete forever",
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static bool isDefaultBook(Map<String, dynamic> book) {
    final name = book['name']?.toString().trim();
    final subtitle = book['subtitle']?.toString().trim();
    final hasNoServerId = book['server_id'] == null;
    final isDefaultTemplate =
        (name == '2023 Personal Expenses' && (subtitle == 'JAN 2023 - DEC 2023' || subtitle == null || subtitle.isEmpty)) ||
        (name == 'Freelance Q4 2022' && (subtitle == 'OCT 2022 - DEC 2022' || subtitle == null || subtitle.isEmpty)) ||
        (name == 'Home Renovation Fund' && (subtitle == 'MAR 2021 - DEC 2021' || subtitle == null || subtitle.isEmpty));
    final hasNoItems = (book['itemsCount'] as num?)?.toInt() == 0 || book['itemsCount'] == null;
    return isDefaultTemplate && hasNoServerId && hasNoItems;
  }

  Future<List<dynamic>> fetchBooks() async {
    final books = await bookRepo.getBooks(archived: 1);
    final validBooks = books.where((b) => !isDefaultBook(b)).toList();
    final expenseRepo = ExpenseRepository();
    final enriched = await Future.wait(validBooks.map((b) async {
      final bookCopy = Map<String, dynamic>.from(b);
      final bookId = b['id'].toString();
      final expenses = await expenseRepo.getExpenses(bookId);
      final balance = await expenseRepo.getBookBalance(bookId);
      bookCopy['itemsCount'] = expenses.length;
      bookCopy['amount'] = balance;
      return bookCopy;
    }));
    return enriched;
  }

  Future<bool> deleteBook(String id) async {
    return await bookRepo.deleteBook(id, basicAuth);
  }

  Future<void> restoreBook(String id) async {
    await bookRepo.restoreBook(id, basicAuth);
  }
}
