import 'dart:convert';

import 'package:expense_tracker/custom_widgets/local_data_attention_card.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/pages/HomePage/book_page.dart';
import 'package:expense_tracker/pages/HomePage/guest_migration_sheet.dart';
import 'package:expense_tracker/pages/HomePage/setting_page.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/guest_migration_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_helpers.dart';

Future<void> _pumpAsync(WidgetTester tester, {int count = 12, int ms = 40}) async {
  for (int i = 0; i < count; i++) {
    await tester.runAsync(() => Future.delayed(Duration(milliseconds: ms)));
    await tester.pump(Duration(milliseconds: ms));
  }
}

void main() {
  setupTestDatabase();

  late DatabaseHelper dbHelper;

  setUp(() async {
    setupTestSharedPreferences();
    await resetTestDatabase();
    SyncEngine.resetForTesting();
    GuestMigrationService.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.wifi;
    CurrencyService.currencyNotifier.value = 'INR (₹)';
    SyncEngine.markInitialSyncStarted();
    SyncEngine.syncAllHandler = (_, {client}) async {};
    dbHelper = DatabaseHelper.instance;
  });

  tearDown(() {
    SyncEngine.resetForTesting();
    GuestMigrationService.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.offline;
  });

  Future<void> signInUser({
    required int userId,
    required String email,
    String password = 'pw',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await AuthSessionService.instance.setAuthenticatedSession(
      userId: userId,
      email: email,
      password: password,
      prefs: prefs,
    );
  }

  Future<void> seedGuestData({bool withCustomCategory = true}) async {
    const guest = AuthSessionService.guestOwnerScope;
    final now = DateTime.utc(2026, 12, 9, 10, 0).toIso8601String();

    final catId = await dbHelper.insertLocalCategory({
      'client_id': withCustomCategory ? 'cat-custom-ui' : 'default-food',
      'is_default': withCustomCategory ? 0 : 1,
      'name': withCustomCategory ? 'Hobbies' : 'Food',
      'icon': withCustomCategory ? 'palette' : 'Food',
      'color': '#1E4D38',
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: guest);

    final bookId = await dbHelper.insertLocalBook({
      'client_id': 'book-guest-ui',
      'name': 'Guest Travel Ledger',
      'subtitle': 'Offline ledger',
      'archived': 0,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: guest);

    await dbHelper.insertLocalExpense({
      'client_id': 'exp-guest-ui',
      'book_id': bookId,
      'category_id': catId,
      'amount': 240.50,
      'description': 'Private Airport Lunch',
      'credit': 0,
      'date': now,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: guest);

    await dbHelper.insertLocalInvestment({
      'client_id': 'inv-guest-ui',
      'description': 'Secret ETF Hold',
      'amount': 1000.00,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: guest);
  }

  Future<void> seedLegacyData() async {
    const legacy = AuthSessionService.legacyUnresolvedScope;
    final now = DateTime.utc(2026, 12, 9, 9, 0).toIso8601String();
    final bookId = await dbHelper.insertLocalBook({
      'client_id': 'legacy-book-ui',
      'name': 'Legacy Old Book',
      'archived': 0,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: legacy);
    await dbHelper.insertLocalExpense({
      'client_id': 'legacy-exp-ui',
      'book_id': bookId,
      'amount': 50.0,
      'description': 'Legacy Bill',
      'credit': 0,
      'date': now,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: legacy);
  }

  group('Phase 4C Guest-to-Account Migration UI & Flows', () {
    testWidgets('1. Authenticated user with zero guest user data sees neither Guest attention section nor Settings migration tile', (WidgetTester tester) async {
      await tester.runAsync(() async {
        await signInUser(userId: 10, email: 'user10@example.com');
        // Even auto-seeded guest default category should NOT trigger migration UI!
        await dbHelper.insertLocalCategory({
          'client_id': 'default-food',
          'is_default': 1,
          'name': 'Food',
          'icon': 'Food',
          'color': '#000000',
          'created_at': DateTime.utc(2026, 12, 9).toIso8601String(),
          'updated_at': DateTime.utc(2026, 12, 9).toIso8601String(),
          'synced': 0,
        }, ownerScope: AuthSessionService.guestOwnerScope);
      });

      await tester.pumpWidget(
        const MaterialApp(home: BookPage(email: 'user10@example.com', password: 'pw')),
      );
      await _pumpAsync(tester);

      expect(find.byType(LocalDataAttentionCard), findsNothing);
      expect(find.text('Guest Mode Data Ready to Back Up'), findsNothing);

      await tester.pumpWidget(
        const MaterialApp(home: SettingPage(email: 'user10@example.com', password: 'pw')),
      );
      await _pumpAsync(tester);

      expect(find.text('Migrate local guest data'), findsNothing);
    });

    testWidgets('2. Unified card shows summary totals without exposing private items until Review & Migrate, and Migrate Now transitions data', (WidgetTester tester) async {
      await tester.runAsync(() async {
        await signInUser(userId: 10, email: 'user10@example.com');
        await seedGuestData(withCustomCategory: false);
      });

      int migrateCalls = 0;
      GuestMigrationService.clientFactory = () => MockClient((req) async {
            migrateCalls++;
            return http.Response(
              jsonEncode({
                'success': true,
                'categories': [
                  {'clientId': 'default-food', 'serverId': 201, 'status': 'LINKED_EXISTING'},
                ],
                'books': [
                  {'clientId': 'book-guest-ui', 'serverId': 301, 'status': 'CREATED'},
                ],
                'expenses': [
                  {'clientId': 'exp-guest-ui', 'serverId': 401, 'status': 'CREATED'},
                ],
                'investments': [
                  {'clientId': 'inv-guest-ui', 'serverId': 501, 'status': 'CREATED'},
                ],
                'conflicts': [],
              }),
              200,
            );
          });

      await tester.pumpWidget(
        const MaterialApp(home: BookPage(email: 'user10@example.com', password: 'pw')),
      );
      await _pumpAsync(tester);

      // Summary card present without individual item text leaking
      expect(find.text('Local data needs attention'), findsOneWidget);
      expect(find.text('Guest Mode Data Ready to Back Up'), findsOneWidget);
      expect(find.text('Private Airport Lunch'), findsNothing);
      expect(find.text('Secret ETF Hold'), findsNothing);

      // Review & Migrate opens preview modal showing detailed items & Migrate Now button
      await tester.ensureVisible(find.text('Review & Migrate'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review & Migrate'));
      await _pumpAsync(tester, count: 8);

      expect(find.text('Migrate Local Guest Data'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Private Airport Lunch'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Private Airport Lunch'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Secret ETF Hold'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Secret ETF Hold'), findsOneWidget);

      await tester.tap(find.text('Migrate Now'));
      for (int i = 0;
          i < 40 && find.text('Guest Mode Data Ready to Back Up').evaluate().isNotEmpty;
          i++) {
        await _pumpAsync(tester, count: 1);
      }
      await _pumpAsync(tester, count: 4);

      expect(migrateCalls, 1);
      expect(find.text('Guest Mode Data Ready to Back Up'), findsNothing);
      expect(find.text('Guest Travel Ledger'), findsOneWidget);

      await tester.runAsync(() async {
        expect((await dbHelper.getGuestMigrationSummary()).hasMigratableData, isFalse);
        expect((await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:10')).single['server_id'], 301);
        expect(await dbHelper.runForeignKeyCheck(), isEmpty);
      });
    });

    testWidgets('3. Simultaneous Guest + Legacy shows BOTH independent sections; postponing Guest reveals Settings Migrate tile', (WidgetTester tester) async {
      await tester.runAsync(() async {
        await signInUser(userId: 10, email: 'user10@example.com');
        await seedGuestData(withCustomCategory: false);
        await seedLegacyData();
      });

      await tester.pumpWidget(
        const MaterialApp(home: BookPage(email: 'user10@example.com', password: 'pw')),
      );
      await _pumpAsync(tester);

      expect(find.text('Local data needs attention'), findsOneWidget);
      expect(find.text('Guest Mode Data Ready to Back Up'), findsOneWidget);
      expect(find.text('Previous Local Records Need Review'), findsOneWidget);

      // Postpone ONLY Guest section via its 'Not now' button
      await tester.ensureVisible(find.text('Not now'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now'));
      await _pumpAsync(tester);

      // Guest section hides for session while Legacy section remains visible independently!
      expect(find.text('Guest Mode Data Ready to Back Up'), findsNothing);
      expect(find.text('Previous Local Records Need Review'), findsOneWidget);

      // Navigate to Settings -> deferred "Migrate local guest data" tile is visible
      await tester.pumpWidget(
        const MaterialApp(home: SettingPage(email: 'user10@example.com', password: 'pw')),
      );
      await _pumpAsync(tester);
      expect(find.text('Migrate local guest data'), findsOneWidget);
    });

    testWidgets('4. Conflict resolution sheet shows Keep Both, Move Expenses to Other & local-only Discard warning', (WidgetTester tester) async {
      await tester.runAsync(() async {
        await signInUser(userId: 10, email: 'user10@example.com');
        await seedGuestData(withCustomCategory: true);
      });

      // Run a partial migration where Custom Category ("Hobbies") conflicts
      GuestMigrationService.clientFactory = () => MockClient((_) async {
            return http.Response(
              jsonEncode({
                'success': true,
                'categories': [],
                'books': [
                  {'clientId': 'book-guest-ui', 'serverId': 301, 'status': 'CREATED'},
                ],
                'expenses': [
                  {'clientId': 'exp-guest-ui', 'serverId': 401, 'status': 'CREATED'},
                ],
                'investments': [
                  {'clientId': 'inv-guest-ui', 'serverId': 501, 'status': 'CREATED'},
                ],
                'conflicts': [
                  {
                    'entityType': 'CATEGORY',
                    'clientId': 'cat-custom-ui',
                    'existingServerId': 88,
                    'reason': 'Category already modified on server',
                  },
                ],
              }),
              200,
            );
          });

      await tester.runAsync(() async {
        await GuestMigrationService.instance.migrateGuestData();
      });

      await tester.pumpWidget(
        const MaterialApp(home: BookPage(email: 'user10@example.com', password: 'pw')),
      );
      await _pumpAsync(tester);

      // Investment (independent) moved to user:10; Book + Category + Expense stayed held in guest!
      expect(find.text('Resolve Conflicts'), findsOneWidget);
      await tester.ensureVisible(find.text('Resolve Conflicts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resolve Conflicts'));
      await _pumpAsync(tester, count: 10);

      expect(find.text('Resolve Migration Conflicts'), findsOneWidget);
      expect(find.text('Keep Both'), findsOneWidget);
      expect(find.text('Move Expenses to Other'), findsOneWidget);
      expect(find.text('Discard Local Copy'), findsOneWidget);

      // Tapping Discard Local Copy reveals explicit local-only confirmation text
      await tester.tap(find.text('Discard Local Copy'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Any existing or previously uploaded record in your cloud account will NOT be deleted.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Now choose "Move Expenses to Other"
      await tester.tap(find.text('Move Expenses to Other'));
      await _pumpAsync(tester, count: 10);

      await tester.runAsync(() async {
        final guestCats = await dbHelper.getLocalCategories(ownerScope: AuthSessionService.guestOwnerScope);
        final otherCat = guestCats.singleWhere((c) => c['client_id'] == 'default-other');
        final guestExps = await dbHelper.getLocalExpensesByBook(
          (await dbHelper.getLocalBooks(archived: 0, ownerScope: AuthSessionService.guestOwnerScope)).single['id'] as int,
          ownerScope: AuthSessionService.guestOwnerScope,
        );
        expect(guestExps.single['category_id'], otherCat['id']);
      });
    });

    testWidgets('5. Cross-account warning blocks silent Account B inheritance and offers Fresh Copy reset', (WidgetTester tester) async {
      await tester.runAsync(() async {
        await signInUser(userId: 10, email: 'user10@example.com');
        await seedGuestData(withCustomCategory: false);
        await dbHelper.prepareGuestMigrationAttempt(userId: 10, email: 'user10@example.com');
        // Switch to Account B (user 20)
        await signInUser(userId: 20, email: 'user20@example.com');
      });

      await tester.pumpWidget(
        const MaterialApp(home: BookPage(email: 'user20@example.com', password: 'pw')),
      );
      await _pumpAsync(tester);

      expect(find.text('Keep Pending for user10@example.com'), findsOneWidget);
      expect(find.text('Migrate as Fresh Copy'), findsOneWidget);

      await tester.ensureVisible(find.text('Migrate as Fresh Copy'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Migrate as Fresh Copy'));
      await tester.pumpAndSettle();

      expect(find.text('Pending Migration for Another Account'), findsOneWidget);
      expect(find.textContaining('Create Fresh Copies & Migrate'), findsOneWidget);

      await tester.tap(find.text('Keep Pending'));
      await tester.pumpAndSettle();

      // Verify guest book client_id remained untouched while user chose Keep Pending
      await tester.runAsync(() async {
        final b = (await dbHelper.getLocalBooks(archived: 0, ownerScope: AuthSessionService.guestOwnerScope)).single;
        expect(b['client_id'], 'book-guest-ui');
      });
    });

    testWidgets('6. Stalled operation dialog displays active operation details clearly', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  GuestMigrationFlow.showStalledOperationsDialog(
                    context,
                    [
                      ActiveOperationSnapshot(
                        operationId: 7,
                        operationType: 'SyncEngine.syncAll',
                        ownerScope: 'user:10',
                        startedAt: DateTime.now().toUtc().subtract(const Duration(seconds: 25)),
                        stage: 'sync_expenses',
                        isStalled: true,
                      ),
                    ],
                  );
                },
                child: const Text('Show Stalled'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Stalled'));
      await tester.pumpAndSettle();

      expect(find.text('Background Sync Still Finishing'), findsOneWidget);
      expect(find.textContaining('SyncEngine.syncAll'), findsOneWidget);
      expect(find.textContaining('sync_expenses'), findsOneWidget);
    });
  });
}
