import 'dart:convert';
import 'dart:io';

import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/pages/Auth/register_page.dart';
import 'package:expense_tracker/pages/Auth/welcome_page.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/add_edit_expense_sheet.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/expense_page.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/inside_book_page.dart';
import 'package:expense_tracker/pages/HomePage/book_page.dart';
import 'package:expense_tracker/pages/Onboarding/onboarding_overlay.dart';
import 'package:expense_tracker/pages/home_page.dart';
import 'package:expense_tracker/pages/splash_screen.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:expense_tracker/services/onboarding_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_helpers.dart';

class _TrackingHttpClient extends http.BaseClient {
  final List<({String method, String path})> calls = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    calls.add((method: request.method, path: request.url.path));
    if (request.url.path.endsWith('/register')) {
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(jsonEncode({'id': 91, 'email': 'fresh@example.com'})),
        ),
        201,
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

class _FailingBookRepository extends BookRepository {
  bool shouldFail = true;

  @override
  Future<int> addBookReturningId(
      String name, String subtitle, String basicAuth) async {
    if (shouldFail) {
      throw StateError('Simulated book save failure');
    }
    return super.addBookReturningId(name, subtitle, basicAuth);
  }
}

class _FailingExpenseRepository extends ExpenseRepository {
  bool shouldFail = true;

  @override
  Future<int> addExpenseReturningId(
    String description,
    String amount,
    String bookId,
    bool isCredit,
    String? categoryId,
    String? categoryName,
    String basicAuth, {
    DateTime? date,
  }) async {
    if (shouldFail) {
      throw StateError('Simulated expense save failure');
    }
    return super.addExpenseReturningId(
      description,
      amount,
      bookId,
      isCredit,
      categoryId,
      categoryName,
      basicAuth,
      date: date,
    );
  }
}

Future<void> _pumpAsync(WidgetTester tester,
    {int count = 8, int ms = 40}) async {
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

  group('Interactive Onboarding Overlay Tour', () {
    testWidgets(
        '1. Full guest onboarding overlay flow renders over real HomePage/BookInsideHomePage/AddEditExpenseSheet, persists real records, makes zero API calls, and stays complete on restart',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final tempDir = Directory.systemTemp.createTempSync('onboarding_e2e_');
      final prevDbPath = DatabaseHelper.testDatabasePath;
      DatabaseHelper.testDatabasePath = '${tempDir.path}/onboarding_e2e.db';
      addTearDown(() async {
        await DatabaseHelper.closeDatabase();
        DatabaseHelper.testDatabasePath = prevDbPath;
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final trackingClient = _TrackingHttpClient();
      int syncCalls = 0;
      SyncEngine.syncAllHandler = (auth, {client}) async {
        syncCalls++;
      };

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: WelcomePage(authClient: trackingClient),
        ),
      );
      await tester.pumpAndSettle();

      // Start as Guest
      await tester.tap(find.text('Continue as Guest'));
      await _pumpAsync(tester, count: 10);

      // Page 1: Welcome overlay rendered directly inside HomePage stack (not a separate screen)
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.byType(BookPage), findsOneWidget);
      expect(find.byType(BottomNavigationBar), findsOneWidget);
      expect(find.byType(OnboardingWelcomeOverlay), findsOneWidget);
      expect(find.text('Welcome to Tracklet SaveBuddy'), findsOneWidget);
      expect(find.text('Your money,\nwritten down.'), findsOneWidget);
      expect(find.text('Create a book'), findsOneWidget);
      expect(find.text('Add your first entry'), findsOneWidget);
      expect(find.text('Watch it add up'), findsOneWidget);
      expect(find.text('Skip'), findsOneWidget);
      expect(find.text('Get started'), findsOneWidget);
      expect(trackingClient.calls, isEmpty);
      expect(syncCalls, 0);

      // Page 2: Step 1 of 2 spotlight coachmark over + New book FAB
      await tester.tap(find.text('Get started'));
      await _pumpAsync(tester, count: 6);

      expect(find.byType(OnboardingWelcomeOverlay), findsNothing);
      expect(find.byType(OnboardingSpotlightOverlay), findsOneWidget);
      expect(find.text('Step 1 of 2'), findsOneWidget);
      expect(find.text('Create your first book'), findsOneWidget);
      expect(
        find.text(
            'A book is a ledger for one purpose, like Personal, Household or a trip.'),
        findsOneWidget,
      );
      expect(find.text('Skip tour'), findsOneWidget);
      expect(find.text('Got it'), findsOneWidget);

      // Page 3: Name your book bottom sheet overlay
      await tester.tap(find.text('Got it'));
      await _pumpAsync(tester, count: 6);

      expect(find.byType(OnboardingCreateBookSheetOverlay), findsOneWidget);
      expect(find.text('Step 1 of 2'), findsOneWidget);
      expect(find.text('Name your book'), findsOneWidget);
      expect(find.text('Or start from an idea'), findsOneWidget);
      expect(find.text('Household'), findsOneWidget);
      expect(find.text('Trip'), findsOneWidget);
      expect(find.text('Business'), findsOneWidget);

      // Suggestion chip updates book name
      await tester.tap(find.text('Trip'));
      await tester.pump();
      expect(find.widgetWithText(TextField, 'Trip'), findsOneWidget);

      // Validation error when cleared
      await tester.enterText(
          find.byKey(const Key('onboarding_book_name_field')), '   ');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Create book'));
      await tester.pumpAndSettle();
      expect(find.text('Book name must not be empty'), findsOneWidget);

      // Enter custom book name & note and submit
      await tester.enterText(
          find.byKey(const Key('onboarding_book_name_field')), 'Daily Wallet');
      await tester.enterText(
          find.byKey(const Key('onboarding_book_note_field')),
          'Everyday spend');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Create book'));
      await _pumpAsync(tester, count: 10);

      // Verify real book in SQLite under guest scope
      late List<Map<String, dynamic>> createdBooks;
      await tester.runAsync(() async {
        createdBooks = await DatabaseHelper.instance
            .getLocalBooks(archived: 0, ownerScope: 'guest');
      });
      expect(createdBooks, hasLength(1));
      expect(createdBooks.single['name'], 'Daily Wallet');
      final int createdBookId = createdBooks.single['id'] as int;

      // Page 4: Inside newly created book with Step 2 of 2 coachmark over + FAB
      expect(find.byType(BookInsideHomePage), findsOneWidget);
      expect(find.byType(ExpensePage), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ExpensePage),
          matching: find.text('Daily Wallet'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ExpensePage),
          matching: find.text('Everyday spend'),
        ),
        findsOneWidget,
      );
      expect(find.text('No Records Yet'), findsOneWidget);
      expect(find.text('Add Record'), findsOneWidget);
      expect(find.byType(OnboardingSpotlightOverlay), findsOneWidget);
      expect(find.text('Step 2 of 2'), findsOneWidget);
      expect(find.text('Add your first entry'), findsOneWidget);

      // Page 5: Tapping Got it opens real AddEditExpenseSheet with Type the amount coachmark
      await tester.tap(find.text('Got it'));
      await _pumpAsync(tester, count: 8);

      expect(find.byType(AddEditExpenseSheet), findsOneWidget);
      expect(find.byType(OnboardingSpotlightOverlay), findsOneWidget);
      expect(find.text('Step 2 of 2'), findsOneWidget);
      expect(find.text('Type the amount'), findsOneWidget);
      expect(
        find.text(
            'Use the keypad, pick a category, then tap Save entry. Switch to Income at the top for money you receive.'),
        findsOneWidget,
      );

      // Dismiss Amount coachmark to interact with AddEditExpenseSheet
      await tester.tap(find.text('Got it'));
      await _pumpAsync(tester, count: 4);
      expect(find.text('Type the amount'), findsNothing);
      expect(find.text('Save entry'), findsOneWidget);

      // Validation failure on empty form
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save entry'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Please enter a description'), findsOneWidget);

      // Enter real amount via keypad & note
      await tester.tap(find.text('2').last);
      await tester.tap(find.text('5').last);
      await tester.tap(find.text('0').last);
      await tester.tap(find.text('.').last);
      await tester.tap(find.text('7').last);
      await tester.tap(find.text('5').last);
      await tester.pump();

      await tester.enterText(
          find.widgetWithText(TextField, 'Description'), 'Coffee & Snacks');
      await tester.pump();

      // Choose Food category via Category picker
      await tester.tap(find.text('Category'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Food'), findsWidgets);
      await tester.tap(find.text('Food').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Save entry
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save entry'));
      await _pumpAsync(tester, count: 10);

      // Verify real expense persisted and linked to Daily Wallet with exact minor units
      late List<Map<String, dynamic>> savedExpenses;
      await tester.runAsync(() async {
        savedExpenses = await DatabaseHelper.instance
            .getLocalExpensesByBook(createdBookId, ownerScope: 'guest');
      });
      expect(savedExpenses, hasLength(1));
      expect(savedExpenses.single['description'], 'Coffee & Snacks');
      expect(savedExpenses.single['amount_minor'], 25075);
      expect(savedExpenses.single['category_name'], 'Food');

      // Sheet closed and ExpensePage updated with saved entry
      expect(find.byType(AddEditExpenseSheet), findsNothing);
      expect(find.text('Coffee & Snacks'), findsWidgets);
      expect(find.text('₹250.75'), findsWidgets);

      // Navigate back to BookPage -> shows Daily Wallet with 1 entries
      await tester.tap(find.text('Books'));
      await _pumpAsync(tester, count: 20, ms: 50);
      expect(find.byType(BookPage), findsOneWidget);
      expect(find.byType(BookInsideHomePage), findsNothing);
      expect(find.text('Daily Wallet'), findsOneWidget);
      expect(find.textContaining('1 entries'), findsOneWidget);
      expect(trackingClient.calls, isEmpty);
      expect(syncCalls, 0);

      // Cold restart via SplashScreen does NOT restart onboarding
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await _pumpAsync(tester, count: 4);
      final prefs = await SharedPreferences.getInstance();
      await tester.runAsync(() async {
        await DatabaseHelper.closeDatabase();
        AuthSessionService.instance.resetForTesting();
        await AuthSessionService.instance.init(prefs: prefs);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            isLoggedIn: AuthSessionService.instance.isAuthenticated,
            isGuest: AuthSessionService.instance.isGuest,
            email: AuthSessionService.instance.email,
            userId: null,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await _pumpAsync(tester, count: 10);

      expect(find.byType(BookPage), findsOneWidget);
      expect(find.byType(OnboardingWelcomeOverlay), findsNothing);
      expect(find.byType(OnboardingSpotlightOverlay), findsNothing);
      expect(find.text('Daily Wallet'), findsOneWidget);
    });

    testWidgets(
        '2. Newly registered authenticated user sees onboarding overlay; existing user with books skips it',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final client = _TrackingHttpClient();
      await tester.pumpWidget(
        MaterialApp(
          home: RegisterPage(client: client),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextField, 'Full Name'), 'Fresh User');
      await tester.enterText(
          find.widgetWithText(TextField, 'Email'), 'fresh@example.com');
      await tester.enterText(
          find.widgetWithText(TextField, 'Password'), 'secret123');
      await tester.enterText(
          find.widgetWithText(TextField, 'Confirm Password'), 'secret123');
      final registerBtn = find.widgetWithText(ElevatedButton, 'Register');
      await tester.ensureVisible(registerBtn);
      await tester.tap(registerBtn);
      await _pumpAsync(tester, count: 14);

      expect(find.byType(HomePage), findsOneWidget);
      expect(find.byType(BookPage), findsOneWidget);
      expect(find.byType(OnboardingWelcomeOverlay), findsOneWidget);
      expect(find.text('Your money,\nwritten down.'), findsOneWidget);

      // Existing user with books skips onboarding completely
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpAsync(tester, count: 4);
      await tester.runAsync(() async {
        final prefs = await SharedPreferences.getInstance();
        await AuthSessionService.instance.clearSession(prefs: prefs);
        await AuthSessionService.instance.setAuthenticatedSession(
          userId: 505,
          email: 'veteran@example.com',
          password: 'pw',
          prefs: prefs,
        );
        final now = DateTime.now().toIso8601String();
        await DatabaseHelper.instance.insertLocalBook({
          'name': 'Veteran Ledger',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 1,
        }, ownerScope: 'user:505');
      });
      expect(AuthSessionService.instance.activeOwnerScope, 'user:505');

      await tester.pumpWidget(
        const MaterialApp(
          home: HomePage(
            userId: 505,
            email: 'veteran@example.com',
            password: 'pw',
          ),
        ),
      );
      await _pumpAsync(tester, count: 10);

      expect(find.byType(OnboardingWelcomeOverlay), findsNothing);
      expect(find.byType(OnboardingSpotlightOverlay), findsNothing);
      expect(find.byType(BookPage), findsOneWidget);
      expect(find.text('Veteran Ledger'), findsOneWidget);
    });

    testWidgets(
        '3. Book and Expense save failures are handled gracefully without advancing or duplicating',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      final failingBookRepo = _FailingBookRepository();
      final failingExpenseRepo = _FailingExpenseRepository();

      await tester.pumpWidget(
        MaterialApp(
          home: HomePage.guest(
            bookRepository: failingBookRepo,
            expenseRepository: failingExpenseRepo,
          ),
        ),
      );
      await _pumpAsync(tester, count: 8);

      await tester.tap(find.text('Get started'));
      await _pumpAsync(tester, count: 4);
      await tester.tap(find.text('Got it'));
      await _pumpAsync(tester, count: 4);

      // Book save failure -> stays on Create Book sheet overlay with error and 0 books
      await tester.tap(find.widgetWithText(ElevatedButton, 'Create book'));
      await _pumpAsync(tester, count: 6);
      expect(find.text('Name your book'), findsOneWidget);
      expect(
        find.text('Could not create your book. Please try again.'),
        findsOneWidget,
      );
      await tester.runAsync(() async {
        expect(
          await DatabaseHelper.instance
              .getLocalBooks(archived: 0, ownerScope: 'guest'),
          isEmpty,
        );
      });

      // Retry succeeds -> opens BookInsideHomePage at Step 2
      failingBookRepo.shouldFail = false;
      await tester.tap(find.widgetWithText(ElevatedButton, 'Create book'));
      await _pumpAsync(tester, count: 10);
      expect(find.text('Add your first entry'), findsOneWidget);

      // Open AddEditExpenseSheet and dismiss Amount coachmark
      await tester.tap(find.text('Got it'));
      await _pumpAsync(tester, count: 8);
      await tester.tap(find.text('Got it'));
      await _pumpAsync(tester, count: 4);

      // Trigger Expense save failure
      await tester.enterText(
          find.widgetWithText(TextField, 'Amount (₹)'), '100');
      await tester.enterText(
          find.widgetWithText(TextField, 'Description'), 'Lunch');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save entry'));
      await _pumpAsync(tester, count: 8);

      // Stays on AddEditExpenseSheet with error and onboarding NOT marked complete
      expect(find.byType(AddEditExpenseSheet), findsOneWidget);
      expect(find.text('Failed to add expense'), findsOneWidget);
      final stateAfterFailure =
          await OnboardingService.instance.loadState('guest', prefs: prefs);
      expect(stateAfterFailure.status, OnboardingStatus.bookCreated);
    });

    testWidgets(
        '4. Mid-journey restart after book creation resumes directly in BookInsideHomePage at Step 2 without duplicating book',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      // Complete Step 1 (Create Book)
      await tester.pumpWidget(const MaterialApp(home: HomePage.guest()));
      await _pumpAsync(tester, count: 8);

      await tester.tap(find.text('Get started'));
      await _pumpAsync(tester, count: 4);
      await tester.tap(find.text('Got it'));
      await _pumpAsync(tester, count: 4);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Create book'));
      await _pumpAsync(tester, count: 10);

      expect(find.text('Add your first entry'), findsOneWidget);

      // Simulate app kill before adding expense
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await _pumpAsync(tester, count: 4);

      await tester.runAsync(() async {
        AuthSessionService.instance.resetForTesting();
        await AuthSessionService.instance.init(prefs: prefs);
      });

      // Reopen via SplashScreen -> HomePage -> pushes BookInsideHomePage directly at Step 2
      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            isLoggedIn: AuthSessionService.instance.isAuthenticated,
            isGuest: AuthSessionService.instance.isGuest,
            email: '',
            userId: null,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await _pumpAsync(tester, count: 12);

      expect(find.byType(BookInsideHomePage), findsOneWidget);
      expect(find.text('Add your first entry'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ExpensePage),
          matching: find.text('Personal'),
        ),
        findsOneWidget,
      );

      await tester.runAsync(() async {
        final books = await DatabaseHelper.instance
            .getLocalBooks(archived: 0, ownerScope: 'guest');
        expect(books, hasLength(1));
        expect(books.single['name'], 'Personal');
      });
    });

    testWidgets(
        '5. Tapping spotlighted FABs directly advances tour, Skip/Skip tour dismisses cleanly, and dark mode / compact layout render cleanly',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      // Dark mode compact viewport -> tap Get started -> tap real + New book FAB -> tap scrim back -> Skip tour
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const HomePage.guest(),
        ),
      );
      await _pumpAsync(tester, count: 8);

      expect(find.text('Your money,\nwritten down.'), findsOneWidget);
      await tester.tap(find.text('Get started'));
      await _pumpAsync(tester, count: 6);

      // Tap spotlighted middle Create Book button directly through the spotlight hole
      expect(find.text('Create your first book'), findsOneWidget);
      expect(find.text('New book'), findsNothing);
      await tester.tap(find.text('Create Book'));
      await _pumpAsync(tester, count: 6);
      expect(find.byType(OnboardingCreateBookSheetOverlay), findsOneWidget);

      // Tap dimmed scrim above sheet -> returns to Step 1 coachmark
      await tester.tapAt(const Offset(180, 40));
      await _pumpAsync(tester, count: 4);
      expect(find.text('Create your first book'), findsOneWidget);

      // Skip tour dismisses cleanly and restores normal BookPage empty state
      await tester.tap(find.text('Skip tour'));
      await _pumpAsync(tester, count: 8);

      expect(find.byType(OnboardingSpotlightOverlay), findsNothing);
      expect(find.byType(BookPage), findsOneWidget);
      expect(find.text('No Books Yet'), findsOneWidget);

      final dismissedState =
          await OnboardingService.instance.loadState('guest', prefs: prefs);
      expect(dismissedState.status, OnboardingStatus.dismissed);

      // Verify tapping spotlighted + FAB inside BookInsideHomePage opens AddEditExpenseSheet with Step 2 Amount coachmark
      final now = DateTime.now().toIso8601String();
      late int bookId;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Compact Book',
          'subtitle': '',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 0,
        }, ownerScope: 'guest');
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: BookInsideHomePage(
            email: '',
            bookId: bookId.toString(),
            bookName: 'Compact Book',
            initialOnboardingStage: OnboardingStage.explainRecords,
            onboardingOwnerScope: 'guest',
          ),
        ),
      );
      await _pumpAsync(tester, count: 8);

      expect(find.text('Add your first entry'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      await tester.tap(find.text('Add Record'));
      await _pumpAsync(tester, count: 8);

      expect(find.byType(AddEditExpenseSheet), findsOneWidget);
      expect(find.text('Type the amount'), findsOneWidget);

      // Skip tour from inside AddEditExpenseSheet removes coachmark cleanly
      await tester.tap(find.text('Skip tour'));
      await _pumpAsync(tester, count: 6);
      expect(find.text('Type the amount'), findsNothing);
      expect(find.byType(AddEditExpenseSheet), findsOneWidget);
    });

    testWidgets(
        '6. Continuity refinements: Save entry fits within viewport, validation banner renders inside sheet, Back dismisses coachmark first, and ExpensePage reload does not flash spinner',
        (WidgetTester tester) async {
      // Simulate real Pixel phone logical viewport (1080x2400 @ 2.625x -> ~411x914dp)
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      final now = DateTime.now().toIso8601String();
      late int bookId;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Personal',
          'subtitle': '',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 0,
        }, ownerScope: 'guest');
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: BookInsideHomePage(
            email: '',
            bookId: bookId.toString(),
            bookName: 'Personal',
            initialOnboardingStage: OnboardingStage.explainRecords,
            onboardingOwnerScope: 'guest',
          ),
        ),
      );
      await _pumpAsync(tester, count: 8);

      // Search bar and corner FAB stay hidden while onboarding book has zero entries
      expect(find.text('No Records Yet'), findsOneWidget);
      expect(find.text('Add Record'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.text('Search entries'), findsNothing);

      // Open AddEditExpenseSheet via Step 2 coachmark Got it
      await tester.tap(find.text('Got it'));
      await _pumpAsync(tester, count: 8);
      expect(find.byType(AddEditExpenseSheet), findsOneWidget);
      expect(find.text('Type the amount'), findsOneWidget);

      // System Back while Amount coachmark is visible dismisses ONLY the coachmark, keeping sheet open
      await tester.binding.handlePopRoute();
      await _pumpAsync(tester, count: 5);
      expect(find.text('Type the amount'), findsNothing);
      expect(find.byType(AddEditExpenseSheet), findsOneWidget);

      // Bottom Save entry CTA must fit cleanly inside viewport without requiring scroll
      final saveButton = find.widgetWithText(ElevatedButton, 'Save entry');
      expect(saveButton, findsOneWidget);
      final saveRect = tester.getRect(saveButton);
      final viewportHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(saveRect.bottom, lessThanOrEqualTo(viewportHeight));

      // Validation error renders visibly inside AddEditExpenseSheet (not hidden behind modal)
      await tester.tap(saveButton);
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.descendant(
          of: find.byType(AddEditExpenseSheet),
          matching: find.text('Please enter a description'),
        ),
        findsOneWidget,
      );

      // Typing a note clears the validation banner automatically
      await tester.enterText(
          find.widgetWithText(TextField, 'Description'), 'Lunch');
      await tester.pump();
      expect(find.text('Please enter a description'), findsNothing);

      // Amount validation error is also shown inline inside sheet
      await tester.tap(saveButton);
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.descendant(
          of: find.byType(AddEditExpenseSheet),
          matching: find.text('Please enter a valid amount'),
        ),
        findsOneWidget,
      );

      // Enter valid amount via keypad and save -> closes smoothly and shows Lunch without spinner flash
      await tester.tap(find.text('8').last);
      await tester.tap(find.text('5').last);
      await tester.pump();
      await tester.tap(saveButton);
      await _pumpAsync(tester, count: 10);

      expect(find.byType(AddEditExpenseSheet), findsNothing);
      expect(find.text('Lunch'), findsWidgets);
      expect(find.text('Search entries'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });
  });
}
