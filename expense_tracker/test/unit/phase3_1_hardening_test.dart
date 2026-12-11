import 'dart:async';
import 'dart:convert';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/pages/HomePage/investment_page.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/book_pdf_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:expense_tracker/services/money_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_helpers.dart';

class _ScriptedHttpClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(
    http.BaseRequest request,
    String body,
  ) _handler;

  _ScriptedHttpClient(this._handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bytes = await request.finalize().toBytes();
    final body = utf8.decode(bytes);
    return _handler(request, body);
  }
}

http.StreamedResponse _jsonRes(dynamic data, [int status = 200]) {
  return http.StreamedResponse(
    Stream.value(utf8.encode(jsonEncode(data))),
    status,
    headers: {'content-type': 'application/json'},
  );
}

void main() {
  setupTestDatabase();

  late DatabaseHelper dbHelper;

  setUp(() async {
    setupTestSharedPreferences();
    await resetTestDatabase();
    SyncEngine.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.wifi;
    dbHelper = DatabaseHelper.instance;
  });

  tearDown(() async {
    DatabaseHelper.allowUninitializedWritesForTesting = true;
    SyncEngine.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.offline;
  });

  group('Fix 1: server_id collision safety & legacy protection', () {
    test('legacy book with non-null server_id and child expenses survive authenticated sync collision', () async {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now().toIso8601String();

      // Seed legacy_unresolved book (server_id: 500) + child expense (server_id: 900)
      final legacyBookId = await dbHelper.insertLocalBook({
        'server_id': 500,
        'name': 'Legacy Vault',
        'subtitle': 'Pre-upgrade',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: AuthSessionService.legacyUnresolvedScope);
      final legacyExpId = await dbHelper.insertLocalExpense({
        'server_id': 900,
        'description': 'Legacy Receipt',
        'amount': 250.50,
        'credit': 0,
        'date': now,
        'book_id': legacyBookId,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: AuthSessionService.legacyUnresolvedScope);

      // Authenticated user logs in fresh and syncs server book 500 + non-conflicting book 501
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 1,
        email: 'user1@example.com',
        password: 'pw1',
        prefs: prefs,
      );

      final client = _ScriptedHttpClient((req, _) async {
        final p = req.url.path;
        if (p.endsWith('/books/readAll')) {
          return _jsonRes([
            {'id': 500, 'name': 'Cloud Override Attempt', 'subtitle': 'New', 'archived': false},
            {'id': 501, 'name': 'Clean User1 Book', 'subtitle': 'Safe', 'archived': false},
          ]);
        }
        return _jsonRes([]);
      });

      await SyncEngine.syncAll(AuthSessionService.instance.basicAuthHeader, client: client);

      // Legacy book and its child expenses must survive untouched
      final legacyBooks = await dbHelper.getLocalBooks(
        archived: 0,
        ownerScope: AuthSessionService.legacyUnresolvedScope,
      );
      expect(legacyBooks, hasLength(1));
      expect(legacyBooks.first['id'], legacyBookId);
      expect(legacyBooks.first['name'], 'Legacy Vault');

      final legacyExps = await dbHelper.getLocalExpensesByBook(
        legacyBookId,
        ownerScope: AuthSessionService.legacyUnresolvedScope,
      );
      expect(legacyExps, hasLength(1));
      expect(legacyExps.first['id'], legacyExpId);
      expect(legacyExps.first['amount'], 250.50);

      // Non-conflicting book 501 still syncs cleanly under user:1
      final user1Books = await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:1');
      expect(user1Books.map((b) => b['server_id']), contains(501));
      expect(user1Books.map((b) => b['server_id']), isNot(contains(500)));

      // Conflict was explicitly surfaced (never silently dropped)
      expect(SyncEngine.lastSyncConflicts, isNotEmpty);
      final conflict = SyncEngine.lastSyncConflicts.first;
      expect(conflict.tableName, 'books');
      expect(conflict.serverId, 500);
      expect(conflict.existingOwnerScope, AuthSessionService.legacyUnresolvedScope);
      expect(conflict.attemptedOwnerScope, 'user:1');
      expect(
        await dbHelper.getAppMeta(DatabaseHelper.metaLegacyRecoveryNeeded),
        '1',
      );
    });

    test('server_id collisions across scopes throw ServerIdScopeConflictException for categories, expenses, and investments without overwriting', () async {
      final now = DateTime.now().toIso8601String();
      const legacyScope = AuthSessionService.legacyUnresolvedScope;

      final legacyCatId = await dbHelper.insertLocalCategory({
        'server_id': 310,
        'name': 'Legacy Custom Cat',
        'icon': 'Food',
        'color': '#111111',
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: legacyScope);
      final legacyBookId = await dbHelper.insertLocalBook({
        'server_id': 311,
        'name': 'Legacy Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: legacyScope);
      final legacyExpId = await dbHelper.insertLocalExpense({
        'server_id': 312,
        'description': 'Legacy Expense',
        'amount': 42.0,
        'credit': 0,
        'date': now,
        'book_id': legacyBookId,
        'category_id': legacyCatId,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: legacyScope);
      final legacyInvId = await dbHelper.insertLocalInvestment({
        'server_id': 313,
        'description': 'Legacy Gold',
        'amount': 1000.0,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: legacyScope);

      final user1BookId = await dbHelper.insertLocalBook({
        'name': 'User1 Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'user:1');

      await expectLater(
        () => dbHelper.insertLocalCategory({
          'server_id': 310,
          'name': 'Hijack Cat',
          'created_at': now,
          'updated_at': now,
        }, ownerScope: 'user:1'),
        throwsA(isA<ServerIdScopeConflictException>()),
      );
      await expectLater(
        () => dbHelper.insertLocalExpense({
          'server_id': 312,
          'description': 'Hijack Exp',
          'amount': 99.0,
          'credit': 0,
          'date': now,
          'book_id': user1BookId,
          'created_at': now,
          'updated_at': now,
        }, ownerScope: 'user:1'),
        throwsA(isA<ServerIdScopeConflictException>()),
      );
      await expectLater(
        () => dbHelper.insertLocalInvestment({
          'server_id': 313,
          'description': 'Hijack Inv',
          'amount': 5000.0,
          'created_at': now,
          'updated_at': now,
        }, ownerScope: 'user:1'),
        throwsA(isA<ServerIdScopeConflictException>()),
      );

      // Verify all legacy rows survived intact
      expect((await dbHelper.getLocalCategoryById(legacyCatId, ownerScope: legacyScope))!['name'], 'Legacy Custom Cat');
      expect((await dbHelper.getLocalExpenseById(legacyExpId, ownerScope: legacyScope))!['description'], 'Legacy Expense');
      expect((await dbHelper.getLocalInvestmentById(legacyInvId, ownerScope: legacyScope))!['description'], 'Legacy Gold');
    });

    test('same-scope server_id and client_id upserts update in place without cascading child expenses', () async {
      final now = DateTime.now().toIso8601String();
      final bookId = await dbHelper.insertLocalBook({
        'server_id': 777,
        'client_id': 'book-cid-777',
        'name': 'Original Name',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: 'user:1');
      final expId = await dbHelper.insertLocalExpense({
        'description': 'Keep Child Alive',
        'amount': 75.0,
        'credit': 0,
        'date': now,
        'book_id': bookId,
        'created_at': now,
        'updated_at': now,
      }, ownerScope: 'user:1');

      final updatedId = await dbHelper.insertLocalBook({
        'server_id': 777,
        'client_id': 'book-cid-777',
        'name': 'Renamed In Place',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: 'user:1');

      expect(updatedId, bookId);
      final expenses = await dbHelper.getLocalExpensesByBook(bookId, ownerScope: 'user:1');
      expect(expenses, hasLength(1));
      expect(expenses.first['id'], expId);
    });
  });

  group('Fix 2: SyncEngine account-switch concurrency & captured scope isolation', () {
    test('account B sync runs independently while A is suspended, A stops scheduling HTTP after switch, and A resumes cleanly later', () async {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now().toIso8601String();

      // Seed Account A (user:1) with 2 pending deletes and 1 unsynced book
      await dbHelper.logPendingDelete('books', 101, ownerScope: 'user:1');
      await dbHelper.logPendingDelete('books', 102, ownerScope: 'user:1');
      await dbHelper.insertLocalBook({
        'name': 'Account A Offline Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'user:1');

      // Seed Account B (user:2) with 1 pending delete
      await dbHelper.logPendingDelete('books', 201, ownerScope: 'user:2');

      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 1,
        email: 'accounta@example.com',
        password: 'pwA',
        prefs: prefs,
      );
      final authA = AuthSessionService.instance.basicAuthHeader;

      final aFirstRequestEntered = Completer<void>();
      final releaseAFirstRequest = Completer<void>();
      final requestsForA = <String>[];
      final requestsForB = <String>[];

      final client = _ScriptedHttpClient((req, _) async {
        final auth = req.headers['Authorization'] ?? '';
        final target = '${req.method} ${req.url.path}';

        if (auth == authA) {
          requestsForA.add(target);
          if (req.url.path.endsWith('/categories/readAll') &&
              !aFirstRequestEntered.isCompleted) {
            aFirstRequestEntered.complete();
            await releaseAFirstRequest.future;
            return _jsonRes([]);
          }
          if (req.method == 'DELETE') {
            return _jsonRes({}, 200);
          }
          if (req.url.path.endsWith('/books/create') && req.method == 'POST') {
            return _jsonRes({
              'id': 8101,
              'name': 'Account A Offline Book',
              'subtitle': '',
              'archived': false,
            }, 201);
          }
          return _jsonRes([]);
        } else {
          requestsForB.add(target);
          if (req.url.path.endsWith('/books/readAll')) {
            return _jsonRes([
              {'id': 9201, 'name': 'Account B Cloud Book', 'subtitle': '', 'archived': false},
            ]);
          }
          if (req.method == 'DELETE') {
            return _jsonRes({}, 200);
          }
          return _jsonRes([]);
        }
      });

      // 1. Account A starts delayed sync
      addTearDown(() {
        if (!releaseAFirstRequest.isCompleted) {
          releaseAFirstRequest.complete();
        }
      });
      final futureA = SyncEngine.syncAll(authA, client: client);
      await aFirstRequestEntered.future;
      expect(requestsForA, equals(['GET /categories/readAll']));

      // 2. A logs out and B logs in before A's request completes
      await AuthSessionService.instance.clearSession(prefs: prefs);
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 2,
        email: 'accountb@example.com',
        password: 'pwB',
        prefs: prefs,
      );
      final authB = AuthSessionService.instance.basicAuthHeader;

      // 3 & 4. B calls syncAll() and completes independently WITHOUT joining A's completer
      await SyncEngine.syncAll(authB, client: client);

      final booksB = await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:2');
      expect(booksB.map((b) => b['name']), contains('Account B Cloud Book'));
      expect(await dbHelper.getPendingDeletes(ownerScope: 'user:2'), isEmpty);
      expect(requestsForB.any((r) => r.contains('/books/delete/201')), isTrue);

      // 5. Release A's suspended request -> A must NOT schedule ANY further HTTP calls!
      releaseAFirstRequest.complete();
      await futureA;
      expect(requestsForA, equals(['GET /categories/readAll']));

      // 6. A's pending queue & unsynced book remained untouched by B
      final pendingAAfterAbort = await dbHelper.getPendingDeletes(ownerScope: 'user:1');
      expect(pendingAAfterAbort.map((p) => p['server_id']).toSet(), {101, 102});
      final booksAAfterAbort = await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:1');
      expect(booksAAfterAbort.single['server_id'], isNull);

      // 7. Switching back to A resumes and completes A's remaining pending work cleanly
      await AuthSessionService.instance.clearSession(prefs: prefs);
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 1,
        email: 'accounta@example.com',
        password: 'pwA',
        prefs: prefs,
      );
      await SyncEngine.syncAll(authA, client: client);

      expect(await dbHelper.getPendingDeletes(ownerScope: 'user:1'), isEmpty);
      final booksAFinal = await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:1');
      expect(booksAFinal.single['server_id'], 8101);
      expect(booksAFinal.single['synced'], 1);
      // Account B remains intact
      expect(
        (await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:2')).single['name'],
        'Account B Cloud Book',
      );
    });

    test('delayed optimistic addBook response updates captured scope rather than newly active account', () async {
      final prefs = await SharedPreferences.getInstance();
      final postStarted = Completer<void>();
      final releasePost = Completer<void>();

      final client = _ScriptedHttpClient((req, _) async {
        if (req.url.path.endsWith('/books/create') && !postStarted.isCompleted) {
          postStarted.complete();
          await releasePost.future;
          return _jsonRes({'id': 4444, 'name': 'Delayed Book'}, 201);
        }
        return _jsonRes([]);
      });

      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 1,
        email: 'a@example.com',
        password: 'pwA',
        prefs: prefs,
      );
      final authA = AuthSessionService.instance.basicAuthHeader;
      final bookRepo = BookRepository(client: client);

      final addFuture = bookRepo.addBook('Delayed Book', 'Sub', authA);
      await postStarted.future;

      // Switch to B before POST resolves
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 2,
        email: 'b@example.com',
        password: 'pwB',
        prefs: prefs,
      );

      releasePost.complete();
      await addFuture;

      final booksA = await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:1');
      expect(booksA.single['server_id'], 4444);
      expect(booksA.single['synced'], 1);
      expect(await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:2'), isEmpty);
    });
  });

  group('Fix 3: updateLocalExpense book_id ownership validation', () {
    test('allows same-scope book reassignment and rejects cross-scope, null, or nonexistent book_id', () async {
      final now = DateTime.now().toIso8601String();
      final user1BookA = await dbHelper.insertLocalBook({
        'name': 'U1 Book A',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
      }, ownerScope: 'user:1');
      final user1BookB = await dbHelper.insertLocalBook({
        'name': 'U1 Book B',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
      }, ownerScope: 'user:1');
      final user2Book = await dbHelper.insertLocalBook({
        'name': 'U2 Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
      }, ownerScope: 'user:2');

      final expId = await dbHelper.insertLocalExpense({
        'description': 'Movable Expense',
        'amount': 50.0,
        'credit': 0,
        'date': now,
        'book_id': user1BookA,
        'created_at': now,
        'updated_at': now,
      }, ownerScope: 'user:1');

      // Same-scope reassignment succeeds
      final changed = await dbHelper.updateLocalExpense(
        expId,
        {'book_id': user1BookB},
        ownerScope: 'user:1',
      );
      expect(changed, 1);
      expect(
        (await dbHelper.getLocalExpenseById(expId, ownerScope: 'user:1'))!['book_id'],
        user1BookB,
      );

      // Cross-scope reassignment fails without modifying expense
      await expectLater(
        () => dbHelper.updateLocalExpense(
          expId,
          {'book_id': user2Book, 'description': 'Should Not Save'},
          ownerScope: 'user:1',
        ),
        throwsStateError,
      );
      // Nonexistent book_id fails
      await expectLater(
        () => dbHelper.updateLocalExpense(
          expId,
          {'book_id': 999999},
          ownerScope: 'user:1',
        ),
        throwsStateError,
      );
      // Null book_id fails
      await expectLater(
        () => dbHelper.updateLocalExpense(
          expId,
          {'book_id': null},
          ownerScope: 'user:1',
        ),
        throwsStateError,
      );

      final preserved = await dbHelper.getLocalExpenseById(expId, ownerScope: 'user:1');
      expect(preserved!['book_id'], user1BookB);
      expect(preserved['description'], 'Movable Expense');
    });
  });

  group('Fix 4: PDF calculations match MoneyUtils minor-unit SQLite & UI totals', () {
    test('sub-cent amounts round identically across SQLite balances and BookPdfService', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      final now = DateTime(2026, 12, 9, 10, 0).toIso8601String();

      final bookId = await dbHelper.insertLocalBook({
        'name': 'Precision Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
      });

      await dbHelper.insertLocalExpense({
        'description': 'Salary',
        'amount': 100.125, // rounds half-up to 100.13
        'credit': 1,
        'date': now,
        'book_id': bookId,
        'created_at': now,
        'updated_at': now,
      });
      await dbHelper.insertLocalExpense({
        'description': 'Snack 1',
        'amount': '0.10',
        'credit': 0,
        'date': now,
        'book_id': bookId,
        'created_at': now,
        'updated_at': now,
      });
      await dbHelper.insertLocalExpense({
        'description': 'Snack 2',
        'amount': '50.554', // rounds half-up to 50.55
        'credit': 0,
        'date': now,
        'book_id': bookId,
        'created_at': now,
        'updated_at': now,
      });

      final sqliteBookBalance = await dbHelper.getBookBalance(bookId);
      final report = await BookPdfService().buildReportData(
        bookId: bookId.toString(),
        fallbackBookName: 'Precision Book',
      );

      expect(report.summary.totalIncome, 100.13);
      expect(report.summary.totalExpenses, 50.65);
      expect(report.summary.netBalance, sqliteBookBalance);
      expect(report.summary.netBalance, MoneyUtils.fromMinorUnits(10013 - 10 - 5055));
      expect(report.transactions.first.formattedAmount, isNot(contains('.125')));
    });
  });

  group('Fix 5: Stable client_id identity matching & idempotent retries across all 4 entities', () {
    test('two local records with identical names and amounts never collide or merge improperly across sync', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 10,
        email: 'u10@example.com',
        password: 'pw10',
        prefs: prefs,
      );
      final auth = AuthSessionService.instance.basicAuthHeader;
      final now = DateTime.now().toIso8601String();

      // Seed two identical books, custom categories, expenses, and investments with different client_ids
      final book1Id = await dbHelper.insertLocalBook({
        'client_id': 'book-uuid-1',
        'name': 'Trip',
        'subtitle': 'Same',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final book2Id = await dbHelper.insertLocalBook({
        'client_id': 'book-uuid-2',
        'name': 'Trip',
        'subtitle': 'Same',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final cat1Id = await dbHelper.insertLocalCategory({
        'client_id': 'cat-uuid-1',
        'name': 'Dining',
        'icon': 'Food',
        'color': '#000000',
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final cat2Id = await dbHelper.insertLocalCategory({
        'client_id': 'cat-uuid-2',
        'name': 'Dining',
        'icon': 'Food',
        'color': '#000000',
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final exp1Id = await dbHelper.insertLocalExpense({
        'client_id': 'exp-uuid-1',
        'description': 'Coffee',
        'amount': 15.00,
        'credit': 0,
        'date': now,
        'book_id': book1Id,
        'category_id': cat1Id,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final exp2Id = await dbHelper.insertLocalExpense({
        'client_id': 'exp-uuid-2',
        'description': 'Coffee',
        'amount': 15.00,
        'credit': 0,
        'date': now,
        'book_id': book1Id,
        'category_id': cat2Id,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final inv1Id = await dbHelper.insertLocalInvestment({
        'client_id': 'inv-uuid-1',
        'description': 'Index ETF',
        'amount': 500.00,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final inv2Id = await dbHelper.insertLocalInvestment({
        'client_id': 'inv-uuid-2',
        'description': 'Index ETF',
        'amount': 500.00,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });

      final postedClientIds = <String, List<String>>{};
      int nextServerId = 1000;

      final client = _ScriptedHttpClient((req, body) async {
        final p = req.url.path;
        if (p.endsWith('/categories/readAll')) {
          return _jsonRes([
            // Legacy server custom category with NO clientId must NOT hijack cat1 or cat2!
            {'id': 50, 'name': 'Dining', 'icon': 'More', 'color': '#123456'},
          ]);
        }
        if (p.endsWith('/books/readAll')) {
          return _jsonRes([
            // Server already has book-uuid-2 (from an earlier interrupted upload) + a legacy null-clientId Trip
            {'id': 10, 'clientId': 'book-uuid-2', 'name': 'Trip', 'subtitle': 'Same', 'archived': false},
            {'id': 11, 'name': 'Trip', 'subtitle': 'Same', 'archived': false},
          ]);
        }
        if (p.endsWith('/expenses/readAll')) {
          return _jsonRes([
            // Legacy server expense WITHOUT clientId matching description & amount
            {
              'id': 20,
              'description': 'Coffee',
              'amount': 15.00,
              'credit': false,
              'date': now,
              'book': {'id': 10},
            },
          ]);
        }
        if (p.endsWith('/investments/readAll')) {
          return _jsonRes([
            {'id': 30, 'clientId': 'inv-uuid-2', 'description': 'Index ETF', 'amount': 500.00},
            {'id': 31, 'description': 'Index ETF', 'amount': 500.00},
          ]);
        }
        if (req.method == 'POST') {
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          final cid = decoded['clientId']?.toString() ?? '';
          postedClientIds.putIfAbsent(p, () => []).add(cid);
          return _jsonRes({'id': nextServerId++, ...decoded}, 201);
        }
        return _jsonRes([]);
      });

      await SyncEngine.syncAll(auth, client: client);

      // book2 linked strictly by client_id = book-uuid-2 -> server_id 10
      final b2 = await dbHelper.getLocalBookById(book2Id);
      expect(b2!['server_id'], 10);
      // book1 NOT hijacked by server book 11 (which had null clientId); uploaded with its own clientId
      final b1 = await dbHelper.getLocalBookById(book1Id);
      expect(b1!['server_id'], isNot(11));
      expect(b1['server_id'], isNotNull);
      expect(postedClientIds['/books/create'], equals(['book-uuid-1']));

      // Both custom categories & server legacy category exist separately (3 Dining rows)
      final allCats = await dbHelper.getLocalCategories();
      expect(allCats.where((c) => c['name'] == 'Dining'), hasLength(3));
      expect((await dbHelper.getLocalCategoryById(cat1Id))!['server_id'], isNot(50));
      expect((await dbHelper.getLocalCategoryById(cat2Id))!['server_id'], isNot(50));

      // Both local expenses uploaded with their exact book & category links; legacy server expense stored separately
      final e1 = await dbHelper.getLocalExpenseById(exp1Id);
      final e2 = await dbHelper.getLocalExpenseById(exp2Id);
      expect(e1!['book_id'], book1Id);
      expect(e1['category_id'], cat1Id);
      expect(e1['server_id'], isNot(20));
      expect(e2!['book_id'], book1Id);
      expect(e2['category_id'], cat2Id);
      expect(e2['server_id'], isNot(20));
      expect(
        postedClientIds['/expenses/create'],
        containsAll(['exp-uuid-1', 'exp-uuid-2']),
      );

      // Investment 2 linked to server_id 30 by client_id; Investment 1 uploaded with inv-uuid-1; legacy 31 stored separately
      final i2 = await dbHelper.getLocalInvestmentById(inv2Id);
      final i1 = await dbHelper.getLocalInvestmentById(inv1Id);
      expect(i2!['server_id'], 30);
      expect(i1!['server_id'], isNot(31));
      expect(i1['server_id'], isNot(30));
      expect(postedClientIds['/investments/create'], equals(['inv-uuid-1']));
      expect(await dbHelper.getLocalInvestments(), hasLength(3));
    });

    test('retry after simulated network failure uses same clientId idempotently without duplicates', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 11,
        email: 'u11@example.com',
        password: 'pw11',
        prefs: prefs,
      );
      final auth = AuthSessionService.instance.basicAuthHeader;

      final List<String> seenCreateClientIds = [];
      bool failNextPost = true;
      final serverStoredBooks = <Map<String, dynamic>>[];

      final client = _ScriptedHttpClient((req, body) async {
        final p = req.url.path;
        if (p.endsWith('/books/readAll')) {
          return _jsonRes(serverStoredBooks);
        }
        if (p.endsWith('/books/create') && req.method == 'POST') {
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          final cid = decoded['clientId'] as String;
          seenCreateClientIds.add(cid);
          if (failNextPost) {
            failNextPost = false;
            // Server actually persisted or request dropped mid-flight
            serverStoredBooks.add({
              'id': 7001,
              'clientId': cid,
              'name': decoded['name'],
              'subtitle': decoded['subtitle'],
              'archived': false,
            });
            throw http.ClientException('Simulated timeout after server write');
          }
          // Idempotent backend returns existing book 7001
          return _jsonRes(serverStoredBooks.firstWhere((b) => b['clientId'] == cid), 200);
        }
        return _jsonRes([]);
      });

      final bookRepo = BookRepository(client: client);
      await bookRepo.addBook('Idempotent Ledger', 'Retry test', auth);

      var localBooks = await dbHelper.getLocalBooks(archived: 0);
      expect(localBooks, hasLength(1));
      expect(localBooks.single['server_id'], isNull);
      expect(localBooks.single['synced'], 2);

      // Sync retry links the existing server book via clientId without creating duplicates
      await SyncEngine.syncAll(auth, client: client);
      localBooks = await dbHelper.getLocalBooks(archived: 0);
      expect(localBooks, hasLength(1));
      expect(localBooks.single['server_id'], 7001);
      expect(localBooks.single['synced'], 1);
      expect(localBooks.single['client_id'], seenCreateClientIds.single);
    });

    test('repeated create uploads using the same clientId preserve idempotent server linkage', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 12,
        email: 'u12@example.com',
        password: 'pw12',
        prefs: prefs,
      );
      final auth = AuthSessionService.instance.basicAuthHeader;
      final List<String> postedCids = [];
      final Map<String, int> serverByCid = {};
      int nextId = 8500;

      final client = _ScriptedHttpClient((req, body) async {
        if (req.url.path.endsWith('/books/create') && req.method == 'POST') {
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          final cid = decoded['clientId'] as String;
          postedCids.add(cid);
          final sid = serverByCid.putIfAbsent(cid, () => nextId++);
          return _jsonRes({
            'id': sid,
            'clientId': cid,
            'name': decoded['name'],
            'subtitle': decoded['subtitle'],
            'archived': false,
          }, postedCids.length == 1 ? 201 : 200);
        }
        return _jsonRes([]);
      });

      const sharedCid = 'idempotent-repeat-cid-1';
      final now = DateTime.now().toIso8601String();
      await dbHelper.insertLocalBook({
        'client_id': sharedCid,
        'name': 'Retry Book',
        'subtitle': 'Same CID',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });

      final bookRepo = BookRepository(client: client);
      await bookRepo.syncBooks(auth);

      final db = await dbHelper.database;
      await db.update('books', {'server_id': null, 'synced': 0}, where: 'client_id = ?', whereArgs: [sharedCid]);
      await bookRepo.syncBooks(auth);

      expect(postedCids, equals([sharedCid, sharedCid]));
      final finalBooks = await dbHelper.getLocalBooks(archived: 0);
      expect(finalBooks, hasLength(1));
      expect(finalBooks.single['server_id'], 8500);
    });
  });

  group('Low-priority production guards & Investment formatting', () {
    test('getLocalCategories fails closed without seeding when uninitialized in production', () async {
      DatabaseHelper.allowUninitializedWritesForTesting = false;
      AuthSessionService.instance.resetForTesting();

      final cats = await dbHelper.getLocalCategories();
      expect(cats, isEmpty);
      expect(await dbHelper.getLegacyUnresolvedSummary(), isA<LegacyUnresolvedSummary>());
    });

    test('expense LEFT JOIN categories enforces c.owner_scope = e.owner_scope on cross-scope corruption', () async {
      final now = DateTime.now().toIso8601String();
      final db = await dbHelper.database;

      final guestCatId = await dbHelper.insertLocalCategory({
        'name': 'GuestOnlyCat',
        'icon': 'Food',
        'color': '#111111',
        'created_at': now,
        'updated_at': now,
      }, ownerScope: 'guest');
      final userBookId = await dbHelper.insertLocalBook({
        'name': 'User Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
      }, ownerScope: 'user:1');

      final rawExpId = await db.insert('expenses', {
        'client_id': 'raw-corrupt-exp',
        'owner_scope': 'user:1',
        'description': 'Isolated Expense',
        'amount': 25.0,
        'amount_minor': 2500,
        'credit': 0,
        'date': now,
        'book_id': userBookId,
        'category_id': guestCatId,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });

      final fetched = await dbHelper.getLocalExpenseById(rawExpId, ownerScope: 'user:1');
      expect(fetched, isNotNull);
      expect(fetched!['category_name'], isNull);
    });

    test('clearScopeData refuses to purge legacy_unresolved', () async {
      await expectLater(
        () => dbHelper.clearScopeData(AuthSessionService.legacyUnresolvedScope),
        throwsStateError,
      );
    });

    testWidgets('InvestmentPage formats summary and items consistently with 2 decimal places', (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      await tester.runAsync(() async {
        await dbHelper.insertLocalInvestment({
          'description': 'Precision Bond',
          'amount': 1250.75,
          'created_at': DateTime.now().toIso8601String(),
          'updated_at': DateTime.now().toIso8601String(),
          'synced': 0,
        });
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: InvestmentPage(email: ''),
        ),
      );
      for (int i = 0; i < 8; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 40));
      }

      expect(find.textContaining('1,250.75'), findsWidgets);
    });
  });
}
