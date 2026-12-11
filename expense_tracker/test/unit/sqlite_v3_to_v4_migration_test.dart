import 'dart:io';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/auth_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/test_helpers.dart';

/// Creates a real SQLite v3 database file matching the exact production v3 schema
/// and populates realistic records across all 5 tables.
Future<String> _createV3DatabaseFixture(Directory dir) async {
  final v3Path = p.join(dir.path, 'fixture_v3.db');
  final db = await databaseFactory.openDatabase(
    v3Path,
    options: OpenDatabaseOptions(
      version: 3,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE books (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            server_id INTEGER UNIQUE,
            name TEXT NOT NULL,
            subtitle TEXT,
            archived INTEGER DEFAULT 0,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            synced INTEGER DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE categories (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            server_id INTEGER UNIQUE,
            name TEXT NOT NULL,
            icon TEXT,
            color TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            synced INTEGER DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE expenses (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            server_id INTEGER UNIQUE,
            description TEXT,
            amount REAL,
            credit INTEGER,
            date TEXT NOT NULL,
            book_id INTEGER,
            category_id INTEGER,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            synced INTEGER DEFAULT 0,
            FOREIGN KEY(book_id) REFERENCES books(id) ON DELETE CASCADE,
            FOREIGN KEY(category_id) REFERENCES categories(id) ON DELETE SET NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE investments (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            server_id INTEGER UNIQUE,
            description TEXT NOT NULL,
            amount REAL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            synced INTEGER DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE pending_sync (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            table_name TEXT NOT NULL,
            server_id INTEGER,
            action TEXT NOT NULL,
            created_at TEXT NOT NULL
          )
        ''');
      },
    ),
  );

  const now = '2026-11-20T10:00:00.000';

  // Books: active synced (id 10), active offline (id 11), archived synced (id 12)
  await db.insert('books', {
    'id': 10,
    'server_id': 1001,
    'name': 'Household Ledger',
    'subtitle': 'Monthly',
    'archived': 0,
    'created_at': now,
    'updated_at': now,
    'synced': 1,
  });
  await db.insert('books', {
    'id': 11,
    'server_id': null,
    'name': 'Offline Trip',
    'subtitle': 'Pending upload',
    'archived': 0,
    'created_at': now,
    'updated_at': now,
    'synced': 0,
  });
  await db.insert('books', {
    'id': 12,
    'server_id': 1002,
    'name': 'Archive 2025',
    'subtitle': 'Closed',
    'archived': 1,
    'created_at': now,
    'updated_at': now,
    'synced': 1,
  });

  // Categories: default preset (id 1) + custom synced (id 50)
  await db.insert('categories', {
    'id': 1,
    'server_id': null,
    'name': 'Food',
    'icon': 'Food',
    'color': '#000000',
    'created_at': now,
    'updated_at': now,
    'synced': 1,
  });
  await db.insert('categories', {
    'id': 50,
    'server_id': 5001,
    'name': 'Freelance Gear',
    'icon': 'Shopping',
    'color': '#000000',
    'created_at': now,
    'updated_at': now,
    'synced': 1,
  });

  // Expenses: credit & debit with exact decimals across active and archived books
  await db.insert('expenses', {
    'id': 100,
    'server_id': 2001,
    'description': 'Salary Credit',
    'amount': 1000.10,
    'credit': 1,
    'date': now,
    'book_id': 10,
    'category_id': null,
    'created_at': now,
    'updated_at': now,
    'synced': 1,
  });
  await db.insert('expenses', {
    'id': 101,
    'server_id': null,
    'description': 'Coffee',
    'amount': 0.20,
    'credit': 0,
    'date': now,
    'book_id': 10,
    'category_id': 1,
    'created_at': now,
    'updated_at': now,
    'synced': 0,
  });
  await db.insert('expenses', {
    'id': 102,
    'server_id': null,
    'description': 'Microphone',
    'amount': 123.45,
    'credit': 0,
    'date': now,
    'book_id': 11,
    'category_id': 50,
    'created_at': now,
    'updated_at': now,
    'synced': 0,
  });
  await db.insert('expenses', {
    'id': 103,
    'server_id': 2003,
    'description': 'Old Refund',
    'amount': 499.95,
    'credit': 1,
    'date': now,
    'book_id': 12,
    'category_id': 1,
    'created_at': now,
    'updated_at': now,
    'synced': 1,
  });

  // Investments
  await db.insert('investments', {
    'id': 70,
    'server_id': 7001,
    'description': 'Index Fund SIP',
    'amount': 5000.75,
    'created_at': now,
    'updated_at': now,
    'synced': 1,
  });

  // Pending Deletes
  await db.insert('pending_sync', {
    'id': 90,
    'table_name': 'books',
    'server_id': 9999,
    'action': 'DELETE',
    'created_at': now,
  });
  await db.insert('pending_sync', {
    'id': 91,
    'table_name': 'expenses',
    'server_id': 8888,
    'action': 'DELETE',
    'created_at': now,
  });

  await db.close();
  return v3Path;
}

void main() {
  setupTestDatabase();

  late Directory tempDir;
  late String masterV3FixturePath;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('tracklet_v3_migration_test_');
    masterV3FixturePath = await _createV3DatabaseFixture(tempDir);
  });

  tearDownAll(() async {
    await DatabaseHelper.closeDatabase();
    DatabaseHelper.testDatabasePath = inMemoryDatabasePath;
    DatabaseHelper.testMigrationIdentityContext = null;
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  setUp(() async {
    setupTestSharedPreferences();
    AuthSessionService.instance.resetForTesting();
    await AuthStorageService.instance.clearAll();
    await DatabaseHelper.closeDatabase();
    DatabaseHelper.testMigrationIdentityContext = null;
  });

  tearDown(() async {
    DatabaseHelper.allowUninitializedWritesForTesting = true;
    await DatabaseHelper.closeDatabase();
  });

  Future<String> copyV3Fixture(String name) async {
    final target = p.join(tempDir.path, '$name.db');
    File(masterV3FixturePath).copySync(target);
    DatabaseHelper.testDatabasePath = target;
    return target;
  }

  group('SQLite v3 -> v4 Non-Destructive Migration (Copied Fixture)', () {
    test('Case A: Active authenticated user preserves all IDs, FKs, decimals, and claims user:<id>', () async {
      await copyV3Fixture('case_a_active_user');
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 42,
        email: 'naman@example.com',
        password: 'pw123',
        prefs: prefs,
      );

      final dbHelper = DatabaseHelper.instance;
      final db = await dbHelper.database;

      // 1. PRAGMA foreign_key_check must pass with zero violations
      final fkErrors = await dbHelper.runForeignKeyCheck(db);
      expect(fkErrors, isEmpty);

      // 2. Verify schema version is 4
      final versionRes = await db.rawQuery('PRAGMA user_version');
      expect(versionRes.first['user_version'], 4);

      // 3. Verify all row counts and exact IDs preserved
      final activeBooks = await dbHelper.getLocalBooks(archived: 0);
      final archivedBooks = await dbHelper.getLocalBooks(archived: 1);
      expect(activeBooks.length, 2);
      expect(archivedBooks.length, 1);
      expect(activeBooks.map((b) => b['id']).toSet(), {10, 11});
      expect(archivedBooks.first['id'], 12);

      // Verify owner_scope and client_id backfilled
      for (final b in [...activeBooks, ...archivedBooks]) {
        expect(b['owner_scope'], 'user:42');
        expect((b['client_id'] as String).isNotEmpty, isTrue);
      }

      // 4. Verify categories (default flag vs custom)
      final cats = await dbHelper.getLocalCategories();
      expect(cats.length, 2);
      final foodCat = cats.firstWhere((c) => c['id'] == 1);
      final customCat = cats.firstWhere((c) => c['id'] == 50);
      expect(foodCat['is_default'], 1);
      expect(foodCat['client_id'], 'default-food');
      expect(foodCat['owner_scope'], 'user:42');
      expect(customCat['is_default'], 0);
      expect(customCat['owner_scope'], 'user:42');

      // 5. Verify expenses, FKs, and exact decimal minor-unit calculations
      final expBook10 = await dbHelper.getLocalExpensesByBook(10);
      expect(expBook10.length, 2);
      expect(expBook10.map((e) => e['id']).toSet(), {100, 101});
      expect(expBook10.firstWhere((e) => e['id'] == 101)['category']['id'], 1);

      final expBook11 = await dbHelper.getLocalExpensesByBook(11);
      expect(expBook11.length, 1);
      expect(expBook11.first['id'], 102);
      expect(expBook11.first['category']['id'], 50);

      final expBook12 = await dbHelper.getLocalExpensesByBook(12);
      expect(expBook12.length, 1);
      expect(expBook12.first['id'], 103);

      // Exact decimal balance: 1000.10 - 0.20 = 999.90 (book 10)
      expect(await dbHelper.getBookBalance(10), 999.90);
      // Book 11: -123.45
      expect(await dbHelper.getBookBalance(11), -123.45);
      // Total active balance: 999.90 - 123.45 = 876.45 (archived book 12 excluded)
      expect(await dbHelper.getTotalBalance(), 876.45);

      // 6. Verify investments and pending_sync preserved
      final investments = await dbHelper.getLocalInvestments();
      expect(investments.length, 1);
      expect(investments.first['id'], 70);
      expect(investments.first['amount_minor'], 500075);
      expect(investments.first['owner_scope'], 'user:42');

      final pending = await dbHelper.getPendingDeletes();
      expect(pending.length, 2);
      expect(pending.map((p) => p['id']).toSet(), {90, 91});
      expect(pending.every((p) => p['owner_scope'] == 'user:42'), isTrue);
    });

    test('Case B: Logged-out v3 DB isolates records as legacy_unresolved, hides from guest, and recovers on matching login', () async {
      await copyV3Fixture('case_b_logged_out');
      setupTestSharedPreferences(initialValues: {
        'last_logged_in_email': 'Alice@Example.com',
      });
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.init(prefs: prefs);

      final dbHelper = DatabaseHelper.instance;
      final db = await dbHelper.database;
      expect(await dbHelper.runForeignKeyCheck(db), isEmpty);

      // Legacy summary detects all unresolved items and legacy email
      final summary = await dbHelper.getLegacyUnresolvedSummary();
      expect(summary.hasData, isTrue);
      expect(summary.booksCount, 3);
      expect(summary.customCategoriesCount, 1);
      expect(summary.expensesCount, 4);
      expect(summary.investmentsCount, 1);
      expect(summary.pendingDeletesCount, 2);
      expect(summary.legacyEmail, 'alice@example.com');

      // Starting Guest Mode must NOT expose any legacy_unresolved rows
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      expect(await dbHelper.getLocalBooks(archived: 0), isEmpty);
      expect(await dbHelper.getLocalBooks(archived: 1), isEmpty);
      expect(await dbHelper.getLocalInvestments(), isEmpty);
      expect(await dbHelper.getPendingDeletes(), isEmpty);
      expect(await dbHelper.getTotalBalance(), 0.0);

      // Different user (Bob) cannot auto-claim Alice's legacy records
      final bobClaimed = await dbHelper.claimLegacyUnresolvedRecords(
        userId: 99,
        email: 'bob@example.com',
        requireEmailMatch: true,
      );
      expect(bobClaimed, 0);

      // clearNonLegacyData (e.g. switching accounts) must NEVER delete legacy_unresolved
      await dbHelper.clearNonLegacyData();
      expect((await dbHelper.getLegacyUnresolvedSummary()).hasData, isTrue);

      // Matching user (Alice) logs back in -> explicit recovery claims all rows into user:7
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 7,
        email: 'alice@example.com',
        password: 'pw',
        prefs: prefs,
      );
      final aliceClaimed = await dbHelper.claimLegacyUnresolvedRecords(
        userId: 7,
        email: 'alice@example.com',
        requireEmailMatch: true,
      );
      expect(aliceClaimed, 12); // 3 books + 2 cats + 4 expenses + 1 inv + 2 pending_sync

      // Legacy queue is now empty and Alice sees all her preserved books & pending deletes
      expect((await dbHelper.getLegacyUnresolvedSummary()).hasData, isFalse);
      final aliceActive = await dbHelper.getLocalBooks(archived: 0);
      final aliceArchived = await dbHelper.getLocalBooks(archived: 1);
      expect(aliceActive.length, 2);
      expect(aliceArchived.length, 1);
      expect((await dbHelper.getPendingDeletes()).length, 2);
      expect(await dbHelper.runForeignKeyCheck(db), isEmpty);
    });

    test('Case C: Uncertain ownership without last_logged_in_email stays isolated until explicit recovery or discard', () async {
      await copyV3Fixture('case_c_uncertain');
      // No session and no last_logged_in_email
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.init(prefs: prefs);

      final dbHelper = DatabaseHelper.instance;
      final db = await dbHelper.database;
      expect(await dbHelper.runForeignKeyCheck(db), isEmpty);

      final summary = await dbHelper.getLegacyUnresolvedSummary();
      expect(summary.hasData, isTrue);
      expect(summary.legacyEmail, isNull);

      // Automatic email-matched claim refuses to guess
      final autoClaimed = await dbHelper.claimLegacyUnresolvedRecords(
        userId: 55,
        email: 'someone@example.com',
        requireEmailMatch: true,
      );
      expect(autoClaimed, 0);

      // Explicit user-confirmed claim (requireEmailMatch: false) succeeds cleanly
      final explicitClaimed = await dbHelper.claimLegacyUnresolvedRecords(
        userId: 55,
        email: 'someone@example.com',
        requireEmailMatch: false,
      );
      expect(explicitClaimed, 12);
      expect((await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:55')).length, 2);
      expect(await dbHelper.runForeignKeyCheck(db), isEmpty);
    });

    test('Production guard rejects uninitialized writes and reclassifies unscoped rows to legacy_unresolved on open', () async {
      final guardDbPath = p.join(tempDir.path, 'guard_and_reclassify.db');
      DatabaseHelper.testDatabasePath = guardDbPath;
      DatabaseHelper.allowUninitializedWritesForTesting = false;

      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.init(prefs: prefs);
      expect(AuthSessionService.instance.mode, SessionMode.uninitialized);

      final dbHelper = DatabaseHelper.instance;
      final db = await dbHelper.database;
      final now = DateTime.now().toIso8601String();

      // 1. Uninitialized production writes must throw StateError (never write 'unscoped')
      await expectLater(
        () => dbHelper.insertLocalBook({
          'name': 'Forbidden Unscoped',
          'created_at': now,
          'updated_at': now,
        }),
        throwsStateError,
      );
      await expectLater(
        () => dbHelper.insertLocalInvestment({
          'description': 'Forbidden Inv',
          'amount': 10.0,
          'created_at': now,
          'updated_at': now,
        }),
        throwsStateError,
      );
      await expectLater(
        () => dbHelper.logPendingDelete('books', 123),
        throwsStateError,
      );

      // 2. Simulate legacy/anomalous 'unscoped' rows across all 5 tables + duplicate default category
      // Existing legacy_unresolved default Food category (id 1)
      final existingLegacyCatId = await db.insert('categories', {
        'client_id': 'default-food',
        'owner_scope': 'legacy_unresolved',
        'is_default': 1,
        'name': 'Food',
        'icon': 'Food',
        'color': '#000000',
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      });
      // Unscoped duplicate default Food category + unscoped custom category
      final unscopedDefaultCatId = await db.insert('categories', {
        'client_id': 'default-food',
        'owner_scope': 'unscoped',
        'is_default': 1,
        'name': 'Food',
        'icon': 'Food',
        'color': '#000000',
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      });
      final unscopedCustomCatId = await db.insert('categories', {
        'client_id': 'custom-unscoped-uuid',
        'owner_scope': 'unscoped',
        'is_default': 0,
        'name': 'Custom Unscoped',
        'icon': 'Shopping',
        'color': '#000000',
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final bookId = await db.insert('books', {
        'name': 'Stray Unscoped Book',
        'subtitle': 'Orphaned',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final exp1Id = await db.insert('expenses', {
        'description': 'Stray Default Cat Expense',
        'amount': 42.50,
        'amount_minor': 4250,
        'credit': 0,
        'date': now,
        'book_id': bookId,
        'category_id': unscopedDefaultCatId,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final exp2Id = await db.insert('expenses', {
        'description': 'Stray Custom Cat Expense',
        'amount': 10.25,
        'amount_minor': 1025,
        'credit': 1,
        'date': now,
        'book_id': bookId,
        'category_id': unscopedCustomCatId,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final invId = await db.insert('investments', {
        'description': 'Stray Investment',
        'amount': 750.80,
        'amount_minor': 75080,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });
      final pendingId = await db.insert('pending_sync', {
        'table_name': 'books',
        'server_id': 6543,
        'action': 'DELETE',
        'created_at': now,
      });

      // Reopen DB in production mode -> onOpen detects and reclassifies all 5 tables
      await DatabaseHelper.closeDatabase();
      final reopenedDb = await dbHelper.database;

      final summary = await dbHelper.getLegacyUnresolvedSummary();
      expect(summary.booksCount, 1);
      expect(summary.customCategoriesCount, 1);
      expect(summary.expensesCount, 2);
      expect(summary.investmentsCount, 1);
      expect(summary.pendingDeletesCount, 1);
      expect(await dbHelper.getAppMeta(DatabaseHelper.metaLegacyRecoveryNeeded), '1');

      // Default uninitialized reads must NOT leak legacy_unresolved rows
      expect(await dbHelper.getLocalBookById(bookId), isNull);
      expect(await dbHelper.getLocalExpenseById(exp1Id), isNull);
      expect(await dbHelper.getLocalInvestmentById(invId), isNull);

      // Verify IDs, relationships, financial values, and pending_sync preserved under legacy_unresolved
      const legacyScope = AuthSessionService.legacyUnresolvedScope;
      final bookRow =
          await dbHelper.getLocalBookById(bookId, ownerScope: legacyScope);
      expect(bookRow!['owner_scope'], 'legacy_unresolved');

      final exp1Row =
          await dbHelper.getLocalExpenseById(exp1Id, ownerScope: legacyScope);
      expect(exp1Row!['category']['id'], existingLegacyCatId); // remapped safely without collision
      expect(exp1Row['amount_minor'], 4250);

      final exp2Row =
          await dbHelper.getLocalExpenseById(exp2Id, ownerScope: legacyScope);
      expect(exp2Row!['category']['id'], unscopedCustomCatId);
      expect(exp2Row['amount_minor'], 1025);

      final invRow =
          await dbHelper.getLocalInvestmentById(invId, ownerScope: legacyScope);
      expect(invRow!['owner_scope'], 'legacy_unresolved');
      expect(invRow['amount_minor'], 75080);

      final pendingRows = await dbHelper.getPendingDeletes(ownerScope: 'legacy_unresolved');
      expect(pendingRows.length, 1);
      expect(pendingRows.first['id'], pendingId);
      expect(pendingRows.first['server_id'], 6543);

      // Idempotency: running reclassification a second time updates 0 rows
      expect(await dbHelper.reclassifyUnscopedToLegacyUnresolved(reopenedDb), 0);

      // Reclassified rows are hidden from Guest Mode and pass FK check
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      expect(await dbHelper.getLocalBooks(archived: 0), isEmpty);
      expect(await dbHelper.runForeignKeyCheck(reopenedDb), isEmpty);

      // Guest writes succeed with 'guest' owner_scope
      final guestBookId = await dbHelper.insertLocalBook({
        'name': 'Valid Guest Book',
        'created_at': now,
        'updated_at': now,
      });
      final guestBook = await dbHelper.getLocalBookById(guestBookId);
      expect(guestBook!['owner_scope'], 'guest');
    });
  });
}
