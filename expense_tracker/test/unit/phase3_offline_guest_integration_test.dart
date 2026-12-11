import 'dart:convert';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/book_pdf_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_helpers.dart';

class RecordingHttpClient extends http.BaseClient {
  final List<({String method, String path, String? auth, String body})> requests = [];
  final Future<http.StreamedResponse> Function(http.BaseRequest request, String body)? handler;

  RecordingHttpClient({this.handler});

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bytes = await request.finalize().toBytes();
    final bodyStr = utf8.decode(bytes);
    final auth = request.headers['Authorization'] ?? request.headers['authorization'];
    requests.add((
      method: request.method,
      path: request.url.path,
      auth: auth,
      body: bodyStr,
    ));

    if (handler != null) {
      return handler!(request, bodyStr);
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode('[]')),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

void main() {
  setupTestDatabase();

  late DatabaseHelper dbHelper;

  setUp(() async {
    setupTestSharedPreferences();
    await resetTestDatabase();
    SyncEngine.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.offline;
  });

  tearDown(() {
    SyncEngine.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.offline;
  });

  group('Phase 3 Guest Offline Mode & Cloud Isolation', () {
    test('2 & 3. Guest CRUD for books, expenses, and investments works offline with exact MoneyUtils precision', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      dbHelper = DatabaseHelper.instance;

      final spyClient = RecordingHttpClient();
      final bookRepo = BookRepository(client: spyClient);
      final categoryRepo = CategoryRepository(client: spyClient);
      final expenseRepo = ExpenseRepository(client: spyClient);
      final investmentRepo = InvestmentRepository(client: spyClient);

      // Even if device is online, guest operations must make ZERO API calls
      ConnectivityService.mockStatus = ConnectivityStatus.wifi;

      await categoryRepo.addCategory('Coffee', 'Food', '');
      final cats = await categoryRepo.getCategories();
      final coffeeCat = cats.firstWhere((c) => c['name'] == 'Coffee');
      expect(coffeeCat['owner_scope'], AuthSessionService.guestOwnerScope);

      await bookRepo.addBook('Guest Wallet', 'Daily cash', '');
      final books = await bookRepo.getBooks(archived: 0);
      expect(books, hasLength(1));
      final bookId = books.first['id'].toString();
      expect(books.first['owner_scope'], AuthSessionService.guestOwnerScope);

      // Add income + expenses with classic floating-point edge values (0.10 + 0.20)
      await expenseRepo.addExpense('Salary Bonus', '100.50', bookId, true, coffeeCat['id'].toString(), 'Coffee', '');
      await expenseRepo.addExpense('Espresso 1', '0.10', bookId, false, coffeeCat['id'].toString(), 'Coffee', '');
      await expenseRepo.addExpense('Espresso 2', '0.20', bookId, false, coffeeCat['id'].toString(), 'Coffee', '');

      var expenses = await expenseRepo.getExpenses(bookId);
      expect(expenses, hasLength(3));
      expect(await expenseRepo.getBookBalance(bookId), 100.20);

      // Edit an expense
      final exp1 = expenses.firstWhere((e) => e['description'] == 'Espresso 1');
      await expenseRepo.updateExpense(exp1['id'].toString(), 'Double Espresso', '5.20', false, coffeeCat['id'].toString(), '');
      expect(await expenseRepo.getBookBalance(bookId), 95.10);

      // Delete an expense
      final exp2 = expenses.firstWhere((e) => e['description'] == 'Espresso 2');
      await expenseRepo.deleteExpense(exp2['id'].toString(), '');
      expenses = await expenseRepo.getExpenses(bookId);
      expect(expenses, hasLength(2));
      expect(await expenseRepo.getBookBalance(bookId), 95.30);

      // Investments CRUD
      await investmentRepo.addInvestment('Guest Nifty 50', 1000.10, '');
      await investmentRepo.addInvestment('Guest Gold', 250.20, '');
      var investments = await investmentRepo.getInvestments();
      expect(investments, hasLength(2));
      expect(investments.every((i) => i['owner_scope'] == 'guest'), isTrue);

      final nifty = investments.firstWhere((i) => i['description'] == 'Guest Nifty 50');
      await investmentRepo.updateInvestment(nifty['id'].toString(), 'Guest Nifty 50 Updated', 1500.75, '');
      investments = await investmentRepo.getInvestments();
      expect(
        investments.firstWhere((i) => i['id'] == nifty['id'])['amount'],
        1500.75,
      );

      expect(spyClient.requests, isEmpty);
      expect(await dbHelper.getPendingDeletes(ownerScope: 'guest'), isEmpty);
    });

    test('7 & 8. Guest operations never call backend APIs, never trigger SyncEngine, and never enter pending_sync', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      dbHelper = DatabaseHelper.instance;
      ConnectivityService.mockStatus = ConnectivityStatus.wifi;

      final spyClient = RecordingHttpClient();
      final bookRepo = BookRepository(client: spyClient);

      await bookRepo.addBook('Online Guest Book', 'Should stay local', 'Basic Og==');
      final guestBook = (await bookRepo.getBooks(archived: 0)).first;
      final idStr = guestBook['id'].toString();

      await bookRepo.updateBook(idStr, 'Renamed Guest Book', 'Sub', 'Basic Og==');
      await bookRepo.archiveBook(idStr, 'Basic Og==');
      await bookRepo.restoreBook(idStr, 'Basic Og==');
      await bookRepo.deleteBook(idStr, 'Basic Og==');

      // Calling SyncEngine even with bogus/empty auth must be a no-op in Guest Mode
      await SyncEngine.syncAll('', client: spyClient);
      await SyncEngine.syncAll('Basic Og==', client: spyClient);

      expect(spyClient.requests, isEmpty);
      expect(await dbHelper.getPendingDeletes(ownerScope: 'guest'), isEmpty);
      expect(
        () => dbHelper.logPendingDelete('books', 999, ownerScope: 'guest'),
        throwsStateError,
      );
    });
  });

  group('Phase 3 Multi-Scope & Multi-Account Isolation', () {
    test('4 & 5. Guest data never leaks into authenticated accounts, and User A cannot access User B local records', () async {
      final prefs = await SharedPreferences.getInstance();
      dbHelper = DatabaseHelper.instance;
      final bookRepo = BookRepository();
      final expenseRepo = ExpenseRepository();
      final investmentRepo = InvestmentRepository();
      final categoryRepo = CategoryRepository();

      // 1. Create Guest data
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      await categoryRepo.addCategory('GuestCat', 'Food', '');
      await bookRepo.addBook('Guest Secret Book', 'Local', '');
      final guestBookId = (await bookRepo.getBooks(archived: 0)).first['id'] as int;
      await expenseRepo.addExpense('Guest Expense', '42.50', guestBookId.toString(), false, null, null, '');
      await investmentRepo.addInvestment('Guest Inv', 300.0, '');

      // 2. Log in as User A (id = 10)
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 10,
        email: 'usera@example.com',
        password: 'pwA',
        prefs: prefs,
      );
      expect(await bookRepo.getBooks(archived: 0), isEmpty);
      expect(await investmentRepo.getInvestments(), isEmpty);
      expect(await expenseRepo.getTotalBalance(), 0.0);

      // Cross-scope ID lookups/mutations fail closed
      expect(await dbHelper.getLocalBookById(guestBookId), isNull);
      expect(await dbHelper.updateLocalBook(guestBookId, {'name': 'Hacked'}), 0);
      expect(await dbHelper.deleteLocalBook(guestBookId), 0);
      expect(await dbHelper.getBookBalance(guestBookId), 0.0);
      expect(
        () => dbHelper.insertLocalExpense({
          'description': 'Cross-scope child',
          'amount': 10.0,
          'credit': 0,
          'date': DateTime.now().toIso8601String(),
          'book_id': guestBookId,
          'created_at': DateTime.now().toIso8601String(),
          'updated_at': DateTime.now().toIso8601String(),
        }),
        throwsStateError,
      );

      // Create User A data
      await categoryRepo.addCategory('UserACat', 'Shopping', AuthSessionService.instance.basicAuthHeader);
      await bookRepo.addBook('User A Book', 'A', AuthSessionService.instance.basicAuthHeader);
      final userABookId = (await bookRepo.getBooks(archived: 0)).first['id'] as int;
      await expenseRepo.addExpense('User A Spend', '120.75', userABookId.toString(), false, null, null, AuthSessionService.instance.basicAuthHeader);
      await investmentRepo.addInvestment('User A Bond', 900.0, AuthSessionService.instance.basicAuthHeader);

      // 3. Switch to User B (id = 20)
      await AuthSessionService.instance.clearSession(prefs: prefs);
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 20,
        email: 'userb@example.com',
        password: 'pwB',
        prefs: prefs,
      );
      expect(await bookRepo.getBooks(archived: 0), isEmpty);
      expect(await investmentRepo.getInvestments(), isEmpty);
      expect(await dbHelper.getLocalBookById(userABookId), isNull);
      expect(await dbHelper.getLocalBookById(guestBookId), isNull);

      await bookRepo.addBook('User B Book', 'B', AuthSessionService.instance.basicAuthHeader);
      final userBBooks = await bookRepo.getBooks(archived: 0);
      expect(userBBooks, hasLength(1));
      expect(userBBooks.first['name'], 'User B Book');

      // 4. Guest data still preserved intact when returning to Guest Mode
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      final guestBooksAgain = await bookRepo.getBooks(archived: 0);
      expect(guestBooksAgain, hasLength(1));
      expect(guestBooksAgain.first['name'], 'Guest Secret Book');
      expect(await expenseRepo.getBookBalance(guestBookId.toString()), -42.50);
    });

    test('9 & 10. Authenticated sync works strictly within active user scope, preserves pending_sync across account switches, and keeps guest & legacy_unresolved untouched', () async {
      final prefs = await SharedPreferences.getInstance();
      dbHelper = DatabaseHelper.instance;
      ConnectivityService.mockStatus = ConnectivityStatus.wifi;

      // 1. Seed Guest book & legacy_unresolved book
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      final guestBookId = await dbHelper.insertLocalBook({
        'name': 'Guest Local',
        'archived': 0,
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
        'synced': 0,
      });

      final legacyBookId = await dbHelper.insertLocalBook({
        'name': 'Legacy Local',
        'archived': 0,
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
        'synced': 0,
      }, ownerScope: AuthSessionService.legacyUnresolvedScope);

      // 2. Seed User 1 (active) unsynced book + User 1 offline pending delete
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 1,
        email: 'user1@example.com',
        password: 'pw1',
        prefs: prefs,
      );
      final user1Auth = AuthSessionService.instance.basicAuthHeader;
      final user1BookId = await dbHelper.insertLocalBook({
        'name': 'User 1 Offline Book',
        'subtitle': 'Sync me',
        'archived': 0,
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
        'synced': 0,
      });
      await dbHelper.logPendingDelete('books', 501, ownerScope: 'user:1');

      // 3. Seed User 2 offline pending delete
      await dbHelper.insertLocalBook({
        'name': 'User 2 Offline Book',
        'subtitle': 'Stay isolated',
        'archived': 0,
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
        'synced': 0,
      }, ownerScope: 'user:2');
      await dbHelper.logPendingDelete('books', 602, ownerScope: 'user:2');

      // Mock backend client for User 1 sync
      final recorder = RecordingHttpClient(handler: (request, bodyStr) async {
        final path = request.url.path;
        if (request.method == 'DELETE' && path.endsWith('/books/delete/501')) {
          return http.StreamedResponse(Stream.value(utf8.encode('')), 200);
        }
        if (request.method == 'DELETE' && path.endsWith('/books/delete/602')) {
          fail('User 2 pending deletion must NEVER be sent during User 1 sync!');
        }
        if (path.endsWith('/categories/readAll')) {
          return http.StreamedResponse(Stream.value(utf8.encode('[]')), 200);
        }
        if (path.endsWith('/books/readAll')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode([
              {'id': 1001, 'name': 'Cloud Book 1', 'subtitle': 'From server', 'archived': false},
            ]))),
            200,
          );
        }
        if (path.endsWith('/books/readAllArchived') || path.endsWith('/books/archived')) {
          return http.StreamedResponse(Stream.value(utf8.encode('[]')), 200);
        }
        if (path.endsWith('/books/create') && request.method == 'POST') {
          final decoded = jsonDecode(bodyStr) as Map<String, dynamic>;
          expect(decoded['name'], 'User 1 Offline Book');
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'id': 1002,
              'name': decoded['name'],
              'subtitle': decoded['subtitle'],
              'archived': false,
            }))),
            201,
          );
        }
        if (path.endsWith('/expenses/readAll') || path.endsWith('/investments/readAll')) {
          return http.StreamedResponse(Stream.value(utf8.encode('[]')), 200);
        }
        return http.StreamedResponse(Stream.value(utf8.encode('[]')), 200);
      });

      await SyncEngine.syncAll(user1Auth, client: recorder);

      // User 1 pending delete flushed & books synced
      expect(await dbHelper.getPendingDeletes(ownerScope: 'user:1'), isEmpty);
      final user1Books = await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:1');
      expect(user1Books.map((b) => b['name']), containsAll(['Cloud Book 1', 'User 1 Offline Book']));
      final uploadedBook = await dbHelper.getLocalBookById(user1BookId, ownerScope: 'user:1');
      expect(uploadedBook!['server_id'], 1002);
      expect(uploadedBook['synced'], 1);

      // User 2 pending delete & unsynced book untouched
      final user2Pending = await dbHelper.getPendingDeletes(ownerScope: 'user:2');
      expect(user2Pending, hasLength(1));
      expect(user2Pending.first['server_id'], 602);
      final user2Books = await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:2');
      expect(user2Books.single['server_id'], isNull);

      // Guest and legacy_unresolved records completely untouched
      final guestBook = await dbHelper.getLocalBookById(guestBookId, ownerScope: 'guest');
      expect(guestBook!['server_id'], isNull);
      final legacyBook = await dbHelper.getLocalBookById(legacyBookId, ownerScope: 'legacy_unresolved');
      expect(legacyBook!['server_id'], isNull);
    });

    test('10b. HTTP 401/403 authorization failures retain pending_sync entries', () async {
      final prefs = await SharedPreferences.getInstance();
      dbHelper = DatabaseHelper.instance;
      ConnectivityService.mockStatus = ConnectivityStatus.wifi;

      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 1,
        email: 'user1@example.com',
        password: 'pw1',
        prefs: prefs,
      );
      await dbHelper.logPendingDelete('books', 701, ownerScope: 'user:1');

      final unauthorizedClient = RecordingHttpClient(handler: (request, _) async {
        if (request.method == 'DELETE') {
          return http.StreamedResponse(Stream.value(utf8.encode('Forbidden')), 403);
        }
        return http.StreamedResponse(Stream.value(utf8.encode('[]')), 200);
      });

      await BookRepository(client: unauthorizedClient)
          .syncBooks(AuthSessionService.instance.basicAuthHeader, ownerScope: 'user:1');

      final pending = await dbHelper.getPendingDeletes(ownerScope: 'user:1');
      expect(pending, hasLength(1));
      expect(pending.first['server_id'], 701);
    });

    test('12 & 14. PDF exports and archived book totals strictly obey owner_scope isolation', () async {
      final prefs = await SharedPreferences.getInstance();
      dbHelper = DatabaseHelper.instance;
      final bookRepo = BookRepository();
      final expenseRepo = ExpenseRepository();
      final pdfService = BookPdfService();

      // Guest archived book + expenses
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      await bookRepo.addBook('Guest Archived', '2025', '');
      final guestBookId = (await bookRepo.getBooks(archived: 0)).first['id'] as int;
      await expenseRepo.addExpense('Guest Refund', '500.25', guestBookId.toString(), true, null, null, '');
      await bookRepo.archiveBook(guestBookId.toString(), '');

      // Archived book excluded from active total balance, preserved in archived list
      expect(await expenseRepo.getTotalBalance(), 0.0);
      final guestArchivedList = await bookRepo.getBooks(archived: 1);
      expect(guestArchivedList, hasLength(1));
      expect(guestArchivedList.first['balance'], 500.25);

      // User A active book + expenses
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 55,
        email: 'alpha@example.com',
        password: 'pw',
        prefs: prefs,
      );
      await bookRepo.addBook('User 55 Active', 'Current', AuthSessionService.instance.basicAuthHeader);
      final userBookId = (await bookRepo.getBooks(archived: 0)).first['id'] as int;
      await expenseRepo.addExpense('User 55 Salary', '2000.00', userBookId.toString(), true, null, null, AuthSessionService.instance.basicAuthHeader);

      // User 55 exporting User 55 book succeeds; exporting Guest book throws StateError
      final userReport = await pdfService.buildReportData(
        bookId: userBookId.toString(),
        fallbackBookName: 'Fallback',
      );
      expect(userReport.bookName, 'User 55 Active');
      expect(userReport.transactions, hasLength(1));
      expect(userReport.transactions.first.description, 'User 55 Salary');
      await expectLater(
        () => pdfService.buildReportData(bookId: guestBookId.toString(), fallbackBookName: 'Fallback'),
        throwsStateError,
      );

      // Switching back to Guest exports Guest archived book PDF, blocks User 55 book
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      final guestReport = await pdfService.buildReportData(
        bookId: guestBookId.toString(),
        fallbackBookName: 'Fallback',
      );
      expect(guestReport.bookName, 'Guest Archived');
      expect(guestReport.isArchived, isTrue);
      expect(guestReport.transactions, hasLength(1));
      expect(guestReport.transactions.first.description, 'Guest Refund');
      await expectLater(
        () => pdfService.buildReportData(bookId: userBookId.toString(), fallbackBookName: 'Fallback'),
        throwsStateError,
      );
    });

    test('15. legacy_unresolved records remain isolated from guest & authenticated queries and getExpenseStatsForBooks', () async {
      final prefs = await SharedPreferences.getInstance();
      dbHelper = DatabaseHelper.instance;
      final now = DateTime.now().toIso8601String();

      final legacyBookId = await dbHelper.insertLocalBook({
        'name': 'Legacy Vault',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: AuthSessionService.legacyUnresolvedScope);
      await dbHelper.insertLocalExpense({
        'description': 'Legacy Tx',
        'amount': 888.88,
        'credit': 1,
        'date': now,
        'book_id': legacyBookId,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: AuthSessionService.legacyUnresolvedScope);
      await dbHelper.insertLocalInvestment({
        'description': 'Legacy Stock',
        'amount': 777.00,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: AuthSessionService.legacyUnresolvedScope);

      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      expect(await dbHelper.getLocalBooks(archived: 0), isEmpty);
      expect(await dbHelper.getAllExpenses(), isEmpty);
      expect(await dbHelper.getLocalInvestments(), isEmpty);
      expect(await dbHelper.getExpenseStatsForBooks(), isEmpty);
      expect(await dbHelper.getTotalBalance(), 0.0);

      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 88,
        email: 'user88@example.com',
        password: 'pw',
        prefs: prefs,
      );
      expect(await dbHelper.getLocalBooks(archived: 0), isEmpty);
      expect(await dbHelper.getAllExpenses(), isEmpty);
      expect(await dbHelper.getLocalInvestments(), isEmpty);
      expect(await dbHelper.getExpenseStatsForBooks(), isEmpty);

      // Summary still accurately reports protected legacy_unresolved data
      final summary = await dbHelper.getLegacyUnresolvedSummary();
      expect(summary.booksCount, 1);
      expect(summary.expensesCount, 1);
      expect(summary.investmentsCount, 1);
    });
  });
}
