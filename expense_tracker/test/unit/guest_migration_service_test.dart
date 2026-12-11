import 'dart:async';
import 'dart:convert';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:expense_tracker/services/guest_migration_models.dart';
import 'package:expense_tracker/services/guest_migration_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../helpers/test_helpers.dart';

void main() {
  setupTestDatabase();

  late DatabaseHelper dbHelper;

  setUp(() async {
    setupTestSharedPreferences();
    await resetTestDatabase();
    SyncEngine.resetForTesting();
    GuestMigrationService.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.wifi;
    dbHelper = DatabaseHelper.instance;
  });

  tearDown(() {
    SyncEngine.resetForTesting();
    GuestMigrationService.resetForTesting();
    DatabaseHelper.debugMigrationTransactionHook = null;
    ConnectivityService.mockStatus = ConnectivityStatus.offline;
  });

  Future<void> signInUser({
    required int userId,
    required String email,
    String password = 'secret',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await AuthSessionService.instance.setAuthenticatedSession(
      userId: userId,
      email: email,
      password: password,
      prefs: prefs,
    );
  }

  Future<({
    int defaultFoodId,
    int customCatId,
    int bookId,
    int expense1Id,
    int expense2Id,
    int investmentId,
  })> seedFullGuestPortfolio({
    String catName = 'Food',
    String catClientId = 'default-food',
    String customCatClientId = 'cat-custom-1',
    String bookClientId = 'book-guest-1',
    String exp1ClientId = 'exp-guest-1',
    String exp2ClientId = 'exp-guest-2',
    String invClientId = 'inv-guest-1',
  }) async {
    const guest = AuthSessionService.guestOwnerScope;
    final now = DateTime.utc(2026, 12, 9, 10, 0).toIso8601String();

    final defaultFoodId = await dbHelper.insertLocalCategory({
      'client_id': catClientId,
      'is_default': 1,
      'name': catName,
      'icon': 'Food',
      'color': '#FF6B35',
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: guest);

    final customCatId = await dbHelper.insertLocalCategory({
      'client_id': customCatClientId,
      'is_default': 0,
      'name': 'Fitness Club',
      'icon': 'fitness_center',
      'color': '#2E8B57',
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: guest);

    final bookId = await dbHelper.insertLocalBook({
      'client_id': bookClientId,
      'name': 'Guest Travel Ledger',
      'subtitle': 'Offline ledger',
      'archived': 0,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: guest);

    final expense1Id = await dbHelper.insertLocalExpense({
      'client_id': exp1ClientId,
      'book_id': bookId,
      'category_id': defaultFoodId,
      'amount': 123.45,
      'description': 'Airport lunch',
      'credit': 0,
      'date': now,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: guest);

    final expense2Id = await dbHelper.insertLocalExpense({
      'client_id': exp2ClientId,
      'book_id': bookId,
      'category_id': customCatId,
      'amount': 500.00,
      'description': 'Travel refund',
      'credit': 1,
      'date': now,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: guest);

    final investmentId = await dbHelper.insertLocalInvestment({
      'client_id': invClientId,
      'description': 'Index ETF',
      'amount': 1250.75,
      'created_at': now,
      'updated_at': now,
      'synced': 0,
    }, ownerScope: guest);

    return (
      defaultFoodId: defaultFoodId,
      customCatId: customCatId,
      bookId: bookId,
      expense1Id: expense1Id,
      expense2Id: expense2Id,
      investmentId: investmentId,
    );
  }

  group('Phase 4C SyncEngine Locking, Permits & Stall Recovery', () {
    test('Repository mutations acquire pre-SQLite DataOpPermit and block when migration lock is active', () async {
      await signInUser(userId: 10, email: 'a@example.com');
      await SyncEngine.acquireMigrationLock('user:10');
      expect(SyncEngine.isMigrationHoldActive, isTrue);

      await expectLater(
        () => BookRepository().addBook(
          'Blocked While Migrating',
          'Offline sub',
          AuthSessionService.instance.basicAuthHeader,
        ),
        throwsA(isA<MigrationLockActiveException>()),
      );

      final books = await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:10');
      expect(books, isEmpty);

      SyncEngine.releaseMigrationLock();
      expect(SyncEngine.isMigrationHoldActive, isFalse);
      expect(SyncEngine.activeOperationsCount, 0);
    });

    test('Duplicate syncAll() calls do not leak DataOpPermit and _runSync async errors always cleanup', () async {
      await signInUser(userId: 10, email: 'a@example.com');
      final gate = Completer<void>();
      int calls = 0;

      SyncEngine.syncAllHandler = (basicAuth, {client}) async {
        calls++;
        await gate.future;
      };

      final header = AuthSessionService.instance.basicAuthHeader;
      final f1 = SyncEngine.syncAll(header);
      final f2 = SyncEngine.syncAll(header);

      expect(calls, 1);
      expect(SyncEngine.activeOperationsCount, 1);
      expect(SyncEngine.isSyncing, isTrue);

      gate.complete();
      await Future.wait([f1, f2]);

      expect(SyncEngine.activeOperationsCount, 0);
      expect(SyncEngine.isSyncing, isFalse);

      // Now test real _runSync path throwing asynchronously via runSyncTestHook
      SyncEngine.syncAllHandler = null;
      SyncEngine.runSyncTestHook = () async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        throw StateError('Simulated _runSync async throw');
      };

      await expectLater(
        SyncEngine.syncAll(header),
        throwsA(isA<StateError>()),
      );
      expect(SyncEngine.isSyncing, isFalse);
      expect(SyncEngine.activeOperationsCount, 0);

      // Lock acquires immediately with zero leaked permits
      await SyncEngine.acquireMigrationLock('user:10');
      SyncEngine.releaseMigrationLock();
    });

    test('Drain timeout marks active operation stalled, prevents premature unlock, and recovers only after finish', () async {
      await signInUser(userId: 10, email: 'a@example.com');
      final sqlWriteGate = Completer<void>();

      SyncEngine.syncAllHandler = (basicAuth, {client}) async {
        await sqlWriteGate.future;
      };

      final syncFuture = SyncEngine.syncAll(AuthSessionService.instance.basicAuthHeader);
      expect(SyncEngine.activeOperationsCount, 1);

      await expectLater(
        () => SyncEngine.acquireMigrationLock(
          'user:10',
          drainTimeout: const Duration(milliseconds: 30),
        ),
        throwsA(
          isA<MigrationSyncBusyException>().having(
            (e) => e.stalledOperations.length,
            'stalledOperations.length',
            1,
          ),
        ),
      );

      // Lock stays held even if releaseMigrationLock is called while stalled op is alive
      expect(SyncEngine.isDrainingStalledOperations, isTrue);
      SyncEngine.releaseMigrationLock();
      expect(SyncEngine.isDrainingStalledOperations, isTrue);
      expect(SyncEngine.getStalledOperationsSnapshot().single.isStalled, isTrue);

      // Second migration attempt must also remain blocked
      await expectLater(
        () => SyncEngine.acquireMigrationLock(
          'user:10',
          drainTimeout: const Duration(milliseconds: 20),
        ),
        throwsA(isA<MigrationSyncBusyException>()),
      );

      // Once stalled operation finishes, release completes cleanly
      sqlWriteGate.complete();
      await syncFuture;

      expect(SyncEngine.activeOperationsCount, 0);
      expect(SyncEngine.isDrainingStalledOperations, isFalse);
      expect(SyncEngine.isMigrationHoldActive, isFalse);
    });
  });

  group('Phase 4C Response Validation & Canonical Identity', () {
    test('Type-safe (entityType, clientId) handles identical UUIDs across entity types & detects malformed/unexpected/contradictory entries', () {
      const sharedUuid = 'same-uuid-1234';
      final snapshotByKey = {
        const MigrationEntityKey(MigrationEntityType.category, sharedUuid): {
          'id': 1,
          'client_id': sharedUuid,
          'is_default': 0,
          'name': 'Custom',
        },
        const MigrationEntityKey(MigrationEntityType.book, sharedUuid): {
          'id': 2,
          'client_id': sharedUuid,
          'name': 'Travel',
        },
      };

      final valid = GuestMigrationService.instance.validateAndClassifyResponse(
        statusCode: 200,
        attemptSeq: 1,
        snapshotByKey: snapshotByKey,
        rawBody: jsonEncode({
          'success': true,
          'categories': [
            {'clientId': sharedUuid, 'serverId': 901, 'status': 'CREATED'},
          ],
          'books': [
            {'clientId': sharedUuid, 'serverId': 902, 'status': 'ALREADY_EXISTS'},
          ],
          'expenses': [],
          'investments': [],
          'conflicts': [],
        }),
      );

      expect(valid.hasAnomalies, isFalse);
      expect(
        valid.resultsByKey[const MigrationEntityKey(MigrationEntityType.category, sharedUuid)]?.disposition,
        ClassifiedDisposition.safeCreated,
      );
      expect(
        valid.resultsByKey[const MigrationEntityKey(MigrationEntityType.book, sharedUuid)]?.disposition,
        ClassifiedDisposition.safeAlreadyExists,
      );

      // Unexpected item & duplicate item & null serverId -> anomalies flagged cleanly
      final anomalous = GuestMigrationService.instance.validateAndClassifyResponse(
        statusCode: 200,
        attemptSeq: 2,
        snapshotByKey: snapshotByKey,
        rawBody: jsonEncode({
          'success': true,
          'categories': [
            {'clientId': sharedUuid, 'serverId': 901, 'status': 'CREATED'},
            {'clientId': sharedUuid, 'serverId': 901, 'status': 'CREATED'},
            {'clientId': 'ghost-extra', 'serverId': 999, 'status': 'CREATED'},
          ],
          'books': [
            {'clientId': sharedUuid, 'serverId': null, 'status': 'CREATED'},
          ],
          'conflicts': [],
        }),
      );
      expect(anomalous.hasAnomalies, isTrue);
      expect(anomalous.unexpectedItems, contains(const MigrationEntityKey(MigrationEntityType.category, 'ghost-extra')));
      expect(
        anomalous.resultsByKey[const MigrationEntityKey(MigrationEntityType.category, sharedUuid)]?.disposition,
        ClassifiedDisposition.duplicateResponse,
      );
      expect(
        anomalous.resultsByKey[const MigrationEntityKey(MigrationEntityType.book, sharedUuid)]?.disposition,
        ClassifiedDisposition.malformed,
      );
    });

    test('LINKED_EXISTING enforces strict 5-invariant check & trim().toLowerCase() normalization', () {
      const catKey = MigrationEntityKey(MigrationEntityType.category, 'default-food');
      // 1. Valid canonical with mixed case & whitespace ("  FoOd  ")
      final ok = GuestMigrationService.instance.validateAndClassifyResponse(
        statusCode: 200,
        attemptSeq: 1,
        snapshotByKey: {
          catKey: {
            'id': 1,
            'client_id': 'default-food',
            'is_default': 1,
            'name': '  FoOd  ',
            'server_id': null,
          },
        },
        rawBody: jsonEncode({
          'success': true,
          'categories': [
            {'clientId': 'default-food', 'serverId': 44, 'status': 'LINKED_EXISTING'},
          ],
          'conflicts': [],
        }),
      );
      expect(ok.resultsByKey[catKey]?.disposition, ClassifiedDisposition.safeLinkedExisting);

      // 2. is_default=1 with non-canonical client_id must be rejected as contradictory
      const forgedKey = MigrationEntityKey(MigrationEntityType.category, 'forged-cid');
      final badCid = GuestMigrationService.instance.validateAndClassifyResponse(
        statusCode: 200,
        attemptSeq: 1,
        snapshotByKey: {
          forgedKey: {
            'id': 2,
            'client_id': 'forged-cid',
            'is_default': 1,
            'name': 'Food',
            'server_id': null,
          },
        },
        rawBody: jsonEncode({
          'success': true,
          'categories': [
            {'clientId': 'forged-cid', 'serverId': 44, 'status': 'LINKED_EXISTING'},
          ],
          'conflicts': [],
        }),
      );
      expect(badCid.resultsByKey[forgedKey]?.disposition, ClassifiedDisposition.contradictory);

      // 3. Incompatible existing server_id must also fail
      final badServerId = GuestMigrationService.instance.validateAndClassifyResponse(
        statusCode: 200,
        attemptSeq: 1,
        snapshotByKey: {
          catKey: {
            'id': 1,
            'client_id': 'default-food',
            'is_default': 1,
            'name': 'Food',
            'server_id': 999,
          },
        },
        rawBody: jsonEncode({
          'success': true,
          'categories': [
            {'clientId': 'default-food', 'serverId': 44, 'status': 'LINKED_EXISTING'},
          ],
          'conflicts': [],
        }),
      );
      expect(badServerId.resultsByKey[catKey]?.disposition, ClassifiedDisposition.contradictory);
    });
  });

  group('Phase 4C Shared Canonical Split, Scope Integrity & End-to-End Flow', () {
    test('Shared canonical default category splits cleanly across safe and blocked books with zero cross-scope FKs', () async {
      await signInUser(userId: 10, email: 'user10@example.com');
      const guest = AuthSessionService.guestOwnerScope;
      final now = DateTime.utc(2026, 12, 9, 10, 0).toIso8601String();

      // Seed existing user:10 canonical Food (server_id = 700)
      await dbHelper.insertLocalCategory({
        'client_id': 'default-food',
        'is_default': 1,
        'name': 'Food',
        'icon': 'Food',
        'color': '#000000',
        'server_id': 700,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: 'user:10');

      // Guest shares ONE mixed-case '  Food ' canonical default category across Book Safe & Book Conflicted
      final guestFoodId = await dbHelper.insertLocalCategory({
        'client_id': 'default-food',
        'is_default': 1,
        'name': '  Food ',
        'icon': 'Food',
        'color': '#000000',
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);

      final safeBookId = await dbHelper.insertLocalBook({
        'client_id': 'book-safe-split',
        'name': 'Safe Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);

      final blockedBookId = await dbHelper.insertLocalBook({
        'client_id': 'book-blocked-split',
        'name': 'Conflicted Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);

      final safeExpId = await dbHelper.insertLocalExpense({
        'client_id': 'exp-safe-split',
        'book_id': safeBookId,
        'category_id': guestFoodId,
        'amount': 45.50,
        'description': 'Safe Lunch',
        'credit': 0,
        'date': now,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);

      final blockedExpId = await dbHelper.insertLocalExpense({
        'client_id': 'exp-blocked-split',
        'book_id': blockedBookId,
        'category_id': guestFoodId,
        'amount': 90.00,
        'description': 'Blocked Lunch',
        'credit': 0,
        'date': now,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);

      final mockClient = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'categories': [
              {'clientId': 'default-food', 'serverId': 700, 'status': 'LINKED_EXISTING'},
            ],
            'books': [
              {'clientId': 'book-safe-split', 'serverId': 801, 'status': 'CREATED'},
            ],
            'expenses': [
              {'clientId': 'exp-safe-split', 'serverId': 901, 'status': 'CREATED'},
              {'clientId': 'exp-blocked-split', 'serverId': 902, 'status': 'CREATED'},
            ],
            'investments': [],
            'conflicts': [
              {
                'entityType': 'BOOK',
                'clientId': 'book-blocked-split',
                'existingServerId': 555,
                'reason': 'Book already modified',
              },
            ],
          }),
          200,
        );
      });

      final outcome = await GuestMigrationService.instance.migrateGuestData(client: mockClient);
      expect(outcome.status, GuestMigrationOutcomeStatus.partialWithConflictsOrFailures);

      // Safe Book + Expense moved to user:10 pointing to user:10's canonical Food
      final migratedBook = await dbHelper.getLocalBookById(safeBookId, ownerScope: 'user:10');
      expect(migratedBook, isNotNull);
      final userExpenses = await dbHelper.getLocalExpensesByBook(safeBookId, ownerScope: 'user:10');
      expect(userExpenses.single['id'], safeExpId);
      final userCats = await dbHelper.getLocalCategories(ownerScope: 'user:10');
      final userFood = userCats.firstWhere((c) => c['client_id'] == 'default-food');
      expect(userExpenses.single['category_id'], userFood['id']);

      // Blocked Book + Expense stay in guest pointing to retained guest Food fallback (server_id = NULL)
      final guestBook = await dbHelper.getLocalBookById(blockedBookId, ownerScope: guest);
      expect(guestBook, isNotNull);
      final guestExps = await dbHelper.getLocalExpensesByBook(blockedBookId, ownerScope: guest);
      expect(guestExps.single['id'], blockedExpId);
      final guestCats = await dbHelper.getLocalCategories(ownerScope: guest);
      final guestFoodFallback = guestCats.singleWhere((c) => c['client_id'] == 'default-food');
      expect(guestFoodFallback['server_id'], isNull);
      expect(guestExps.single['category_id'], guestFoodFallback['id']);

      expect(await dbHelper.runForeignKeyCheck(), isEmpty);
    });

    test('assertTransactionRelationalAndScopeIntegrity detects deliberate cross-scope links and rolls back component atomically', () async {
      await signInUser(userId: 10, email: 'user10@example.com');
      final db = await dbHelper.database;
      final now = DateTime.utc(2026, 12, 9, 10, 0).toIso8601String();

      final userBookId = await dbHelper.insertLocalBook({
        'client_id': 'u-book',
        'name': 'User Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
        'server_id': 11,
      }, ownerScope: 'user:10');
      final userCatId = await dbHelper.insertLocalCategory({
        'client_id': 'u-cat',
        'is_default': 0,
        'name': 'User Cat',
        'icon': 'work',
        'color': '#111111',
        'created_at': now,
        'updated_at': now,
        'synced': 1,
        'server_id': 12,
      }, ownerScope: 'user:10');

      // Deliberately insert guest expense pointing to user:10 book (valid SQLite FK id, INVALID owner_scope!)
      await expectLater(
        db.transaction((txn) async {
          await txn.insert('expenses', {
            'client_id': 'bad-cross-scope-exp',
            'owner_scope': 'guest',
            'book_id': userBookId,
            'category_id': userCatId,
            'amount': 10.0,
            'description': 'Cross-scope violation',
            'credit': 0,
            'date': now,
            'created_at': now,
            'updated_at': now,
            'synced': 0,
          });
          // PRAGMA foreign_key_check itself passes on raw IDs!
          expect(await txn.rawQuery('PRAGMA foreign_key_check'), isEmpty);
          await dbHelper.assertTransactionRelationalAndScopeIntegrity(txn, contextLabel: 'test');
        }),
        throwsA(isA<GuestMigrationIntegrityException>()),
      );

      final persisted = await db.query(
        'expenses',
        where: 'client_id = ?',
        whereArgs: ['bad-cross-scope-exp'],
      );
      expect(persisted, isEmpty);
    });

    test('Full end-to-end migration succeeds, sends exact DTO (no userId, plain decimals), and skips HTTP on empty guest DB', () async {
      await signInUser(userId: 10, email: 'user10@example.com');
      int httpCalls = 0;

      // 1. Empty guest DB -> 0 HTTP requests
      final emptyRes = await GuestMigrationService.instance.migrateGuestData(
        client: MockClient((_) async {
          httpCalls++;
          return http.Response('{}', 200);
        }),
      );
      expect(emptyRes.status, GuestMigrationOutcomeStatus.emptyNoOp);
      expect(httpCalls, 0);

      // 2. Seed full portfolio & migrate
      await seedFullGuestPortfolio();
      late Map<String, dynamic> capturedRequest;

      final fullClient = MockClient((req) async {
        httpCalls++;
        expect(req.url.path.endsWith('/api/sync/migrate'), isTrue);
        capturedRequest = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'success': true,
            'categories': [
              {'clientId': 'default-food', 'serverId': 201, 'status': 'LINKED_EXISTING'},
              {'clientId': 'cat-custom-1', 'serverId': 202, 'status': 'CREATED'},
            ],
            'books': [
              {'clientId': 'book-guest-1', 'serverId': 301, 'status': 'CREATED'},
            ],
            'expenses': [
              {'clientId': 'exp-guest-1', 'serverId': 401, 'status': 'CREATED'},
              {'clientId': 'exp-guest-2', 'serverId': 402, 'status': 'CREATED'},
            ],
            'investments': [
              {'clientId': 'inv-guest-1', 'serverId': 501, 'status': 'CREATED'},
            ],
            'conflicts': [],
          }),
          200,
        );
      });

      // Stub background post-migration SyncEngine.syncAll for MockClient isolation
      SyncEngine.syncAllHandler = (_, {client}) async {};

      final fullRes = await GuestMigrationService.instance.migrateGuestData(client: fullClient);
      expect(fullRes.status, GuestMigrationOutcomeStatus.migratedAll);
      expect(httpCalls, 1);

      // Verify exact DTO shape: no userId, plain numeric amounts
      expect(capturedRequest.containsKey('userId'), isFalse);
      final sentExps = capturedRequest['expenses'] as List;
      expect(sentExps.first['amount'], 123.45);

      // Guest data empty; user:10 holds everything with server IDs
      expect((await dbHelper.getGuestMigrationSummary()).hasMigratableData, isFalse);
      expect((await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:10')).single['server_id'], 301);
      expect((await dbHelper.getLocalInvestments(ownerScope: 'user:10')).single['server_id'], 501);

      final cp = await dbHelper.getMigrationCheckpoint();
      expect(cp.state, MigrationStateValue.completed);
      expect(cp.outcome, MigrationOutcomeValue.migrated);
      expect(await dbHelper.runForeignKeyCheck(), isEmpty);
    });

    test('Session switch during in-flight HTTP aborts local transition cleanly without touching guest or other user scope', () async {
      await signInUser(userId: 10, email: 'user10@example.com');
      await seedFullGuestPortfolio();

      final switchedClient = MockClient((_) async {
        // Simulate logout + login into Account B while HTTP request was in flight
        await signInUser(userId: 20, email: 'user20@example.com');
        return http.Response(
          jsonEncode({
            'success': true,
            'categories': [
              {'clientId': 'default-food', 'serverId': 201, 'status': 'LINKED_EXISTING'},
              {'clientId': 'cat-custom-1', 'serverId': 202, 'status': 'CREATED'},
            ],
            'books': [
              {'clientId': 'book-guest-1', 'serverId': 301, 'status': 'CREATED'},
            ],
            'expenses': [
              {'clientId': 'exp-guest-1', 'serverId': 401, 'status': 'CREATED'},
              {'clientId': 'exp-guest-2', 'serverId': 402, 'status': 'CREATED'},
            ],
            'investments': [
              {'clientId': 'inv-guest-1', 'serverId': 501, 'status': 'CREATED'},
            ],
            'conflicts': [],
          }),
          200,
        );
      });

      // Stub background SyncEngine.syncAll cleanly for migration tests
      SyncEngine.syncAllHandler = (_, {client}) async {};

      final res = await GuestMigrationService.instance.migrateGuestData(client: switchedClient);
      expect(res.status, GuestMigrationOutcomeStatus.sessionChangedAborted);

      // Guest still intact; neither user:10 nor user:20 received partial rows
      expect((await dbHelper.getGuestMigrationSummary()).hasMigratableData, isTrue);
      expect(await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:10'), isEmpty);
      expect(await dbHelper.getLocalBooks(archived: 0, ownerScope: 'user:20'), isEmpty);

      // Account B is blocked from migrating A's pending checkpoint until explicitly abandoned
      final bAttempt = await GuestMigrationService.instance.migrateGuestData(
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(bAttempt.status, GuestMigrationOutcomeStatus.crossAccountBlocked);

      await dbHelper.abandonCrossAccountMigrationAndRegenerateGuestIds(
        newUserId: 20,
        newEmail: 'user20@example.com',
      );
      final booksAfterReset = await dbHelper.getLocalBooks(archived: 0, ownerScope: 'guest');
      expect(booksAfterReset.single['client_id'], isNot('book-guest-1'));
    });
  });

  group('Phase 4C Conflict Resolution, Pending Sync & Startup Recovery', () {
    test('Keep Both reconciles exact pending_sync row (AND server_id IS ?), preserves DELETE rows, creates lineage & stays idempotent across restarts', () async {
      await signInUser(userId: 10, email: 'user10@example.com');
      final seeded = await seedFullGuestPortfolio(
        bookClientId: 'dup-book-cid',
        exp1ClientId: 'dup-exp-cid',
      );
      final db = await dbHelper.database;
      final now = DateTime.utc(2026, 12, 9, 10, 0).toIso8601String();

      // Prepare checkpoint with conflicted Book (oldServerId = 77) & ambiguous submitted child expense
      await dbHelper.prepareGuestMigrationAttempt(userId: 10, email: 'user10@example.com');
      final cpBefore = await dbHelper.getMigrationCheckpoint();
      final m = cpBefore.manifest!;
      await dbHelper.applyGuestMigrationComponents(
        userId: 10,
        email: 'user10@example.com',
        components: const [],
        hasHeldOrConflictedItems: true,
        updatedManifest: MigrationManifest(
          targetUserId: 10,
          targetEmail: 'user10@example.com',
          attemptSeq: m.attemptSeq,
          entries: m.entries.map((k, v) {
            if (k == const MigrationEntityKey(MigrationEntityType.book, 'dup-book-cid')) {
              return MapEntry(
                k,
                v.copyWith(
                  submissionState: SubmissionState.conflicted,
                  conflictReason: 'Book already modified',
                ),
              );
            }
            return MapEntry(k, v);
          }),
        ),
      );

      // Give book local server_id = 77 for testing AND server_id IS ? precision
      await db.update('books', {'server_id': 77}, where: 'id = ?', whereArgs: [seeded.bookId]);
      // Matching non-DELETE row (server_id = 77) -> should be deleted/cleaned
      await db.insert('pending_sync', {
        'owner_scope': 'guest',
        'table_name': 'books',
        'client_id': 'dup-book-cid',
        'server_id': 77,
        'action': 'UPDATE',
        'created_at': now,
      });
      // Same client_id with DIFFERENT non-null server_id (88) -> must remain untouched!
      await db.insert('pending_sync', {
        'owner_scope': 'guest',
        'table_name': 'books',
        'client_id': 'dup-book-cid',
        'server_id': 88,
        'action': 'UPDATE',
        'created_at': now,
      });
      // Same client_id with NULL server_id when expected old server_id is 77 -> must remain untouched!
      await db.insert('pending_sync', {
        'owner_scope': 'guest',
        'table_name': 'books',
        'client_id': 'dup-book-cid',
        'server_id': null,
        'action': 'UPDATE',
        'created_at': now,
      });
      // Legitimate DELETE row with exact server_id = 77 -> MUST NEVER be deleted!
      await db.insert('pending_sync', {
        'owner_scope': 'guest',
        'table_name': 'books',
        'client_id': 'dup-book-cid',
        'server_id': 77,
        'action': 'DELETE',
        'created_at': now,
      });

      final firstRes = await dbHelper.resolveConflictKeepBoth(
        userId: 10,
        target: const ConflictTargetRef(
          entityType: MigrationEntityType.book,
          clientId: 'dup-book-cid',
        ),
      );
      expect(firstRes.alreadyResolved, isFalse);
      final newBookCid = firstRes.resolvedClientId!;
      expect(newBookCid, isNot('dup-book-cid'));

      // Verify exact pending_sync behavior
      final remainingQueue = await db.query('pending_sync', where: 'client_id = ?', whereArgs: ['dup-book-cid']);
      expect(remainingQueue.length, 3); // 88 UPDATE, NULL UPDATE, 77 DELETE survived; 77 UPDATE gone!
      expect(remainingQueue.any((r) => r['action'] == 'UPDATE' && r['server_id'] == 77), isFalse);
      expect(remainingQueue.any((r) => r['action'] == 'DELETE' && r['server_id'] == 77), isTrue);

      // Verify parent lineage created & keyed by newBookCid
      final cpAfter = await dbHelper.getMigrationCheckpoint();
      final lineage = cpAfter.manifest!.supersededLineage[
          MigrationEntityKey(MigrationEntityType.book, newBookCid)];
      expect(lineage, isNotNull);
      expect(lineage!.originalSubmittedClientId, 'dup-book-cid');
      expect(lineage.historicalSubmittedClientIds, contains('dup-book-cid'));

      // Repeated Keep Both with OLD clientId OR NEW clientId is genuinely idempotent!
      final repeatWithOldCid = await dbHelper.resolveConflictKeepBoth(
        userId: 10,
        target: const ConflictTargetRef(
          entityType: MigrationEntityType.book,
          clientId: 'dup-book-cid',
        ),
      );
      expect(repeatWithOldCid.alreadyResolved, isTrue);
      expect(repeatWithOldCid.resolvedClientId, newBookCid);

      final repeatWithNewCid = await dbHelper.resolveConflictKeepBoth(
        userId: 10,
        target: ConflictTargetRef(
          entityType: MigrationEntityType.book,
          clientId: newBookCid,
        ),
      );
      expect(repeatWithNewCid.alreadyResolved, isTrue);
      expect(repeatWithNewCid.resolvedClientId, newBookCid);
    });

    test('Overlapping Book + CustomCategory conflict Keep Both regenerates shared Expense ID ONCE and Move to Other creates manifest for untracked child', () async {
      await signInUser(userId: 10, email: 'user10@example.com');
      final seeded = await seedFullGuestPortfolio();
      final db = await dbHelper.database;
      final now = DateTime.utc(2026, 12, 9, 10, 0).toIso8601String();

      await dbHelper.prepareGuestMigrationAttempt(userId: 10, email: 'user10@example.com');

      // Add an offline-created expense AFTER prepare (so expEntry == null) referencing custom category
      final untrackedExpId = await dbHelper.insertLocalExpense({
        'client_id': 'untracked-offline-exp',
        'book_id': seeded.bookId,
        'category_id': seeded.customCatId,
        'amount': 25.0,
        'description': 'Offline post-prepare expense',
        'credit': 0,
        'date': now,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'guest');

      // Step 1: Keep Both on conflicted Book -> regenerates exp-guest-2 (submitted) AND creates manifest for untrackedExp (preserving ID!)
      await dbHelper.resolveConflictKeepBoth(
        userId: 10,
        target: ConflictTargetRef(
          entityType: MigrationEntityType.book,
          localId: seeded.bookId,
          clientId: 'book-guest-1',
        ),
      );
      final exp2AfterBook = (await db.query('expenses', where: 'id = ?', whereArgs: [seeded.expense2Id])).single;
      final exp2RegeneratedCid = exp2AfterBook['client_id'] as String;
      expect(exp2RegeneratedCid, isNot('exp-guest-2'));

      final untrackedAfterBook = (await db.query('expenses', where: 'id = ?', whereArgs: [untrackedExpId])).single;
      expect(untrackedAfterBook['client_id'], 'untracked-offline-exp');

      final cpMid = await dbHelper.getMigrationCheckpoint();
      final untrackedEntry = cpMid.manifest!.entries[
          const MigrationEntityKey(MigrationEntityType.expense, 'untracked-offline-exp')];
      expect(untrackedEntry, isNotNull);
      expect(untrackedEntry!.identityOrigin, IdentityOrigin.originalGuest);
      expect(untrackedEntry.submissionState, SubmissionState.notSent);

      // Step 2: Now resolve overlapping CustomCategory conflict -> exp2RegeneratedCid MUST NOT regenerate a 2nd time!
      await dbHelper.resolveCustomCategoryConflictMoveToOther(
        userId: 10,
        target: ConflictTargetRef(
          entityType: MigrationEntityType.category,
          localId: seeded.customCatId,
          clientId: 'cat-custom-1',
        ),
      );
      final exp2AfterCat = (await db.query('expenses', where: 'id = ?', whereArgs: [seeded.expense2Id])).single;
      expect(exp2AfterCat['client_id'], exp2RegeneratedCid);

      final guestOther = (await db.query(
        'categories',
        where: 'owner_scope = ? AND client_id = ?',
        whereArgs: ['guest', 'default-other'],
      )).single;
      expect(exp2AfterCat['category_id'], guestOther['id']);

      final untrackedAfterCat = (await db.query('expenses', where: 'id = ?', whereArgs: [untrackedExpId])).single;
      expect(untrackedAfterCat['client_id'], 'untracked-offline-exp');
      expect(untrackedAfterCat['category_id'], guestOther['id']);
      expect(await dbHelper.runForeignKeyCheck(), isEmpty);
    });

    test('Startup recovery enforces resolvedServerId != null guard, independent guestById/guestByClient, and explicit discard outcome', () async {
      await signInUser(userId: 10, email: 'user10@example.com');
      final seeded = await seedFullGuestPortfolio();
      final db = await dbHelper.database;
      final now = DateTime.utc(2026, 12, 9, 10, 0).toIso8601String();

      await dbHelper.prepareGuestMigrationAttempt(userId: 10, email: 'user10@example.com');

      // Case A: resolvedServerId is NULL + an unrelated target book exists with server_id = NULL -> MUST NOT trigger Rule A!
      await db.insert('books', {
        'client_id': 'unrelated-null-book',
        'owner_scope': 'user:10',
        'name': 'Existing User Book Null Server',
        'archived': 0,
        'server_id': null,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      });

      final cpA = await dbHelper.reconcilePersistedMigrationStateOnStartup(
        activeUserId: 10,
        activeEmail: 'user10@example.com',
      );
      expect(cpA.state, MigrationStateValue.inFlightHttp);
      expect(
        cpA.manifest!.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-guest-1')]?.submissionState,
        isNot(SubmissionState.transitionedLocal),
      );

      // Case A2: Non-null resolvedServerId matching target row with same identity reconciles to transitionedLocal
      final mWithServer = cpA.manifest!;
      mWithServer.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-guest-1')] =
          mWithServer.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-guest-1')]!
              .copyWith(resolvedServerId: 801);
      await db.update(
        'books',
        {'owner_scope': 'user:10', 'server_id': 801, 'synced': 1},
        where: 'id = ?',
        whereArgs: [seeded.bookId],
      );
      await db.insert(
        'app_meta',
        {'key': DatabaseHelper.metaMigrationManifest, 'value': jsonEncode(mWithServer.toJson())},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final cpA2 = await dbHelper.reconcilePersistedMigrationStateOnStartup(
        activeUserId: 10,
        activeEmail: 'user10@example.com',
      );
      expect(
        cpA2.manifest!.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-guest-1')]?.submissionState,
        SubmissionState.transitionedLocal,
      );

      // Case B: Neither guest row nor target row exists -> must mark MISSING_OR_ANOMALY without false completion
      await db.delete('expenses', where: 'id = ?', whereArgs: [seeded.expense1Id]);
      final cpB = await dbHelper.reconcilePersistedMigrationStateOnStartup(
        activeUserId: 10,
        activeEmail: 'user10@example.com',
      );
      expect(
        cpB.manifest!.entries[const MigrationEntityKey(MigrationEntityType.expense, 'exp-guest-1')]?.submissionState,
        SubmissionState.missingOrAnomaly,
      );
      expect(cpB.state, isNot(MigrationStateValue.completed));

      // Case C1: Explicit Discard ALL after partial commits sets state = completed AND outcome = partiallyMigrated
      await dbHelper.discardAllGuestDataForMigration(
        activeUserId: 10,
        activeEmail: 'user10@example.com',
      );
      final cpPartialDiscard = await dbHelper.getMigrationCheckpoint();
      expect(cpPartialDiscard.state, MigrationStateValue.completed);
      expect(cpPartialDiscard.outcome, MigrationOutcomeValue.partiallyMigrated);
      expect((await dbHelper.getGuestMigrationSummary()).hasMigratableData, isFalse);

      // Case C2: Fresh guest portfolio with zero prior commits discarded sets outcome = discarded (never migrated)
      await resetTestDatabase();
      await signInUser(userId: 10, email: 'user10@example.com');
      await seedFullGuestPortfolio();
      await dbHelper.discardAllGuestDataForMigration(
        activeUserId: 10,
        activeEmail: 'user10@example.com',
      );
      final cpPureDiscard = await dbHelper.getMigrationCheckpoint();
      expect(cpPureDiscard.state, MigrationStateValue.completed);
      expect(cpPureDiscard.outcome, MigrationOutcomeValue.discarded);
      expect((await dbHelper.getGuestMigrationSummary()).hasMigratableData, isFalse);
    });
  });
}
