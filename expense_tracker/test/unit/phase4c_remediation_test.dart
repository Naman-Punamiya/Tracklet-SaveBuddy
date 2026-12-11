import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:expense_tracker/services/guest_migration_models.dart';
import 'package:expense_tracker/services/guest_migration_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_helpers.dart';

void main() {
  setupTestDatabase();

  late DatabaseHelper dbHelper;

  setUp(() async {
    setupTestSharedPreferences();
    DatabaseHelper.testDatabasePath = ':memory:';
    await resetTestDatabase();
    SyncEngine.resetForTesting();
    GuestMigrationService.resetForTesting();
    DatabaseHelper.debugMigrationTransactionHook = null;
    ConnectivityService.mockStatus = ConnectivityStatus.wifi;
    dbHelper = DatabaseHelper.instance;
  });

  tearDown(() async {
    DatabaseHelper.debugMigrationTransactionHook = null;
    SyncEngine.resetForTesting();
    GuestMigrationService.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.offline;
    DatabaseHelper.testDatabasePath = ':memory:';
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

  group('Test A — Manifest Rollback & Staged Component Isolation', () {
    test('Component A commits and stays transitioned while rolled-back Component B keeps guest state and remains retry-eligible across DB reopen', () async {
      final tempDir = await Directory.systemTemp.createTemp('phase4c_remediation_db_');
      final dbPath = p.join(tempDir.path, 'remediation_rollback.db');
      addTearDown(() async {
        await DatabaseHelper.closeDatabase();
        DatabaseHelper.resetDatabase();
        DatabaseHelper.testDatabasePath = ':memory:';
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      await DatabaseHelper.closeDatabase();
      DatabaseHelper.resetDatabase();
      DatabaseHelper.testDatabasePath = dbPath;
      await signInUser(userId: 10, email: 'user10@example.com');

      const guest = AuthSessionService.guestOwnerScope;
      final now = DateTime.utc(2026, 12, 10, 9, 0).toIso8601String();

      final catAId = await dbHelper.insertLocalCategory({
        'client_id': 'cat-comp-a',
        'is_default': 0,
        'name': 'Cat A',
        'icon': 'work',
        'color': '#111111',
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);

      final bookAId = await dbHelper.insertLocalBook({
        'client_id': 'book-comp-a',
        'name': 'Book A',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);

      final bookBId = await dbHelper.insertLocalBook({
        'client_id': 'book-comp-b',
        'name': 'Book B',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);

      final expBId = await dbHelper.insertLocalExpense({
        'client_id': 'exp-comp-b',
        'book_id': bookBId,
        'category_id': catAId,
        'amount': 88.50,
        'description': 'Exp in B referencing Cat A',
        'credit': 0,
        'date': now,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);

      // Build explicit two-component execution where Component A (bookA)
      // commits first, and Component B (catA + bookB + expB) stages its
      // manifest then fails pre-commit integrity check via cross-scope FK hook.
      final prepared = await dbHelper.prepareGuestMigrationAttempt(
        userId: 10,
        email: 'user10@example.com',
      );
      prepared.manifest.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-comp-a')] =
          prepared.manifest.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-comp-a')]!
              .copyWith(submissionState: SubmissionState.serverConfirmedCreated, resolvedServerId: 501);
      prepared.manifest.entries[const MigrationEntityKey(MigrationEntityType.category, 'cat-comp-a')] =
          prepared.manifest.entries[const MigrationEntityKey(MigrationEntityType.category, 'cat-comp-a')]!
              .copyWith(submissionState: SubmissionState.serverConfirmedCreated, resolvedServerId: 502);
      prepared.manifest.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-comp-b')] =
          prepared.manifest.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-comp-b')]!
              .copyWith(submissionState: SubmissionState.serverConfirmedCreated, resolvedServerId: 503);
      prepared.manifest.entries[const MigrationEntityKey(MigrationEntityType.expense, 'exp-comp-b')] =
          prepared.manifest.entries[const MigrationEntityKey(MigrationEntityType.expense, 'exp-comp-b')]!
              .copyWith(submissionState: SubmissionState.serverConfirmedCreated, resolvedServerId: 504);

      DatabaseHelper.debugMigrationTransactionHook = (txn, stage) async {
        if (stage == 'component_before_integrity:comp-b') {
          // Force integrity violation inside Comp B AFTER Comp B staged its manifest
          await txn.update(
            'expenses',
            {'owner_scope': guest},
            where: 'id = ?',
            whereArgs: [expBId],
          );
        }
      };

      final applyRes = await dbHelper.applyGuestMigrationComponents(
        userId: 10,
        email: 'user10@example.com',
        components: [
          GuestTransitionComponent(
            componentId: 'comp-a',
            books: [
              GuestComponentBookSpec(localId: bookAId, clientId: 'book-comp-a', serverId: 501),
            ],
          ),
          GuestTransitionComponent(
            componentId: 'comp-b',
            customCategories: [
              GuestComponentCategorySpec(
                localId: catAId,
                clientId: 'cat-comp-a',
                serverId: 502,
                isCanonicalDefault: false,
                isLinkedExisting: false,
                normalizedName: 'cat a',
              ),
            ],
            books: [
              GuestComponentBookSpec(localId: bookBId, clientId: 'book-comp-b', serverId: 503),
            ],
            expenses: [
              GuestComponentExpenseSpec(
                localId: expBId,
                clientId: 'exp-comp-b',
                serverId: 504,
                guestBookId: bookBId,
                guestCategoryId: catAId,
              ),
            ],
          ),
        ],
        updatedManifest: prepared.manifest,
        hasHeldOrConflictedItems: false,
      );
      DatabaseHelper.debugMigrationTransactionHook = null;

      expect(applyRes.committedComponentsCount, 1);
      expect(applyRes.failures, hasLength(1));

      // Verify Comp A committed cleanly in user:10 and Comp B rolled back completely to guest
      expect(await dbHelper.getLocalBookById(bookAId, ownerScope: 'user:10'), isNotNull);
      expect(await dbHelper.getLocalBookById(bookBId, ownerScope: guest), isNotNull);
      expect(await dbHelper.getLocalBookById(bookBId, ownerScope: 'user:10'), isNull);
      expect(await dbHelper.getLocalExpenseByClientId('exp-comp-b', ownerScope: guest), isNotNull);

      final cpImmediate = await dbHelper.getMigrationCheckpoint();
      expect(cpImmediate.state, MigrationStateValue.localTransitionFailed);
      expect(cpImmediate.hadCommittedRecords, isTrue);
      expect(
        cpImmediate.manifest!.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-comp-a')]!.submissionState,
        SubmissionState.transitionedLocal,
      );
      expect(
        cpImmediate.manifest!.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-comp-b')]!.submissionState,
        isNot(SubmissionState.transitionedLocal),
      );
      expect(
        cpImmediate.manifest!.entries[const MigrationEntityKey(MigrationEntityType.expense, 'exp-comp-b')]!.submissionState,
        isNot(SubmissionState.transitionedLocal),
      );

      // Reopen file-backed SQLite database and run cold-start reconciliation
      await DatabaseHelper.closeDatabase();
      DatabaseHelper.resetDatabase();
      await signInUser(userId: 10, email: 'user10@example.com');

      final cpReopened = await dbHelper.reconcilePersistedMigrationStateOnStartup(
        activeUserId: 10,
        activeEmail: 'user10@example.com',
      );
      expect(cpReopened.state, MigrationStateValue.localTransitionFailed);
      expect(
        cpReopened.manifest!.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-comp-a')]!.submissionState,
        SubmissionState.transitionedLocal,
      );
      expect(
        cpReopened.manifest!.entries[const MigrationEntityKey(MigrationEntityType.book, 'book-comp-b')]!.submissionState,
        isNot(SubmissionState.transitionedLocal),
      );

      // Subsequent retry cleanly migrates remaining Comp B via backend idempotency
      SyncEngine.syncAllHandler = (_, {client}) async {};
      final retryOutcome = await GuestMigrationService.instance.migrateGuestData(
        client: MockClient((req) async {
          return http.Response(
            jsonEncode({
              'success': true,
              'categories': [
                {'clientId': 'cat-comp-a', 'serverId': 502, 'status': 'ALREADY_EXISTS'},
              ],
              'books': [
                {'clientId': 'book-comp-b', 'serverId': 503, 'status': 'ALREADY_EXISTS'},
              ],
              'expenses': [
                {'clientId': 'exp-comp-b', 'serverId': 504, 'status': 'ALREADY_EXISTS'},
              ],
              'investments': [],
              'conflicts': [],
            }),
            200,
          );
        }),
      );
      expect(retryOutcome.status, GuestMigrationOutcomeStatus.migratedAll);
      expect(await dbHelper.getLocalBookById(bookBId, ownerScope: 'user:10'), isNotNull);
      expect(await dbHelper.runForeignKeyCheck(), isEmpty);
    });
  });

  group('Test B — Direct Write Permit Coverage & Reentrancy', () {
    test('Migration lock blocks every direct SQLite write/read-modify-write & standalone sync* path', () async {
      await signInUser(userId: 10, email: 'user10@example.com');
      final now = DateTime.utc(2026, 12, 10).toIso8601String();
      final userBookId = await dbHelper.insertLocalBook({
        'client_id': 'u-book-b',
        'name': 'User Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'user:10');
      await dbHelper.insertLocalBook({
        'client_id': 'leg-book-b',
        'name': 'Legacy Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: AuthSessionService.legacyUnresolvedScope);
      await dbHelper.setAppMeta(DatabaseHelper.metaLegacyUnresolvedEmail, 'user10@example.com');

      await SyncEngine.acquireMigrationLock('user:10');
      try {
        await expectLater(
          () => dbHelper.getOrCreateCategoryByName('DirectNewCat'),
          throwsA(isA<MigrationLockActiveException>()),
        );
        await expectLater(
          () => dbHelper.getLocalCategories(),
          throwsA(isA<MigrationLockActiveException>()),
        );
        await expectLater(
          () => dbHelper.claimLegacyUnresolvedRecords(userId: 10, email: 'user10@example.com'),
          throwsA(isA<MigrationLockActiveException>()),
        );
        await expectLater(
          () => dbHelper.discardLegacyUnresolvedRecords(),
          throwsA(isA<MigrationLockActiveException>()),
        );
        await expectLater(
          () => dbHelper.clearScopeData('user:10'),
          throwsA(isA<MigrationLockActiveException>()),
        );
        await expectLater(
          () => dbHelper.insertExpense(
            description: 'Blocked',
            amount: 10.0,
            credit: false,
            date: now,
            categoryId: 1,
            categoryName: 'Food',
            bookId: userBookId,
          ),
          throwsA(isA<MigrationLockActiveException>()),
        );
        final header = AuthSessionService.instance.basicAuthHeader;
        await expectLater(
          () => BookRepository().syncBooks(header),
          throwsA(isA<MigrationLockActiveException>()),
        );
        await expectLater(
          () => CategoryRepository().syncCategories(header),
          throwsA(isA<MigrationLockActiveException>()),
        );
        await expectLater(
          () => ExpenseRepository().syncExpenses(header),
          throwsA(isA<MigrationLockActiveException>()),
        );
        await expectLater(
          () => InvestmentRepository().syncInvestments(header),
          throwsA(isA<MigrationLockActiveException>()),
        );
      } finally {
        SyncEngine.releaseMigrationLock();
      }

      // None of the blocked mutations succeeded while lock was held
      final db = await dbHelper.database;
      expect(await db.query('categories', where: 'name = ?', whereArgs: ['DirectNewCat']), isEmpty);
      expect((await dbHelper.getLegacyUnresolvedSummary()).booksCount, 1);
      expect(await dbHelper.getLocalBookById(userBookId, ownerScope: 'user:10'), isNotNull);
    });

    test('Permits release across success, exception, and early return, and reentrant helpers never deadlock', () async {
      await signInUser(userId: 10, email: 'user10@example.com');
      final now = DateTime.utc(2026, 12, 10).toIso8601String();
      final userBookId = await dbHelper.insertLocalBook({
        'client_id': 'u-book-reentrant',
        'name': 'User Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'user:10');

      // 1. Nested getLocalCategories -> seedDefaultCategories succeeds cleanly with 1 permit and releases
      final cats = await dbHelper.getLocalCategories();
      expect(cats, isNotEmpty);
      expect(SyncEngine.activeOperationsCount, 0);

      // 2. Nested insertExpense -> getOrCreateCategoryByName succeeds cleanly
      await dbHelper.insertExpense(
        description: 'Compat nested test',
        amount: 22.0,
        credit: false,
        date: now,
        categoryId: 999999,
        categoryName: 'Food',
        bookId: userBookId,
      );
      expect(SyncEngine.activeOperationsCount, 0);

      // 3. Exception inside guarded helper releases permit in finally
      await expectLater(
        () => dbHelper.clearScopeData(AuthSessionService.legacyUnresolvedScope),
        throwsA(isA<StateError>()),
      );
      expect(SyncEngine.activeOperationsCount, 0);

      // 4. Early return inside guarded helper releases permit
      expect(await dbHelper.claimLegacyUnresolvedRecords(userId: 0, email: ''), 0);
      expect(SyncEngine.activeOperationsCount, 0);

      // 5. Full SyncEngine.syncAll nests syncCategories -> getLocalCategories + syncBooks + syncExpenses + syncInvestments cleanly
      await SyncEngine.syncAll(
        AuthSessionService.instance.basicAuthHeader,
        client: MockClient((req) async => http.Response('[]', 200)),
      );
      expect(SyncEngine.activeOperationsCount, 0);
      await SyncEngine.acquireMigrationLock('user:10');
      SyncEngine.releaseMigrationLock();
    });
  });

  group('Test C — Post-HTTP Invalidation Across All Four sync*() Methods', () {
    Future<void> runInvalidationTest({
      required String tableName,
      required String expectedPathPart,
      required int pendingServerId,
      required Future<void> Function(http.Client client) runSync,
    }) async {
      await resetTestDatabase();
      SyncEngine.resetForTesting();
      await signInUser(userId: 10, email: 'user10@example.com');
      await dbHelper.logPendingDelete(tableName, pendingServerId, ownerScope: 'user:10');

      final httpStarted = Completer<void>();
      final httpRelease = Completer<void>();

      final mockClient = MockClient((req) async {
        if (req.url.path.contains(expectedPathPart) && !httpStarted.isCompleted) {
          httpStarted.complete();
          await httpRelease.future;
          return http.Response('', 200);
        }
        return http.Response('[]', 200);
      });

      final syncFuture = runSync(mockClient);
      await httpStarted.future;

      // Acquire migration lock while HTTP is in-flight -> flips _migrationHoldActive + _migrationEpoch
      final lockFuture = SyncEngine.acquireMigrationLock(
        'user:10',
        drainTimeout: const Duration(seconds: 5),
      );
      httpRelease.complete();

      await Future.wait([syncFuture, lockFuture]);
      SyncEngine.releaseMigrationLock();

      // Pending delete MUST still exist (stale HTTP 200 did NOT delete SQLite row)
      final remaining = await dbHelper.getPendingDeletes(ownerScope: 'user:10');
      expect(
        remaining.any((r) => r['table_name'] == tableName && r['server_id'] == pendingServerId),
        isTrue,
        reason: '$tableName sync should abort post-HTTP write after invalidation',
      );
      expect(SyncEngine.activeOperationsCount, 0);
    }

    test('BookRepository.syncBooks aborts post-HTTP write after invalidation', () async {
      await runInvalidationTest(
        tableName: 'books',
        expectedPathPart: '/books/delete/',
        pendingServerId: 7101,
        runSync: (c) => BookRepository(client: c).syncBooks(
          AuthSessionService.instance.basicAuthHeader,
          ownerScope: 'user:10',
        ),
      );
    });

    test('CategoryRepository.syncCategories aborts post-HTTP write after invalidation', () async {
      await runInvalidationTest(
        tableName: 'categories',
        expectedPathPart: '/categories/delete/',
        pendingServerId: 7201,
        runSync: (c) => CategoryRepository(client: c).syncCategories(
          AuthSessionService.instance.basicAuthHeader,
          ownerScope: 'user:10',
        ),
      );
    });

    test('ExpenseRepository.syncExpenses aborts post-HTTP write after invalidation', () async {
      await runInvalidationTest(
        tableName: 'expenses',
        expectedPathPart: '/expenses/delete/',
        pendingServerId: 7301,
        runSync: (c) => ExpenseRepository(client: c).syncExpenses(
          AuthSessionService.instance.basicAuthHeader,
          ownerScope: 'user:10',
        ),
      );
    });

    test('InvestmentRepository.syncInvestments aborts post-HTTP write after invalidation', () async {
      await runInvalidationTest(
        tableName: 'investments',
        expectedPathPart: '/investments/delete/',
        pendingServerId: 7401,
        runSync: (c) => InvestmentRepository(client: c).syncInvestments(
          AuthSessionService.instance.basicAuthHeader,
          ownerScope: 'user:10',
        ),
      );
    });
  });

  group('Test D — Ambiguous Migration HTTP Outcomes & Retry Safety', () {
    test('HTTP timeout preserves sentInFlight for regeneratedConflictCopy and retries with same stable clientId', () async {
      await signInUser(userId: 10, email: 'user10@example.com');
      SyncEngine.syncAllHandler = (_, {client}) async {};
      const guest = AuthSessionService.guestOwnerScope;
      final now = DateTime.utc(2026, 12, 10, 10, 0).toIso8601String();

      final customCatId = await dbHelper.insertLocalCategory({
        'client_id': 'orig-cat-cid',
        'is_default': 0,
        'name': 'Custom Amb',
        'icon': 'work',
        'color': '#123456',
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);
      final bookId = await dbHelper.insertLocalBook({
        'client_id': 'orig-book-cid',
        'name': 'Amb Book',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);
      final expId = await dbHelper.insertLocalExpense({
        'client_id': 'orig-exp-cid',
        'book_id': bookId,
        'category_id': customCatId,
        'amount': 35.0,
        'description': 'Amb Exp',
        'credit': 0,
        'date': now,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: guest);

      // Step 1: Initial migration produces conflict on customCat + holds book + exp
      final firstOutcome = await GuestMigrationService.instance.migrateGuestData(
        client: MockClient((_) async {
          return http.Response(
            jsonEncode({
              'success': true,
              'categories': [],
              'books': [
                {'clientId': 'orig-book-cid', 'serverId': 601, 'status': 'CREATED'},
              ],
              'expenses': [
                {'clientId': 'orig-exp-cid', 'serverId': 602, 'status': 'CREATED'},
              ],
              'investments': [],
              'conflicts': [
                {
                  'entityType': 'CATEGORY',
                  'clientId': 'orig-cat-cid',
                  'existingServerId': 99,
                  'reason': 'Conflict on cat',
                },
              ],
            }),
            200,
          );
        }),
      );
      expect(firstOutcome.status, GuestMigrationOutcomeStatus.partialWithConflictsOrFailures);

      // Resolve conflict via Keep Both -> regenerates customCat & submitted exp
      final keepRes = await dbHelper.resolveConflictKeepBoth(
        userId: 10,
        target: ConflictTargetRef(
          entityType: MigrationEntityType.category,
          localId: customCatId,
          clientId: 'orig-cat-cid',
        ),
      );
      final regenCatCid = keepRes.resolvedClientId!;
      final db = await dbHelper.database;
      final regenExpCid = (await db.query('expenses', where: 'id = ?', whereArgs: [expId]))
          .single['client_id'] as String;
      expect(regenCatCid, isNot('orig-cat-cid'));
      expect(regenExpCid, isNot('orig-exp-cid'));

      // Step 2: Retry encounters TimeoutException AFTER HTTP POST left device
      final List<Map<String, dynamic>> sentPayloads = [];
      final timeoutRes = await GuestMigrationService.instance.migrateGuestData(
        client: MockClient((req) async {
          sentPayloads.add(jsonDecode(req.body) as Map<String, dynamic>);
          throw TimeoutException('Simulated backend read timeout after server commit');
        }),
      );
      expect(timeoutRes.status, GuestMigrationOutcomeStatus.offlineOrNetworkError);

      final cpAfterTimeout = await dbHelper.getMigrationCheckpoint();
      expect(cpAfterTimeout.state, MigrationStateValue.needsRetry);
      final catEntryAfterTimeout = cpAfterTimeout.manifest!.entries[
          MigrationEntityKey(MigrationEntityType.category, regenCatCid)]!;
      final expEntryAfterTimeout = cpAfterTimeout.manifest!.entries[
          MigrationEntityKey(MigrationEntityType.expense, regenExpCid)]!;
      // CRITICAL: regeneratedConflictCopy MUST stay sentInFlight (uncertain receipt!), NEVER demoted to notSent!
      expect(catEntryAfterTimeout.submissionState, SubmissionState.sentInFlight);
      expect(catEntryAfterTimeout.identityOrigin, IdentityOrigin.regeneratedConflictCopy);
      expect(expEntryAfterTimeout.submissionState, SubmissionState.sentInFlight);
      expect(expEntryAfterTimeout.identityOrigin, IdentityOrigin.regeneratedConflictCopy);

      // Repeating Keep Both after timeout (on uncertain sentInFlight regenerated copy) MUST NOT regenerate another UUID
      final repeatAfterTimeout = await dbHelper.resolveConflictKeepBoth(
        userId: 10,
        target: ConflictTargetRef(
          entityType: MigrationEntityType.category,
          localId: customCatId,
          clientId: 'orig-cat-cid',
        ),
      );
      expect(repeatAfterTimeout.alreadyResolved, isTrue);
      expect(repeatAfterTimeout.resolvedClientId, regenCatCid);
      final expCidStillSame = (await db.query('expenses', where: 'id = ?', whereArgs: [expId]))
          .single['client_id'] as String;
      expect(expCidStillSame, regenExpCid);

      // Step 3: Retry again -> sends exact same stable clientIds & idempotently reconciles via ALREADY_EXISTS
      final retrySuccess = await GuestMigrationService.instance.migrateGuestData(
        client: MockClient((req) async {
          sentPayloads.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({
              'success': true,
              'categories': [
                {'clientId': regenCatCid, 'serverId': 810, 'status': 'ALREADY_EXISTS'},
              ],
              'books': [
                {'clientId': 'orig-book-cid', 'serverId': 601, 'status': 'ALREADY_EXISTS'},
              ],
              'expenses': [
                {'clientId': regenExpCid, 'serverId': 811, 'status': 'ALREADY_EXISTS'},
              ],
              'investments': [],
              'conflicts': [],
            }),
            200,
          );
        }),
      );
      expect(retrySuccess.status, GuestMigrationOutcomeStatus.migratedAll);
      expect(sentPayloads, hasLength(2));
      expect((sentPayloads[0]['categories'] as List).single['clientId'], regenCatCid);
      expect((sentPayloads[1]['categories'] as List).single['clientId'], regenCatCid);
      expect((sentPayloads[0]['expenses'] as List).single['clientId'], regenExpCid);
      expect((sentPayloads[1]['expenses'] as List).single['clientId'], regenExpCid);
      expect(await dbHelper.getLocalBookById(bookId, ownerScope: 'user:10'), isNotNull);
    });
  });

  group('Test E — Unexpected, Duplicate & Contradictory Conflict Validation', () {
    final snapshot = {
      const MigrationEntityKey(MigrationEntityType.book, 'b-1'): {
        'id': 1,
        'client_id': 'b-1',
        'name': 'Book 1',
      },
    };

    test('Unknown entityType in conflicts[] throws MigrationProtocolException', () {
      expect(
        () => GuestMigrationService.instance.validateAndClassifyResponse(
          statusCode: 200,
          attemptSeq: 1,
          snapshotByKey: snapshot,
          rawBody: jsonEncode({
            'success': true,
            'books': [],
            'conflicts': [
              {
                'entityType': 'UNKNOWN_WALLET',
                'clientId': 'b-1',
                'reason': 'Invalid type',
              },
            ],
          }),
        ),
        throwsA(isA<MigrationProtocolException>()),
      );
    });

    test('Unknown clientId in conflicts[] flags unexpectedItems and hasAnomalies', () {
      final res = GuestMigrationService.instance.validateAndClassifyResponse(
        statusCode: 200,
        attemptSeq: 1,
        snapshotByKey: snapshot,
        rawBody: jsonEncode({
          'success': true,
          'books': [
            {'clientId': 'b-1', 'serverId': 11, 'status': 'CREATED'},
          ],
          'conflicts': [
            {
              'entityType': 'BOOK',
              'clientId': 'ghost-conflict-id',
              'existingServerId': 77,
              'reason': 'Unknown client id',
            },
          ],
        }),
      );
      expect(res.hasAnomalies, isTrue);
      expect(
        res.unexpectedItems,
        contains(const MigrationEntityKey(MigrationEntityType.book, 'ghost-conflict-id')),
      );
    });

    test('Duplicate conflict key flags duplicateResponse and hasAnomalies', () {
      final res = GuestMigrationService.instance.validateAndClassifyResponse(
        statusCode: 200,
        attemptSeq: 1,
        snapshotByKey: snapshot,
        rawBody: jsonEncode({
          'success': true,
          'books': [],
          'conflicts': [
            {
              'entityType': 'BOOK',
              'clientId': 'b-1',
              'existingServerId': 11,
              'reason': 'First conflict',
            },
            {
              'entityType': 'BOOK',
              'clientId': 'b-1',
              'existingServerId': 11,
              'reason': 'Duplicate conflict',
            },
          ],
        }),
      );
      expect(res.hasAnomalies, isTrue);
      expect(
        res.resultsByKey[const MigrationEntityKey(MigrationEntityType.book, 'b-1')]?.disposition,
        ClassifiedDisposition.duplicateResponse,
      );
    });

    test('Contradictory entity status + conflict entry flags contradictory and hasAnomalies', () {
      final res = GuestMigrationService.instance.validateAndClassifyResponse(
        statusCode: 200,
        attemptSeq: 1,
        snapshotByKey: snapshot,
        rawBody: jsonEncode({
          'success': true,
          'books': [
            {'clientId': 'b-1', 'serverId': 11, 'status': 'CREATED'},
          ],
          'conflicts': [
            {
              'entityType': 'BOOK',
              'clientId': 'b-1',
              'existingServerId': 11,
              'reason': 'Contradicts CREATED',
            },
          ],
        }),
      );
      expect(res.hasAnomalies, isTrue);
      expect(
        res.resultsByKey[const MigrationEntityKey(MigrationEntityType.book, 'b-1')]?.disposition,
        ClassifiedDisposition.contradictory,
      );
    });
  });
}
