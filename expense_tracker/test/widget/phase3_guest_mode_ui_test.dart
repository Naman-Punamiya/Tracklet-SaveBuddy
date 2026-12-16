import 'dart:convert';
import 'dart:io';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/pages/Auth/login_page.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/expense_page.dart';
import 'package:expense_tracker/pages/HomePage/book_page.dart';
import 'package:expense_tracker/pages/HomePage/investment_page.dart';
import 'package:expense_tracker/pages/home_page.dart';
import 'package:expense_tracker/pages/splash_screen.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_helpers.dart';

class FailingIfCalledHttpClient extends http.BaseClient {
  int requestCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestCount++;
    throw StateError('Unexpected HTTP call in Guest Mode: ${request.method} ${request.url}');
  }
}

class SwitchAccountMockHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/login')) {
      final body = await request.finalize().bytesToString();
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final email = decoded['email'].toString().trim().toLowerCase();
      final id = email == 'usera@example.com' ? 10 : 20;
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'id': id, 'email': email}))),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode('[]')),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

Future<void> pumpFrames(WidgetTester tester, {int count = 8, int ms = 40}) async {
  for (int i = 0; i < count; i++) {
    await tester.runAsync(() => Future.delayed(Duration(milliseconds: ms)));
    await tester.pump(Duration(milliseconds: ms));
  }
}

void main() {
  setupTestDatabase();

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

  group('Phase 3 UI Scope Isolation & Guest Mode Persistence', () {
    testWidgets('1 & 11. Guest creates a book, BookPage stats obey ownership, and app restart preserves guest book via SplashScreen', (WidgetTester tester) async {
      final tempDir = Directory.systemTemp.createTempSync('phase3_restart_');
      final prevDbPath = DatabaseHelper.testDatabasePath;
      DatabaseHelper.testDatabasePath = '${tempDir.path}/guest_restart.db';
      addTearDown(() async {
        await DatabaseHelper.closeDatabase();
        DatabaseHelper.testDatabasePath = prevDbPath;
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final prefs = await SharedPreferences.getInstance();
      await tester.runAsync(() async {
        await DatabaseHelper.closeDatabase();
        await DatabaseHelper.instance.database;
      });
      final now = DateTime.now().toIso8601String();

      // Seed another account (user:99) book + 3 expenses that must NEVER affect Guest BookPage stats
      await tester.runAsync(() async {
        final otherBookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'User 99 Hidden Book',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 1,
        }, ownerScope: 'user:99');
        for (int i = 0; i < 3; i++) {
          await DatabaseHelper.instance.insertLocalExpense({
            'description': 'User 99 Tx $i',
            'amount': 50.0,
            'credit': 0,
            'date': now,
            'book_id': otherBookId,
            'created_at': now,
            'updated_at': now,
            'synced': 1,
          }, ownerScope: 'user:99');
        }
      });

      // Enter Guest Mode and create a Guest book via BookPage UI + 2 guest expenses
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: ''),
        ),
      );
      await pumpFrames(tester);

      expect(find.text('User 99 Hidden Book'), findsNothing);
      expect(find.text('No Books Yet'), findsOneWidget);
      expect(find.text('New book'), findsNothing);

      await tester.tap(find.text('Create Book'));
      await tester.pumpAndSettle();
      final dialogFields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(dialogFields.at(0), 'Guest Travel Ledger');
      await tester.enterText(dialogFields.at(1), 'Solo Trip');
      await tester.tap(find.text('Add'));
      await pumpFrames(tester, count: 10);

      expect(find.text('Guest Travel Ledger'), findsOneWidget);
      expect(find.text('New book'), findsOneWidget);

      // Add 2 expenses to the Guest book so BookPage entry count updates
      await tester.runAsync(() async {
        final guestBooks = await DatabaseHelper.instance.getLocalBooks(archived: 0);
        final guestBookId = guestBooks.single['id'] as int;
        await ExpenseRepository().addExpense('Ticket', '10.10', guestBookId.toString(), false, null, null, '');
        await ExpenseRepository().addExpense('Refund', '0.30', guestBookId.toString(), true, null, null, '');
      });

      // Wait for BookPage's DB listener refresh to finish, then unmount BookPage cleanly
      await pumpFrames(tester, count: 6);
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await pumpFrames(tester, count: 4);

      await tester.runAsync(() async {
        await DatabaseHelper.closeDatabase();
        AuthSessionService.instance.resetForTesting();
        await AuthSessionService.instance.init(prefs: prefs);
      });
      expect(AuthSessionService.instance.isGuest, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            isLoggedIn: AuthSessionService.instance.isAuthenticated,
            email: AuthSessionService.instance.email,
            userId: AuthSessionService.instance.userId,
          ),
        ),
      );

      // Advance past SplashScreen 2s timer + fade route transition
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Verify persisted guest book exists after cold DB reopen & loads into HomePage -> BookPage
      late List<Map<String, dynamic>> persistedAfterRestart;
      await tester.runAsync(() async {
        persistedAfterRestart = await DatabaseHelper.instance.getLocalBooks(archived: 0);
      });
      expect(persistedAfterRestart.map((b) => b['name']), contains('Guest Travel Ledger'));

      for (int i = 0; i < 40 && find.text('Guest Travel Ledger').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byType(HomePage), findsOneWidget);
      expect(find.byType(BookPage), findsOneWidget);
      expect(find.text('Guest Travel Ledger'), findsOneWidget);
      expect(find.text('2 entries · Solo Trip'), findsOneWidget);
      expect(find.text('User 99 Hidden Book'), findsNothing);
    });

    testWidgets('6. Switching accounts on LoginPage preserves other scopes and updates visible books accurately', (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now().toIso8601String();

      await tester.runAsync(() async {
        await DatabaseHelper.instance.insertLocalBook({
          'name': 'User A Private Book',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 1,
        }, ownerScope: 'user:10');
        await DatabaseHelper.instance.logPendingDelete('books', 1001, ownerScope: 'user:10');

        await DatabaseHelper.instance.insertLocalBook({
          'name': 'User B Private Book',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 1,
        }, ownerScope: 'user:20');

        await DatabaseHelper.instance.insertLocalBook({
          'name': 'Guest Local Book',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 0,
        }, ownerScope: 'guest');
      });

      await prefs.setString('last_logged_in_email', 'usera@example.com');
      SyncEngine.syncAllHandler = (auth, {client}) async {};

      final mockClient = SwitchAccountMockHttpClient();
      await tester.pumpWidget(
        MaterialApp(
          home: LoginPage(client: mockClient),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).at(0), 'userb@example.com');
      await tester.enterText(find.byType(TextField).at(1), 'secretB');
      await tester.ensureVisible(find.widgetWithText(ElevatedButton, 'Login'));
      await tester.tap(find.widgetWithText(ElevatedButton, 'Login'));
      await pumpFrames(tester, count: 10);

      expect(find.byType(HomePage), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('User B Private Book'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('User B Private Book'), findsOneWidget);
      expect(find.text('User A Private Book'), findsNothing);
      expect(find.text('Guest Local Book'), findsNothing);

      // User A's records + pending_sync and Guest's records remain completely preserved
      await tester.runAsync(() async {
        expect(await DatabaseHelper.instance.getLocalBooks(archived: 0, ownerScope: 'user:10'), hasLength(1));
        expect(await DatabaseHelper.instance.getPendingDeletes(ownerScope: 'user:10'), hasLength(1));
        expect(await DatabaseHelper.instance.getLocalBooks(archived: 0, ownerScope: 'guest'), hasLength(1));
      });
    });

    testWidgets('13. Financial totals on ExpensePage and InvestmentPage update immediately in Guest Mode', (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      ConnectivityService.mockStatus = ConnectivityStatus.wifi;

      // Verify InvestmentPage adds and edits using real SQLite IDs and updates totals cleanly without network calls
      int syncCalls = 0;
      SyncEngine.syncAllHandler = (auth, {client}) async {
        syncCalls++;
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: InvestmentPage(email: ''),
        ),
      );
      await pumpFrames(tester);

      expect(find.text('No Investments Yet'), findsOneWidget);

      await tester.tap(find.text('Add Investment').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), 'Guest ETF');
      await tester.enterText(find.byType(TextField).at(1), '1250.50');
      await tester.tap(find.text('Add'));
      await pumpFrames(tester, count: 8);

      expect(find.text('Guest ETF'), findsOneWidget);
      expect(find.textContaining('1,250.50'), findsWidgets);

      // Immediately open the newly created investment card -> Edit (verifies real SQLite ID, not fake timestamp)
      await tester.tap(find.text('Guest ETF'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), '2500.75');
      await tester.tap(find.text('Save'));
      await pumpFrames(tester, count: 8);

      expect(find.textContaining('2,500.75'), findsWidgets);
      expect(syncCalls, 0);

      // Verify ExpensePage updates totals immediately with exact minor-unit sums
      late int guestBookId;
      await tester.runAsync(() async {
        final now = DateTime.now().toIso8601String();
        guestBookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Live Guest Book',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 0,
        });
        await ExpenseRepository().addExpense('Coffee 1', '0.10', guestBookId.toString(), false, null, null, '');
        await ExpenseRepository().addExpense('Coffee 2', '0.20', guestBookId.toString(), false, null, null, '');
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ExpensePage(
            bookId: guestBookId.toString(),
            bookName: 'Live Guest Book',
            email: '',
          ),
        ),
      );
      await pumpFrames(tester, count: 8);

      expect(find.text('₹0.30'), findsWidgets);
    });
  });
}
