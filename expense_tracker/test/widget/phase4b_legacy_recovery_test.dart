import 'package:expense_tracker/custom_widgets/local_data_attention_card.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/pages/HomePage/book_page.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_helpers.dart';

Future<void> _pumpAsync(WidgetTester tester, {int count = 8, int ms = 40}) async {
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
    ConnectivityService.mockStatus = ConnectivityStatus.offline;
    CurrencyService.currencyNotifier.value = 'INR (₹)';
    dbHelper = DatabaseHelper.instance;
  });

  tearDown(() {
    SyncEngine.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.offline;
  });

  Future<({int bookId, int customCatId, int defaultCatId, int exp1Id, int exp2Id, int invId})>
      seedLegacyData({
    String email = 'old@example.com',
    int? bookServerId,
    int? catServerId,
  }) async {
    const legacy = AuthSessionService.legacyUnresolvedScope;
    final now = DateTime(2026, 12, 9, 10, 0).toIso8601String();

    final defaultCatId = await dbHelper.insertLocalCategory({
      'client_id': 'default-food',
      'is_default': 1,
      'name': 'Food',
      'icon': 'Food',
      'color': '#000000',
      'server_id': catServerId,
      'created_at': now,
      'updated_at': now,
      'synced': catServerId != null ? 1 : 0,
    }, ownerScope: legacy);

    final customCatId = await dbHelper.insertLocalCategory({
      'client_id': 'legacy-custom-cat-1',
      'is_default': 0,
      'name': 'Boutique Hobbies',
      'icon': 'Shopping',
      'color': '#123456',
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: legacy);

    final bookId = await dbHelper.insertLocalBook({
      'client_id': 'legacy-book-1',
      'server_id': bookServerId,
      'name': 'Legacy Household Ledger',
      'subtitle': '2025 Archive',
      'archived': 0,
      'created_at': now,
      'updated_at': now,
      'synced': bookServerId != null ? 1 : 0,
    }, ownerScope: legacy);

    final exp1Id = await dbHelper.insertLocalExpense({
      'client_id': 'legacy-exp-1',
      'description': 'Private Salary Deposit',
      'amount': '1000.50',
      'credit': 1,
      'date': now,
      'book_id': bookId,
      'category_id': defaultCatId,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: legacy);

    final exp2Id = await dbHelper.insertLocalExpense({
      'client_id': 'legacy-exp-2',
      'description': 'Secret Coffee Beans',
      'amount': '0.30',
      'credit': 0,
      'date': now,
      'book_id': bookId,
      'category_id': customCatId,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: legacy);

    final invId = await dbHelper.insertLocalInvestment({
      'client_id': 'legacy-inv-1',
      'description': 'Confidential Sovereign Bonds',
      'amount': 2500.75,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: legacy);

    final db = await dbHelper.database;
    await db.insert('pending_sync', {
      'table_name': 'books',
      'server_id': 9101,
      'client_id': 'legacy-deleted-book-9101',
      'owner_scope': legacy,
      'action': 'DELETE',
      'created_at': now,
    });
    await dbHelper.setAppMeta(DatabaseHelper.metaLegacyUnresolvedEmail, email);
    await dbHelper.setAppMeta(DatabaseHelper.metaLegacyRecoveryNeeded, '1');

    return (
      bookId: bookId,
      customCatId: customCatId,
      defaultCatId: defaultCatId,
      exp1Id: exp1Id,
      exp2Id: exp2Id,
      invId: invId,
    );
  }

  Future<void> seedGuestAndOtherUserData() async {
    final now = DateTime.now().toIso8601String();
    await dbHelper.insertLocalBook({
      'name': 'Guest Safe Book',
      'archived': 0,
      'created_at': now,
      'updated_at': now,
    }, ownerScope: 'guest');
    await dbHelper.insertLocalBook({
      'name': 'User 99 Safe Book',
      'archived': 0,
      'created_at': now,
      'updated_at': now,
    }, ownerScope: 'user:99');
    await dbHelper.logPendingDelete('books', 9901, ownerScope: 'user:99');
  }

  group('Phase 4B: Summary, Collision-Safe Claim & Rollback (Unit)', () {
    test('1. getLegacyUnresolvedSummary computes exact counts and integer minor-unit totals', () async {
      await seedLegacyData();

      final summary = await dbHelper.getLegacyUnresolvedSummary();
      expect(summary.hasData, isTrue);
      expect(summary.booksCount, 1);
      expect(summary.categoriesCount, 2);
      expect(summary.customCategoriesCount, 1);
      expect(summary.expensesCount, 2);
      expect(summary.investmentsCount, 1);
      expect(summary.pendingDeletesCount, 1);
      expect(summary.totalIncomeMinor, 100050);
      expect(summary.totalExpensesMinor, 30);
      expect(summary.netBalanceMinor, 100020);
      expect(summary.totalInvestmentsMinor, 250075);
      expect(summary.totalIncome, 1000.50);
      expect(summary.totalExpenses, 0.30);
      expect(summary.netBalance, 1000.20);
      expect(summary.totalInvestments, 2500.75);
    });

    test('7 & 14. Claim merges equivalent canonical default categories cleanly and passes PRAGMA foreign_key_check', () async {
      final seeded = await seedLegacyData();
      final now = DateTime.now().toIso8601String();

      // Authenticated user:10 already has seeded canonical default Food category
      final existingDefaultFoodId = await dbHelper.insertLocalCategory({
        'client_id': 'default-food',
        'is_default': 1,
        'name': 'Food',
        'icon': 'Food',
        'color': '#000000',
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: 'user:10');

      await dbHelper.claimLegacyUnresolvedRecords(
        userId: 10,
        email: 'user10@example.com',
        requireEmailMatch: false,
      );

      final db = await dbHelper.database;
      expect(await dbHelper.runForeignKeyCheck(db), isEmpty);
      expect((await dbHelper.getLegacyUnresolvedSummary()).hasData, isFalse);

      // Default category Food was merged cleanly without duplicating client_id = 'default-food',
      // and legacy exp1 now references existingDefaultFoodId!
      final exp1 = await dbHelper.getLocalExpenseById(seeded.exp1Id, ownerScope: 'user:10');
      expect(exp1, isNotNull);
      expect(exp1!['category_id'], existingDefaultFoodId);
      expect(exp1['book_id'], seeded.bookId);

      final exp2 = await dbHelper.getLocalExpenseById(seeded.exp2Id, ownerScope: 'user:10');
      expect(exp2!['category_id'], seeded.customCatId);

      // Custom category kept its ID and data
      final customCat = await dbHelper.getLocalCategoryById(seeded.customCatId, ownerScope: 'user:10');
      expect(customCat!['name'], 'Boutique Hobbies');
    });

    test('8. Custom category client_id collision preserves BOTH custom categories with fresh client UUID', () async {
      final seeded = await seedLegacyData();
      final now = DateTime.now().toIso8601String();

      // User:10 already has an unrelated custom category sharing the same client_id!
      final user10CustomCatId = await dbHelper.insertLocalCategory({
        'client_id': 'legacy-custom-cat-1',
        'is_default': 0,
        'name': 'Existing Auth Category',
        'icon': 'Home',
        'color': '#AAAAAA',
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: 'user:10');

      await dbHelper.claimLegacyUnresolvedRecords(
        userId: 10,
        email: 'user10@example.com',
        requireEmailMatch: false,
      );

      final db = await dbHelper.database;
      expect(await dbHelper.runForeignKeyCheck(db), isEmpty);

      // Both custom categories survive intact under user:10!
      final preservedAuthCat = await dbHelper.getLocalCategoryById(user10CustomCatId, ownerScope: 'user:10');
      final preservedLegacyCat = await dbHelper.getLocalCategoryById(seeded.customCatId, ownerScope: 'user:10');
      expect(preservedAuthCat!['name'], 'Existing Auth Category');
      expect(preservedAuthCat['client_id'], 'legacy-custom-cat-1');
      expect(preservedLegacyCat!['name'], 'Boutique Hobbies');
      expect(preservedLegacyCat['client_id'], isNot('legacy-custom-cat-1'));

      // Expense 2 still points to Boutique Hobbies
      final exp2 = await dbHelper.getLocalExpenseById(seeded.exp2Id, ownerScope: 'user:10');
      expect(exp2!['category_id'], seeded.customCatId);
    });

    test('9 & 10. Server-ID and client-ID conflicts roll back the entire claim transaction cleanly', () async {
      final seeded = await seedLegacyData(catServerId: 301);
      final now = DateTime.now().toIso8601String();

      // Target user:10 already has canonical default Food with a DIFFERENT server_id (999)
      await dbHelper.insertLocalCategory({
        'client_id': 'default-food',
        'is_default': 1,
        'name': 'Food',
        'icon': 'Food',
        'color': '#000000',
        'server_id': 999,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: 'user:10');

      // Also seed an existing book with client_id = 'legacy-book-1' in user:10
      await dbHelper.insertLocalBook({
        'client_id': 'legacy-book-1',
        'name': 'Existing User10 Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: 'user:10');

      await expectLater(
        () => dbHelper.claimLegacyUnresolvedRecords(
          userId: 10,
          email: 'user10@example.com',
          requireEmailMatch: false,
        ),
        throwsA(isA<LegacyClaimConflictException>()),
      );

      // Entire transaction rolled back: ALL legacy records remain in legacy_unresolved!
      final summaryAfter = await dbHelper.getLegacyUnresolvedSummary();
      expect(summaryAfter.booksCount, 1);
      expect(summaryAfter.expensesCount, 2);
      expect(summaryAfter.investmentsCount, 1);
      expect(summaryAfter.pendingDeletesCount, 1);
      expect(await dbHelper.getLocalBookById(seeded.bookId, ownerScope: 'legacy_unresolved'), isNotNull);
      expect(await dbHelper.getLocalExpensesByBook(seeded.bookId, ownerScope: 'legacy_unresolved'), hasLength(2));
      expect(await dbHelper.getAppMeta(DatabaseHelper.metaLegacyRecoveryNeeded), '1');
      expect(await dbHelper.runForeignKeyCheck(), isEmpty);
    });
  });

  group('Phase 4B: Recovery Banner, Review, Claim, Postpone & Discard (Widget)', () {
    testWidgets('2, 3, 4 & 5. Recovery prompt shows counts/totals only without leaking details until Review, hides when empty, and Postpone works per-session', (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 10,
        email: 'user10@example.com',
        password: 'pw',
        prefs: prefs,
      );

      // 3. No unresolved data -> no recovery banner
      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user10@example.com', password: 'pw'),
        ),
      );
      await _pumpAsync(tester);
      expect(find.byType(LocalDataAttentionCard), findsNothing);

      // Unmount cleanly before seeding legacy data
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await _pumpAsync(tester, count: 4);

      await tester.runAsync(() => seedLegacyData());

      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user10@example.com', password: 'pw'),
        ),
      );
      await _pumpAsync(tester, count: 10);

      // 2. Banner displays aggregate counts & totals, NEVER sensitive transaction descriptions
      expect(find.byType(LocalDataAttentionCard), findsOneWidget);
      expect(find.text('1 books'), findsOneWidget);
      expect(find.text('2 expenses'), findsOneWidget);
      expect(find.text('1 investments'), findsOneWidget);
      expect(find.textContaining('1,000.50'), findsOneWidget);
      expect(find.text('Private Salary Deposit'), findsNothing);
      expect(find.text('Secret Coffee Beans'), findsNothing);
      expect(find.text('Confidential Sovereign Bonds'), findsNothing);

      // 5. Tapping Review reveals detailed records cleanly
      await tester.tap(find.text('Review'));
      await _pumpAsync(tester, count: 12);

      expect(find.text('Review Unresolved Local Records'), findsOneWidget);
      final sheetScrollable = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(
        find.text('Legacy Household Ledger'),
        120,
        scrollable: sheetScrollable,
      );
      expect(find.text('Legacy Household Ledger'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Private Salary Deposit'),
        120,
        scrollable: sheetScrollable,
      );
      expect(find.text('Private Salary Deposit'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Secret Coffee Beans'),
        120,
        scrollable: sheetScrollable,
      );
      expect(find.text('Secret Coffee Beans'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Confidential Sovereign Bonds'),
        120,
        scrollable: sheetScrollable,
      );
      expect(find.text('Confidential Sovereign Bonds'), findsOneWidget);

      // 4. Postpone dismisses for current session while keeping records & metadata intact
      await tester.tap(find.text('Postpone').last);
      await _pumpAsync(tester, count: 8);

      expect(find.byType(LocalDataAttentionCard), findsNothing);
      expect(AuthSessionService.instance.legacyRecoveryPostponed, isTrue);

      await tester.runAsync(() async {
        expect((await dbHelper.getLegacyUnresolvedSummary()).hasData, isTrue);
        expect(await dbHelper.getAppMeta(DatabaseHelper.metaLegacyRecoveryNeeded), '1');
      });

      // Re-initializing session (simulating new app session / login) shows recovery prompt again
      await tester.runAsync(() async {
        AuthSessionService.instance.resetForTesting();
        await AuthSessionService.instance.init(prefs: prefs);
      });
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await _pumpAsync(tester, count: 4);
      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user10@example.com', password: 'pw'),
        ),
      );
      await _pumpAsync(tester, count: 10);
      expect(find.byType(LocalDataAttentionCard), findsOneWidget);
    });

    testWidgets('6, 9, 12 & 13. Explicit Claim moves records after confirmation, triggers post-commit sync, preserves pending deletes & resolves server_id sync conflict cleanly', (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      final seeded = await tester.runAsync(() async {
        await seedGuestAndOtherUserData();
        return await seedLegacyData(bookServerId: 500, email: 'other@example.com');
      });

      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 10,
        email: 'user10@example.com',
        password: 'pw',
        prefs: prefs,
      );

      // Simulate a legacy server_id conflict surfaced during initial sync
      SyncEngine.recordConflict(
        const SyncConflict(
          tableName: 'books',
          serverId: 500,
          existingOwnerScope: AuthSessionService.legacyUnresolvedScope,
          attemptedOwnerScope: 'user:10',
          message: 'Server ID 500 belongs to legacy_unresolved.',
        ),
      );

      bool claimCommittedBeforeSync = false;
      int syncCallCount = 0;
      // Keep offline during BookPage mount so initial connectivity stream does not fire sync;
      // switch online right before confirming Claim to verify post-commit sync fires once.
      ConnectivityService.mockStatus = ConnectivityStatus.offline;
      SyncEngine.markInitialSyncStarted();
      SyncEngine.syncAllHandler = (auth, {client}) async {
        syncCallCount++;
        final legacyLeft = await dbHelper.getLegacyUnresolvedSummary();
        final claimedBook = await dbHelper.getLocalBookById(seeded!.bookId, ownerScope: 'user:10');
        claimCommittedBeforeSync = !legacyLeft.hasData && claimedBook != null;
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user10@example.com', password: 'pw'),
        ),
      );
      await _pumpAsync(tester, count: 10);

      expect(find.byType(LocalDataAttentionCard), findsOneWidget);

      // Tap Claim -> explicit confirmation dialog shows account email, totals & cloud explanation
      await tester.ensureVisible(find.text('Claim'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Claim'));
      await tester.pumpAndSettle();

      expect(find.text('Claim Records to Account?'), findsOneWidget);
      expect(find.text('Receiving account: user10@example.com'), findsOneWidget);

      ConnectivityService.mockStatus = ConnectivityStatus.wifi;
      await tester.tap(find.text('Confirm Claim'));
      await _pumpAsync(tester, count: 25);

      // Post-claim state verified: Legacy section is gone while Guest section stays independent
      expect(find.text('Previous Local Records Need Review'), findsNothing);
      expect(find.text('Guest Mode Data Ready to Back Up'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Legacy Household Ledger'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Legacy Household Ledger'), findsOneWidget);
      expect(syncCallCount, 1);
      expect(claimCommittedBeforeSync, isTrue);
      expect(SyncEngine.lastSyncConflicts, isEmpty);

      await tester.runAsync(() async {
        expect((await dbHelper.getLegacyUnresolvedSummary()).hasData, isFalse);
        expect(await dbHelper.getLocalBookById(seeded!.bookId, ownerScope: 'user:10'), isNotNull);
        expect(await dbHelper.getLocalExpensesByBook(seeded.bookId, ownerScope: 'user:10'), hasLength(2));
        expect(await dbHelper.getLocalInvestments(ownerScope: 'user:10'), hasLength(1));
        final userPending = await dbHelper.getPendingDeletes(ownerScope: 'user:10');
        expect(userPending.any((p) => p['server_id'] == 9101), isTrue);

        // Guest & User 99 remain untouched
        expect((await dbHelper.getLocalBooks(archived: 0, ownerScope: 'guest')).single['name'], 'Guest Safe Book');
        expect((await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:99')).single['name'], 'User 99 Safe Book');
        expect((await dbHelper.getPendingDeletes(ownerScope: 'user:99')).single['server_id'], 9901);
        expect(await dbHelper.runForeignKeyCheck(), isEmpty);
      });
    });

    testWidgets('11 & 12. Explicit Discard removes ONLY legacy_unresolved after confirmation and leaves other scopes intact', (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      await tester.runAsync(() async {
        await seedGuestAndOtherUserData();
        await seedLegacyData();
      });

      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 10,
        email: 'user10@example.com',
        password: 'pw',
        prefs: prefs,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user10@example.com', password: 'pw'),
        ),
      );
      await _pumpAsync(tester, count: 10);

      await tester.ensureVisible(find.text('Discard'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();

      expect(find.text('Discard Unresolved Records?'), findsOneWidget);
      await tester.tap(find.text('Discard Permanently'));
      await _pumpAsync(tester, count: 10);

      expect(find.text('Previous Local Records Need Review'), findsNothing);
      expect(find.text('Guest Mode Data Ready to Back Up'), findsOneWidget);

      await tester.runAsync(() async {
        final summary = await dbHelper.getLegacyUnresolvedSummary();
        expect(summary.hasData, isFalse);
        expect(summary.categoriesCount, 0);
        expect(await dbHelper.getPendingDeletes(ownerScope: AuthSessionService.legacyUnresolvedScope), isEmpty);

        // Guest & User 99 untouched
        expect((await dbHelper.getLocalBooks(archived: 0, ownerScope: 'guest')).single['name'], 'Guest Safe Book');
        expect((await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:99')).single['name'], 'User 99 Safe Book');
        expect((await dbHelper.getPendingDeletes(ownerScope: 'user:99')).single['server_id'], 9901);
      });
    });
  });
}
