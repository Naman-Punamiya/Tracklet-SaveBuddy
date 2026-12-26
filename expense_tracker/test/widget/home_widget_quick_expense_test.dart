import 'dart:async';
import 'dart:convert';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/expense_page.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/quick_expense_page.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/auth_storage_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/home_widget_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_helpers.dart';

class _FakeHomeWidgetAdapter implements HomeWidgetAdapter {
  final Map<String, dynamic> storage = {};
  final List<String> updatedWidgets = [];
  final List<int> installedWidgetIds;
  final StreamController<Uri?> _clickController =
      StreamController<Uri?>.broadcast();
  Uri? initialUri;
  bool throwOnUpdate = false;

  _FakeHomeWidgetAdapter({this.installedWidgetIds = const []});

  @override
  Future<bool> isPlatformSupported() async => true;

  @override
  Future<T?> getWidgetData<T>(String id, {T? defaultValue}) async {
    final val = storage[id];
    if (val is T) return val;
    return defaultValue;
  }

  @override
  Future<Uri?> initiallyLaunchedFromHomeWidget() async => initialUri;

  @override
  Future<bool?> saveWidgetData<T>(String id, T? data) async {
    if (data == null) {
      storage.remove(id);
    } else {
      storage[id] = data;
    }
    return true;
  }

  @override
  Future<bool> requestPinWidget({
    String? androidName,
    String? qualifiedAndroidName,
  }) async =>
      true;

  @override
  Future<bool?> updateWidget({
    String? androidName,
    String? qualifiedAndroidName,
  }) async {
    if (throwOnUpdate) {
      throw Exception('Simulated RemoteViews update failure');
    }
    updatedWidgets.add(qualifiedAndroidName ?? androidName ?? '');
    return true;
  }

  @override
  Stream<Uri?> get widgetClicked => _clickController.stream;

  @override
  Future<List<int>> getInstalledWidgetIds() async => installedWidgetIds;

  @override
  Future<void> openMainApp() async {}

  @override
  Future<void> closePopup() async {}

  Future<void> dispose() async {
    await _clickController.close();
  }
}

class _TrackingExpenseRepo extends ExpenseRepository {
  int addCalls = 0;
  bool shouldFail = false;
  Completer<void>? gate;

  _TrackingExpenseRepo({super.client});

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
    addCalls++;
    if (gate != null) {
      await gate!.future;
    }
    if (shouldFail) {
      throw Exception('Simulated DB insert failure');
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

class _AuthSyncMockClient extends http.BaseClient {
  int expensePostCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (request.method == 'POST' && path.contains('/expenses/create')) {
      expensePostCount++;
      return http.StreamedResponse(
        Stream.value(utf8.encode('{"id": 9001}')),
        201,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode('{}')),
      200,
      headers: {'content-type': 'application/json'},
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
    CurrencyService.currencyNotifier.value = 'INR (₹)';
  });

  tearDown(() {
    SyncEngine.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.offline;
    CurrencyService.currencyNotifier.value = 'INR (₹)';
  });

  group('HomeWidgetService & QuickExpensePage', () {
    test(
        '1. Multi-instance book config, deleted book detection, currency/recent refresh, and refresh failure isolation',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      final now = DateTime.now().toIso8601String();
      final book1 = await DatabaseHelper.instance.insertLocalBook({
        'name': 'Personal',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'guest');
      final book2 = await DatabaseHelper.instance.insertLocalBook({
        'name': 'Trip',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'guest');

      await DatabaseHelper.instance.insertLocalExpense({
        'book_id': book2,
        'description': 'Train Ticket',
        'amount': 450.0,
        'amount_minor': 45000,
        'credit': 0,
        'date': now,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'guest');

      final adapter = _FakeHomeWidgetAdapter(installedWidgetIds: [11, 22]);
      final service = HomeWidgetService.forTesting(adapter: adapter);

      await service.setConfiguredBookId(book1, widgetId: 11, prefs: prefs);
      await service.setConfiguredBookId(book2,
          widgetId: 22, prefs: prefs, alsoUpdateGlobalDefault: false);

      expect(adapter.storage[HomeWidgetService.keyDefaultBookName], 'Personal');
      expect(adapter.storage[HomeWidgetService.instanceBookNameKey(11)],
          'Personal');
      expect(
          adapter.storage[HomeWidgetService.instanceBookNameKey(22)], 'Trip');
      expect(adapter.storage[HomeWidgetService.instanceRecentDescKey(22)],
          'Train Ticket');
      expect(adapter.storage[HomeWidgetService.instanceRecentAmountKey(22)],
          '-₹450');
      expect(adapter.updatedWidgets,
          contains(HomeWidgetService.smallWidgetQualifiedName));
      expect(adapter.updatedWidgets,
          contains(HomeWidgetService.mediumWidgetQualifiedName));

      // Delete book2 -> widget 22 detects missing book instead of silently picking book1
      await DatabaseHelper.instance.deleteLocalBook(book2, ownerScope: 'guest');
      final res22 =
          await service.resolveBookForQuickExpense(widgetId: 22, prefs: prefs);
      expect(res22.configuredBookWasDeleted, isTrue);
      expect(res22.selectedBook, isNull);

      // Widget update error never throws out of refreshWidgetState
      adapter.throwOnUpdate = true;
      final ok = await service.refreshWidgetState(prefs: prefs);
      expect(ok, isFalse);

      await adapter.dispose();
    });

    testWidgets(
        '2. QuickExpensePage preselects configured book, focuses amount, validates input, prevents duplicate submit, saves in Guest Mode, and renders in ExpensePage',
        (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      final now = DateTime.now().toIso8601String();
      late int bookId;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Household',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 0,
        }, ownerScope: 'guest');
      });

      final adapter = _FakeHomeWidgetAdapter();
      final widgetService = HomeWidgetService.forTesting(adapter: adapter);
      await tester.runAsync(() async {
        await widgetService.setConfiguredBookId(bookId, prefs: prefs);
      });

      final trackingRepo = _TrackingExpenseRepo();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<bool>(
                      builder: (_) => QuickExpensePage(
                        expenseRepository: trackingRepo,
                        homeWidgetService: widgetService,
                      ),
                    ),
                  );
                },
                child: const Text('Open Quick'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Quick'));
      await _pumpAsync(tester, count: 8);

      // Book preselected & Amount focused
      expect(find.text('Household'), findsOneWidget);
      final amountField = tester.widget<TextField>(
          find.byKey(const Key('quick_expense_amount_field')));
      expect(amountField.focusNode?.hasFocus, isTrue);

      // Invalid & zero amount keep Save disabled and ignore taps
      expect(
        tester
            .widget<ElevatedButton>(
                find.byKey(const Key('quick_expense_save_button')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const Key('quick_expense_save_button')));
      await tester.pump();
      expect(trackingRepo.addCalls, 0);

      await tester.enterText(
          find.byKey(const Key('quick_expense_amount_field')), '0');
      await tester.pump();
      expect(
        tester
            .widget<ElevatedButton>(
                find.byKey(const Key('quick_expense_save_button')))
            .onPressed,
        isNull,
      );

      // Enter valid amount & note; rapid double-tap Save only triggers 1 write
      await tester.enterText(
          find.byKey(const Key('quick_expense_amount_field')), '125.50');
      await tester.enterText(
          find.byKey(const Key('quick_expense_note_field')), 'Bakery');
      adapter.throwOnUpdate = true;
      await tester.tap(find.byKey(const Key('quick_expense_save_button')));
      await tester.tap(find.byKey(const Key('quick_expense_save_button')));
      await _pumpAsync(tester, count: 40);

      expect(trackingRepo.addCalls, 1);

      late List<Map<String, dynamic>> saved;
      await tester.runAsync(() async {
        saved = await DatabaseHelper.instance
            .getLocalExpensesByBook(bookId, ownerScope: 'guest');
      });
      expect(saved, hasLength(1));
      expect(saved.single['description'], 'Bakery');
      expect(saved.single['amount_minor'], 12550);
      expect(saved.single['synced'], 0);

      // Verify saved entry appears immediately inside ExpensePage
      await tester.pumpWidget(
        MaterialApp(
          home: ExpensePage(
            bookId: bookId.toString(),
            bookName: 'Household',
            email: '',
          ),
        ),
      );
      await _pumpAsync(tester, count: 6);
      expect(find.text('Bakery'), findsWidgets);

      await adapter.dispose();
    }, timeout: const Timeout(Duration(seconds: 15)));

    testWidgets(
        '3. QuickExpensePage handles zero books, deleted book prompt, DB write failure, and Authenticated Mode sync',
        (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      final adapter = _FakeHomeWidgetAdapter();
      final widgetService = HomeWidgetService.forTesting(adapter: adapter);

      // Case A: Zero books
      await tester.pumpWidget(
        MaterialApp(home: QuickExpensePage(homeWidgetService: widgetService)),
      );
      await _pumpAsync(tester, count: 6);
      expect(find.text('No Books Yet'), findsOneWidget);
      expect(find.text('Open Books'), findsOneWidget);

      // Case B: Authenticated user with deleted bookId -> shows deleted-book notice, then saves & syncs
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 42,
        email: 'widget@example.com',
        password: 'secret',
        prefs: prefs,
        authStorage: AuthStorageService.instance,
      );
      ConnectivityService.mockStatus = ConnectivityStatus.wifi;

      final now = DateTime.now().toIso8601String();
      late int authBookId;
      await tester.runAsync(() async {
        await widgetService.setConfiguredBookId(99999,
            ownerScope: 'user:42', prefs: prefs);
        authBookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Work',
          'server_id': 777,
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 1,
        }, ownerScope: 'user:42');
      });

      final mockClient = _AuthSyncMockClient();
      final trackingRepo = _TrackingExpenseRepo(client: mockClient);
      trackingRepo.shouldFail = true;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<bool>(
                      builder: (_) => QuickExpensePage(
                        expenseRepository: trackingRepo,
                        homeWidgetService: widgetService,
                      ),
                    ),
                  );
                },
                child: const Text('Open Quick'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Quick'));
      await _pumpAsync(tester, count: 8);

      expect(
        find.text(
            'Your previously selected book was deleted. Please choose another book.'),
        findsOneWidget,
      );

      // Select 'Work' and test DB failure handling
      await tester.tap(find.text('Work'));
      await tester.pump();
      await tester.enterText(
          find.byKey(const Key('quick_expense_amount_field')), '40');
      await tester.pump();
      await tester.tap(find.byKey(const Key('quick_expense_save_button')));
      await _pumpAsync(tester, count: 38);
      expect(
          find.text('Could not save expense. Please try again.'), findsOneWidget);

      // Retry succeeds and triggers cloud sync for authenticated user
      trackingRepo.shouldFail = false;
      await tester.tap(find.byKey(const Key('quick_expense_save_button')));
      await _pumpAsync(tester, count: 42);

      expect(mockClient.expensePostCount, 1);
      late List<Map<String, dynamic>> authSaved;
      await tester.runAsync(() async {
        authSaved = await DatabaseHelper.instance
            .getLocalExpensesByBook(authBookId, ownerScope: 'user:42');
      });
      expect(authSaved, hasLength(1));
      expect(authSaved.single['synced'], 1);

      await adapter.dispose();
    });

    testWidgets(
        '4. QuickExpensePage dialog mode renders over transparent backdrop without full-screen app chrome and saves cleanly',
        (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      final now = DateTime.now().toIso8601String();
      late int bookId;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Wallet',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 0,
        }, ownerScope: 'guest');
      });

      final adapter = _FakeHomeWidgetAdapter();
      final widgetService = HomeWidgetService.forTesting(adapter: adapter);
      await tester.runAsync(() async {
        await widgetService.setConfiguredBookId(bookId, prefs: prefs);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: QuickExpensePage(
            isDialogMode: true,
            homeWidgetService: widgetService,
          ),
        ),
      );
      await _pumpAsync(tester, count: 6);

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.backgroundColor, Colors.transparent);
      expect(find.text('Quick Expense'), findsOneWidget);
      expect(find.text('Wallet'), findsOneWidget);

      await tester.enterText(
          find.byKey(const Key('quick_expense_amount_field')), '75');
      await tester.enterText(
          find.byKey(const Key('quick_expense_note_field')), 'Snack');
      await tester.tap(find.byKey(const Key('quick_expense_save_button')));
      await _pumpAsync(tester, count: 36);

      late List<Map<String, dynamic>> saved;
      await tester.runAsync(() async {
        saved = await DatabaseHelper.instance
            .getLocalExpensesByBook(bookId, ownerScope: 'guest');
      });
      expect(saved, hasLength(1));
      expect(saved.single['description'], 'Snack');
      expect(saved.single['amount_minor'], 7500);

      // Flush 500ms confirmation timer cleanly before test teardown
      await tester.pump(const Duration(milliseconds: 600));
      await adapter.dispose();
    });
  });
}
