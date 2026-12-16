import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/guest_migration_models.dart';
import 'package:expense_tracker/services/money_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

part 'database_helper_guest_migration.dart';

/// Summary of `legacy_unresolved` rows retained after a non-destructive v3 -> v4 upgrade.
class LegacyUnresolvedSummary {
  final int booksCount;
  final int categoriesCount;
  final int customCategoriesCount;
  final int expensesCount;
  final int investmentsCount;
  final int pendingDeletesCount;
  final int totalIncomeMinor;
  final int totalExpensesMinor;
  final int netBalanceMinor;
  final int totalInvestmentsMinor;
  final String? legacyEmail;

  const LegacyUnresolvedSummary({
    required this.booksCount,
    this.categoriesCount = 0,
    required this.customCategoriesCount,
    required this.expensesCount,
    required this.investmentsCount,
    required this.pendingDeletesCount,
    this.totalIncomeMinor = 0,
    this.totalExpensesMinor = 0,
    this.netBalanceMinor = 0,
    this.totalInvestmentsMinor = 0,
    this.legacyEmail,
  });

  double get totalIncome => MoneyUtils.fromMinorUnits(totalIncomeMinor);
  double get totalExpenses => MoneyUtils.fromMinorUnits(totalExpensesMinor);
  double get netBalance => MoneyUtils.fromMinorUnits(netBalanceMinor);
  double get totalInvestments => MoneyUtils.fromMinorUnits(totalInvestmentsMinor);

  int get totalUserDataCount =>
      booksCount +
      customCategoriesCount +
      expensesCount +
      investmentsCount +
      pendingDeletesCount;

  bool get hasData => totalUserDataCount > 0;
}

/// Detailed snapshot loaded ONLY when an authenticated user explicitly selects Review.
class LegacyUnresolvedPreview {
  final LegacyUnresolvedSummary summary;
  final List<Map<String, dynamic>> books;
  final List<Map<String, dynamic>> categories;
  final List<Map<String, dynamic>> expenses;
  final List<Map<String, dynamic>> investments;
  final List<Map<String, dynamic>> pendingDeletes;

  const LegacyUnresolvedPreview({
    required this.summary,
    required this.books,
    required this.categories,
    required this.expenses,
    required this.investments,
    required this.pendingDeletes,
  });
}

/// Recoverable conflict raised when claiming `legacy_unresolved` records
/// encounters a collision that cannot be merged without risking data loss.
///
/// Whenever thrown inside [DatabaseHelper.claimLegacyUnresolvedRecords], the
/// entire SQLite claim transaction rolls back cleanly.
class LegacyClaimConflictException extends StateError {
  final String tableName;
  final String reason;
  final int? serverId;
  final String? clientId;

  LegacyClaimConflictException({
    required this.tableName,
    required this.reason,
    this.serverId,
    this.clientId,
  }) : super(reason);
}

/// Recoverable conflict raised when attempting to store or link a `server_id`
/// that already belongs to another `owner_scope` (such as `legacy_unresolved`).
class ServerIdScopeConflictException extends StateError {
  final String tableName;
  final int serverId;
  final String existingOwnerScope;
  final String attemptedOwnerScope;

  ServerIdScopeConflictException({
    required this.tableName,
    required this.serverId,
    required this.existingOwnerScope,
    required this.attemptedOwnerScope,
  }) : super(
          'Server ID $serverId in "$tableName" belongs to "$existingOwnerScope" '
          'and cannot be overwritten by "$attemptedOwnerScope".',
        );
}

class DatabaseHelper {
  DatabaseHelper._init();

  static final DatabaseHelper instance = DatabaseHelper._init();

  factory DatabaseHelper() => instance;

  static const int currentDbVersion = 4;

  static const String metaLegacyUnresolvedEmail = 'legacy_unresolved_email';
  static const String metaLegacyRecoveryNeeded = 'legacy_recovery_needed';
  static const String metaMigrationState = 'migration_state';
  static const String metaMigrationOutcome = 'migration_outcome';
  static const String metaMigrationHadCommitted = 'migration_had_committed';
  static const String metaMigrationTargetUserId = 'migration_target_user_id';
  static const String metaMigrationTargetEmail = 'migration_target_email';
  static const String metaMigrationManifest = 'migration_manifest';
  static const String metaMigrationUpdatedAt = 'migration_updated_at';

  @visibleForTesting
  static Future<void> Function(Transaction txn, String stage)?
      debugMigrationTransactionHook;

  static const Set<String> recognizedDefaultCategoryNamesLower = {
    'food',
    'transportation',
    'shopping',
    'home',
    'utilities',
    'healthcare',
    'travel',
    'education',
    'savings',
    'investment',
    'receipt',
    'other',
    'cash',
    'upi',
    'bank',
  };

  static String? testDatabasePath;
  @visibleForTesting
  static MigrationIdentityContext? testMigrationIdentityContext;

  static bool _allowUninitializedWritesForTesting = false;

  static bool _isRunningInTestEnvironment() {
    if (kReleaseMode || kProfileMode) return false;
    if (!kIsWeb) {
      try {
        return Platform.environment['FLUTTER_TEST'] == 'true';
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  /// Allows legacy unit/widget tests that write before initializing a session
  /// to use `'unscoped'`. Always `false` in release/profile builds and outside
  /// automated Flutter test runs.
  @visibleForTesting
  static bool get allowUninitializedWritesForTesting {
    if (kReleaseMode || kProfileMode) return false;
    if (!_isRunningInTestEnvironment()) return false;
    return _allowUninitializedWritesForTesting;
  }

  /// Controlled query/sync fallback check for repositories without exposing
  /// the mutable `@visibleForTesting` setter outside tests.
  static bool get allowsUninitializedTestingFallback =>
      allowUninitializedWritesForTesting;

  @visibleForTesting
  static set allowUninitializedWritesForTesting(bool value) {
    if (kReleaseMode || kProfileMode) {
      _allowUninitializedWritesForTesting = false;
      assert(
        false,
        'allowUninitializedWritesForTesting cannot be modified in release/profile builds.',
      );
      return;
    }
    if (value && !_isRunningInTestEnvironment()) {
      throw StateError(
        'allowUninitializedWritesForTesting can only be enabled inside automated Flutter tests.',
      );
    }
    _allowUninitializedWritesForTesting = value;
  }

  static Database? _database;
  static Future<Database>? _initFuture;
  static set mockDatabase(Database? db) {
    _database = db;
    _initFuture = null;
  }
  static void resetDatabase() {
    _database = null;
    _initFuture = null;
  }

  /// Closes the open SQLite database connection if active and resets the cached handle.
  static Future<void> closeDatabase() async {
    final pending = _initFuture;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
      _initFuture = null;
    }
    final db = _database;
    _database = null;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }

  static final Random _secureRandom = Random.secure();

  /// Generates an RFC 4122 compliant UUID v4 without external package overhead.
  static String generateUuidV4() {
    final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
    bytes[6] = (bytes[6] & 0x0F) | 0x40;
    bytes[8] = (bytes[8] & 0x3F) | 0x80;
    String hex(int byte) => byte.toRadixString(16).padLeft(2, '0');
    final b = bytes.map(hex).toList();
    return '${b[0]}${b[1]}${b[2]}${b[3]}-'
        '${b[4]}${b[5]}-'
        '${b[6]}${b[7]}-'
        '${b[8]}${b[9]}-'
        '${b[10]}${b[11]}${b[12]}${b[13]}${b[14]}${b[15]}';
  }

  /// Canonical stable `client_id` for the 15 explicitly recognized default categories.
  static String canonicalDefaultCategoryClientId(String name) {
    final normalized = name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_');
    return 'default-$normalized';
  }

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) return _database!;
    final inFlight = _initFuture;
    if (inFlight != null) {
      return await inFlight;
    }
    final future = _initDatabase();
    _initFuture = future;
    try {
      final db = await future;
      _database = db;
      return db;
    } finally {
      if (identical(_initFuture, future)) {
        _initFuture = null;
      }
    }
  }

  Future<Database> _initDatabase() async {
    final String path =
        testDatabasePath ?? join(await getDatabasesPath(), 'expense_tracker.db');
    final MigrationIdentityContext migrationContext =
        testMigrationIdentityContext ??
            await AuthSessionService.instance.resolveMigrationIdentityContext();

    return await openDatabase(
      path,
      version: currentDbVersion,
      onConfigure: (db) async {
        await db.execute("PRAGMA foreign_keys = ON");
      },
      onCreate: (db, version) async {
        await _createTables(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 4) {
          await _migrateV3ToV4(db, migrationContext);
        }
      },
      onOpen: (db) async {
        if (!allowUninitializedWritesForTesting) {
          await reclassifyUnscopedToLegacyUnresolved(db);
        }
        await removeDefaultArchivedBooks(db);
      },
    );
  }

  Future<void> _createTables(Database db) async {
    // 1. Books Table
    await db.execute('''
      CREATE TABLE books (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id INTEGER UNIQUE,
        client_id TEXT,
        owner_scope TEXT NOT NULL DEFAULT '${AuthSessionService.unscopedDefaultScope}',
        migration_status INTEGER NOT NULL DEFAULT 0,
        name TEXT NOT NULL,
        subtitle TEXT,
        archived INTEGER DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0
      )
    ''');

    // 2. Categories Table
    await db.execute('''
      CREATE TABLE categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id INTEGER UNIQUE,
        client_id TEXT,
        owner_scope TEXT NOT NULL DEFAULT '${AuthSessionService.unscopedDefaultScope}',
        migration_status INTEGER NOT NULL DEFAULT 0,
        is_default INTEGER NOT NULL DEFAULT 0,
        name TEXT NOT NULL,
        icon TEXT,
        color TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0
      )
    ''');

    // 3. Expenses Table
    await db.execute('''
      CREATE TABLE expenses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id INTEGER UNIQUE,
        client_id TEXT,
        owner_scope TEXT NOT NULL DEFAULT '${AuthSessionService.unscopedDefaultScope}',
        migration_status INTEGER NOT NULL DEFAULT 0,
        description TEXT,
        amount REAL,
        amount_minor INTEGER,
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

    // 4. Investments Table
    await db.execute('''
      CREATE TABLE investments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id INTEGER UNIQUE,
        client_id TEXT,
        owner_scope TEXT NOT NULL DEFAULT '${AuthSessionService.unscopedDefaultScope}',
        migration_status INTEGER NOT NULL DEFAULT 0,
        description TEXT NOT NULL,
        amount REAL,
        amount_minor INTEGER,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0
      )
    ''');

    // 5. Pending Sync Table
    await db.execute('''
      CREATE TABLE pending_sync (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        table_name TEXT NOT NULL,
        server_id INTEGER,
        client_id TEXT,
        owner_scope TEXT NOT NULL DEFAULT '${AuthSessionService.unscopedDefaultScope}',
        action TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    // 6. App Meta Table (crash-safe migration & legacy recovery state)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');

    await _createIndexes(db);
  }

  Future<void> _createIndexes(DatabaseExecutor db) async {
    for (final table in const ['books', 'categories', 'expenses', 'investments']) {
      await db.execute('''
        CREATE UNIQUE INDEX IF NOT EXISTS idx_${table}_owner_client
        ON $table (owner_scope, client_id)
        WHERE client_id IS NOT NULL
      ''');
      await db.execute('''
        CREATE INDEX IF NOT EXISTS idx_${table}_owner_scope
        ON $table (owner_scope)
      ''');
    }
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_pending_sync_owner_scope
      ON pending_sync (owner_scope)
    ''');
  }

  Future<void> _addColumnIfMissing(
    DatabaseExecutor db,
    String table,
    String columnName,
    String columnDefinition,
  ) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    final exists = columns.any(
      (c) => (c['name']?.toString().toLowerCase() ?? '') == columnName.toLowerCase(),
    );
    if (!exists) {
      await db.execute('ALTER TABLE $table ADD COLUMN $columnDefinition');
    }
  }

  /// Non-destructive SQLite v3 -> v4 upgrade executed within sqflite's upgrade transaction.
  ///
  /// Keeps `PRAGMA foreign_keys = ON` intact, preserves all row IDs and FKs,
  /// classifies existing records into `user:<id>` or `legacy_unresolved`,
  /// backfills `client_id` + `amount_minor`, and verifies `PRAGMA foreign_key_check`.
  Future<void> _migrateV3ToV4(
    DatabaseExecutor db,
    MigrationIdentityContext identityContext,
  ) async {
    // 1. Ensure app_meta table exists
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');

    // 2. Additive column upgrades (never drop or rebuild tables)
    const legacyDefault = AuthSessionService.legacyUnresolvedScope;

    await _addColumnIfMissing(db, 'books', 'client_id', 'client_id TEXT');
    await _addColumnIfMissing(
      db,
      'books',
      'owner_scope',
      "owner_scope TEXT NOT NULL DEFAULT '$legacyDefault'",
    );
    await _addColumnIfMissing(
      db,
      'books',
      'migration_status',
      'migration_status INTEGER NOT NULL DEFAULT 0',
    );

    await _addColumnIfMissing(db, 'categories', 'client_id', 'client_id TEXT');
    await _addColumnIfMissing(
      db,
      'categories',
      'owner_scope',
      "owner_scope TEXT NOT NULL DEFAULT '$legacyDefault'",
    );
    await _addColumnIfMissing(
      db,
      'categories',
      'migration_status',
      'migration_status INTEGER NOT NULL DEFAULT 0',
    );
    await _addColumnIfMissing(
      db,
      'categories',
      'is_default',
      'is_default INTEGER NOT NULL DEFAULT 0',
    );

    await _addColumnIfMissing(db, 'expenses', 'client_id', 'client_id TEXT');
    await _addColumnIfMissing(
      db,
      'expenses',
      'owner_scope',
      "owner_scope TEXT NOT NULL DEFAULT '$legacyDefault'",
    );
    await _addColumnIfMissing(
      db,
      'expenses',
      'migration_status',
      'migration_status INTEGER NOT NULL DEFAULT 0',
    );
    await _addColumnIfMissing(db, 'expenses', 'amount_minor', 'amount_minor INTEGER');

    await _addColumnIfMissing(db, 'investments', 'client_id', 'client_id TEXT');
    await _addColumnIfMissing(
      db,
      'investments',
      'owner_scope',
      "owner_scope TEXT NOT NULL DEFAULT '$legacyDefault'",
    );
    await _addColumnIfMissing(
      db,
      'investments',
      'migration_status',
      'migration_status INTEGER NOT NULL DEFAULT 0',
    );
    await _addColumnIfMissing(
        db, 'investments', 'amount_minor', 'amount_minor INTEGER');

    await _addColumnIfMissing(
      db,
      'pending_sync',
      'owner_scope',
      "owner_scope TEXT NOT NULL DEFAULT '$legacyDefault'",
    );
    await _addColumnIfMissing(db, 'pending_sync', 'client_id', 'client_id TEXT');

    // 3. Determine deterministic owner_scope for existing v3 rows
    final String resolvedScope = identityContext.resolvedUserScope ??
        AuthSessionService.legacyUnresolvedScope;

    for (final table in const [
      'books',
      'categories',
      'expenses',
      'investments',
      'pending_sync',
    ]) {
      await db.execute('UPDATE $table SET owner_scope = ?', [resolvedScope]);
    }

    // 4. Backfill categories (default flag + client_id)
    final catRows = await db.query(
      'categories',
      columns: ['id', 'server_id', 'client_id', 'name', 'synced'],
      orderBy: 'id ASC',
    );
    final usedCatClientIds = <String>{};
    bool hasCustomCategories = false;
    for (final row in catRows) {
      final int id = row['id'] as int;
      final String name = (row['name']?.toString() ?? '').trim();
      final String lowerName = name.toLowerCase();
      final bool isDefault = row['server_id'] == null &&
          row['synced'] == 1 &&
          recognizedDefaultCategoryNamesLower.contains(lowerName);
      if (!isDefault) {
        hasCustomCategories = true;
      }

      String? clientId = row['client_id']?.toString().trim();
      if (clientId == null || clientId.isEmpty) {
        if (isDefault) {
          final candidate = canonicalDefaultCategoryClientId(name);
          clientId = usedCatClientIds.contains(candidate)
              ? generateUuidV4()
              : candidate;
        } else {
          clientId = generateUuidV4();
        }
      }
      usedCatClientIds.add(clientId);

      await db.update(
        'categories',
        {
          'client_id': clientId,
          'is_default': isDefault ? 1 : 0,
          'migration_status': 0,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    }

    // 5. Backfill books client_id
    final bookRows = await db.query(
      'books',
      columns: ['id', 'client_id'],
      orderBy: 'id ASC',
    );
    for (final row in bookRows) {
      final int id = row['id'] as int;
      final String existingCid = (row['client_id']?.toString() ?? '').trim();
      await db.update(
        'books',
        {
          'client_id': existingCid.isNotEmpty ? existingCid : generateUuidV4(),
          'migration_status': 0,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    }

    // 6. Backfill expenses client_id + amount_minor
    final expRows = await db.query(
      'expenses',
      columns: ['id', 'client_id', 'amount', 'amount_minor'],
      orderBy: 'id ASC',
    );
    for (final row in expRows) {
      final int id = row['id'] as int;
      final String existingCid = (row['client_id']?.toString() ?? '').trim();
      final int amountMinor = row['amount_minor'] is int
          ? row['amount_minor'] as int
          : MoneyUtils.toMinorUnits(row['amount']);
      await db.update(
        'expenses',
        {
          'client_id': existingCid.isNotEmpty ? existingCid : generateUuidV4(),
          'amount_minor': amountMinor,
          'migration_status': 0,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    }

    // 7. Backfill investments client_id + amount_minor
    final invRows = await db.query(
      'investments',
      columns: ['id', 'client_id', 'amount', 'amount_minor'],
      orderBy: 'id ASC',
    );
    for (final row in invRows) {
      final int id = row['id'] as int;
      final String existingCid = (row['client_id']?.toString() ?? '').trim();
      final int amountMinor = row['amount_minor'] is int
          ? row['amount_minor'] as int
          : MoneyUtils.toMinorUnits(row['amount']);
      await db.update(
        'investments',
        {
          'client_id': existingCid.isNotEmpty ? existingCid : generateUuidV4(),
          'amount_minor': amountMinor,
          'migration_status': 0,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    }

    // 8. Record legacy recovery metadata when ownership could not be verified
    if (resolvedScope == AuthSessionService.legacyUnresolvedScope) {
      final pendingCountRes =
          await db.rawQuery('SELECT COUNT(*) AS cnt FROM pending_sync');
      final int pendingCnt =
          (pendingCountRes.first['cnt'] as num?)?.toInt() ?? 0;
      final bool hasAnyUserRows = bookRows.isNotEmpty ||
          expRows.isNotEmpty ||
          invRows.isNotEmpty ||
          pendingCnt > 0 ||
          hasCustomCategories;

      if (hasAnyUserRows) {
        await db.insert(
          'app_meta',
          {'key': metaLegacyRecoveryNeeded, 'value': '1'},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        if (identityContext.lastLoggedInEmail != null &&
            identityContext.lastLoggedInEmail!.isNotEmpty) {
          await db.insert(
            'app_meta',
            {
              'key': metaLegacyUnresolvedEmail,
              'value': identityContext.lastLoggedInEmail!,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    }

    // 9. Create indexes
    await _createIndexes(db);

    // 10. Verify foreign key integrity before committing the upgrade transaction
    final fkViolations = await db.rawQuery('PRAGMA foreign_key_check');
    if (fkViolations.isNotEmpty) {
      throw StateError(
        'SQLite v3->v4 migration failed PRAGMA foreign_key_check: $fkViolations',
      );
    }
  }

  /// Runs `PRAGMA foreign_key_check` and returns any violation rows (empty when valid).
  Future<List<Map<String, dynamic>>> runForeignKeyCheck([DatabaseExecutor? dbExecutor]) async {
    final db = dbExecutor ?? await database;
    return await db.rawQuery('PRAGMA foreign_key_check');
  }

  // ==========================================
  // OWNER SCOPE HELPERS & APP META
  // ==========================================

  String _resolveWriteOwnerScope(String? explicitScope) {
    if (explicitScope != null && explicitScope.trim().isNotEmpty) {
      final trimmed = explicitScope.trim();
      if (!allowUninitializedWritesForTesting &&
          trimmed == AuthSessionService.unscopedDefaultScope) {
        throw StateError(
          'Refusing to write SQLite record with unscoped owner_scope in production.',
        );
      }
      return trimmed;
    }

    if (AuthSessionService.instance.isAuthenticated ||
        AuthSessionService.instance.isGuest) {
      return AuthSessionService.instance.activeOwnerScope;
    }

    if (allowUninitializedWritesForTesting) {
      return AuthSessionService.unscopedDefaultScope;
    }

    throw StateError(
      'Refusing to write SQLite record without an initialized authenticated or guest session.',
    );
  }

  /// Detects any `'unscoped'` rows across all 5 tables (`books`, `categories`,
  /// `expenses`, `investments`, `pending_sync`) and safely reclassifies them as
  /// `'legacy_unresolved'` inside a single transaction.
  ///
  /// Preserves row IDs, foreign-key relationships, financial values, and
  /// pending deletion entries, handles default-category uniqueness safely, and
  /// is strictly idempotent.
  Future<int> reclassifyUnscopedToLegacyUnresolved([Database? dbExecutor]) async {
    final db = dbExecutor ?? await database;
    const unscoped = AuthSessionService.unscopedDefaultScope;
    const legacy = AuthSessionService.legacyUnresolvedScope;

    return await db.transaction((txn) async {
      int totalUpdated = 0;
      bool hasNonDefaultUserData = false;

      // 1. Reclassify categories safely (avoiding (owner_scope, client_id) collisions)
      final unscopedCats = await txn.query(
        'categories',
        where: 'owner_scope = ?',
        whereArgs: [unscoped],
        orderBy: 'id ASC',
      );
      for (final cat in unscopedCats) {
        final int catId = cat['id'] as int;
        final String cid = (cat['client_id']?.toString() ?? '').trim();
        final bool isDefault = (cat['is_default'] as num?)?.toInt() == 1;
        final bool hasServerId = cat['server_id'] != null;

        if (cid.isNotEmpty) {
          final existingLegacy = await txn.query(
            'categories',
            columns: ['id'],
            where: 'owner_scope = ? AND client_id = ?',
            whereArgs: [legacy, cid],
            limit: 1,
          );
          if (existingLegacy.isNotEmpty) {
            final int legacyCatId = existingLegacy.first['id'] as int;
            if (isDefault && !hasServerId) {
              // Remap any unscoped/legacy expenses referencing this duplicate default category
              await txn.update(
                'expenses',
                {'category_id': legacyCatId},
                where: 'category_id = ?',
                whereArgs: [catId],
              );
              await txn.delete('categories', where: 'id = ?', whereArgs: [catId]);
              totalUpdated++;
              continue;
            } else {
              // Custom category with colliding client_id: assign fresh UUID before moving scope
              await txn.update(
                'categories',
                {'client_id': generateUuidV4(), 'owner_scope': legacy},
                where: 'id = ?',
                whereArgs: [catId],
              );
              hasNonDefaultUserData = true;
              totalUpdated++;
              continue;
            }
          }
        }

        await txn.update(
          'categories',
          {'owner_scope': legacy},
          where: 'id = ?',
          whereArgs: [catId],
        );
        if (!isDefault || hasServerId) {
          hasNonDefaultUserData = true;
        }
        totalUpdated++;
      }

      // 2. Reclassify books, expenses, and investments preserving IDs and client_ids
      for (final table in const ['books', 'expenses', 'investments']) {
        final rows = await txn.query(
          table,
          columns: ['id', 'client_id'],
          where: 'owner_scope = ?',
          whereArgs: [unscoped],
          orderBy: 'id ASC',
        );
        for (final row in rows) {
          final int id = row['id'] as int;
          final String cid = (row['client_id']?.toString() ?? '').trim();
          final Map<String, Object?> updates = {'owner_scope': legacy};
          if (cid.isNotEmpty) {
            final collision = await txn.query(
              table,
              columns: ['id'],
              where: 'owner_scope = ? AND client_id = ?',
              whereArgs: [legacy, cid],
              limit: 1,
            );
            if (collision.isNotEmpty) {
              updates['client_id'] = generateUuidV4();
            }
          }
          totalUpdated += await txn.update(
            table,
            updates,
            where: 'id = ?',
            whereArgs: [id],
          );
          hasNonDefaultUserData = true;
        }
      }

      // 3. Reclassify pending_sync entries preserving deletion intent
      final pendingUpdated = await txn.update(
        'pending_sync',
        {'owner_scope': legacy},
        where: 'owner_scope = ?',
        whereArgs: [unscoped],
      );
      totalUpdated += pendingUpdated;
      if (pendingUpdated > 0) {
        hasNonDefaultUserData = true;
      }

      if (hasNonDefaultUserData) {
        await txn.insert(
          'app_meta',
          {'key': metaLegacyRecoveryNeeded, 'value': '1'},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      final fkViolations = await txn.rawQuery('PRAGMA foreign_key_check');
      if (fkViolations.isNotEmpty) {
        throw StateError(
          'Reclassifying unscoped rows violated FK integrity: $fkViolations',
        );
      }

      return totalUpdated;
    });
  }

  ({String clause, List<Object?> args}) _scopeFilter({
    String? ownerScope,
    String alias = '',
    bool includeLegacyUnresolved = false,
  }) {
    final String col = alias.isEmpty ? 'owner_scope' : '$alias.owner_scope';
    if (ownerScope != null && ownerScope.trim().isNotEmpty) {
      return (clause: '$col = ?', args: [ownerScope.trim()]);
    }
    final session = AuthSessionService.instance;
    if (session.isAuthenticated) {
      return (clause: '$col = ?', args: [session.activeOwnerScope]);
    }
    if (session.isGuest) {
      return (clause: '$col = ?', args: [AuthSessionService.guestOwnerScope]);
    }
    if (allowUninitializedWritesForTesting) {
      if (includeLegacyUnresolved) {
        return (clause: '1 = 1', args: const []);
      }
      return (
        clause: '$col = ?',
        args: [AuthSessionService.unscopedDefaultScope],
      );
    }
    // Fail-closed in production when session is uninitialized so records from
    // guest, authenticated accounts, or legacy_unresolved are never leaked.
    return (clause: '1 = 0', args: const []);
  }

  bool _canAutoSeedCategories(String? explicitScope) {
    if (explicitScope != null && explicitScope.trim().isNotEmpty) {
      final trimmed = explicitScope.trim();
      if (!allowUninitializedWritesForTesting &&
          trimmed == AuthSessionService.unscopedDefaultScope) {
        return false;
      }
      return true;
    }
    if (AuthSessionService.instance.isAuthenticated ||
        AuthSessionService.instance.isGuest) {
      return true;
    }
    return allowUninitializedWritesForTesting;
  }

  Future<int> _insertEntityTx(
    Transaction txn,
    String tableName,
    Map<String, dynamic> cleanRow,
    String resolvedScope,
  ) async {
    final int? serverId = (cleanRow['server_id'] as num?)?.toInt();
    final String clientId = (cleanRow['client_id']?.toString() ?? '').trim();

    if (serverId != null) {
      final conflictRows = await txn.query(
        tableName,
        columns: ['id', 'owner_scope'],
        where: 'server_id = ? AND owner_scope != ?',
        whereArgs: [serverId, resolvedScope],
        limit: 1,
      );
      if (conflictRows.isNotEmpty) {
        throw ServerIdScopeConflictException(
          tableName: tableName,
          serverId: serverId,
          existingOwnerScope:
              conflictRows.first['owner_scope']?.toString() ?? '',
          attemptedOwnerScope: resolvedScope,
        );
      }

      final sameScopeByServer = await txn.query(
        tableName,
        columns: ['id', 'client_id'],
        where: 'server_id = ? AND owner_scope = ?',
        whereArgs: [serverId, resolvedScope],
        limit: 1,
      );
      if (sameScopeByServer.isNotEmpty) {
        final int existingId = sameScopeByServer.first['id'] as int;
        final existingCid =
            (sameScopeByServer.first['client_id']?.toString() ?? '').trim();
        final updateData = Map<String, dynamic>.from(cleanRow)
          ..remove('id')
          ..remove('owner_scope');
        if (existingCid.isNotEmpty && clientId.isEmpty) {
          updateData['client_id'] = existingCid;
        }
        await txn.update(
          tableName,
          updateData,
          where: 'id = ? AND owner_scope = ?',
          whereArgs: [existingId, resolvedScope],
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        return existingId;
      }
    }

    if (clientId.isNotEmpty) {
      final sameScopeByClient = await txn.query(
        tableName,
        columns: ['id', 'server_id'],
        where: 'owner_scope = ? AND client_id = ?',
        whereArgs: [resolvedScope, clientId],
        limit: 1,
      );
      if (sameScopeByClient.isNotEmpty) {
        final int existingId = sameScopeByClient.first['id'] as int;
        final int? existingServerId =
            (sameScopeByClient.first['server_id'] as num?)?.toInt();
        final updateData = Map<String, dynamic>.from(cleanRow)
          ..remove('id')
          ..remove('owner_scope');
        if (updateData['server_id'] == null && existingServerId != null) {
          updateData['server_id'] = existingServerId;
        }
        await txn.update(
          tableName,
          updateData,
          where: 'id = ? AND owner_scope = ?',
          whereArgs: [existingId, resolvedScope],
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        return existingId;
      }
    }

    return await txn.insert(
      tableName,
      cleanRow,
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
  }

  Future<String?> getAppMeta(String key) async {
    final db = await database;
    final rows =
        await db.query('app_meta', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value']?.toString();
  }

  Future<void> setAppMeta(String key, String? value) async {
    final db = await database;
    if (value == null) {
      await db.delete('app_meta', where: 'key = ?', whereArgs: [key]);
    } else {
      await db.insert(
        'app_meta',
        {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  // ==========================================
  // LEGACY UNRESOLVED INSPECTION & EXPLICIT RECOVERY
  // ==========================================

  Future<LegacyUnresolvedSummary> getLegacyUnresolvedSummary() async {
    final db = await database;
    const scope = AuthSessionService.legacyUnresolvedScope;

    final rows = await db.rawQuery('''
      SELECT
        (SELECT COUNT(*) FROM books WHERE owner_scope = ?) AS books_cnt,
        (SELECT COUNT(*) FROM categories WHERE owner_scope = ?) AS cats_cnt,
        (SELECT COUNT(*) FROM categories WHERE owner_scope = ? AND is_default = 0) AS custom_cats_cnt,
        (SELECT COUNT(*) FROM expenses WHERE owner_scope = ?) AS exps_cnt,
        (SELECT COUNT(*) FROM investments WHERE owner_scope = ?) AS invs_cnt,
        (SELECT COUNT(*) FROM pending_sync WHERE owner_scope = ?) AS pending_cnt,
        (SELECT COALESCE(SUM(CASE WHEN credit = 1 THEN COALESCE(amount_minor, CAST(ROUND(COALESCE(amount, 0.0) * 100) AS INTEGER)) ELSE 0 END), 0) FROM expenses WHERE owner_scope = ?) AS inc_minor,
        (SELECT COALESCE(SUM(CASE WHEN credit != 1 OR credit IS NULL THEN COALESCE(amount_minor, CAST(ROUND(COALESCE(amount, 0.0) * 100) AS INTEGER)) ELSE 0 END), 0) FROM expenses WHERE owner_scope = ?) AS exp_minor,
        (SELECT COALESCE(SUM(COALESCE(amount_minor, CAST(ROUND(COALESCE(amount, 0.0) * 100) AS INTEGER))), 0) FROM investments WHERE owner_scope = ?) AS inv_minor,
        (SELECT value FROM app_meta WHERE key = ? LIMIT 1) AS legacy_email
    ''', [
      scope,
      scope,
      scope,
      scope,
      scope,
      scope,
      scope,
      scope,
      scope,
      metaLegacyUnresolvedEmail,
    ]);

    final row = rows.first;
    final int totalIncomeMinor = (row['inc_minor'] as num?)?.toInt() ?? 0;
    final int totalExpensesMinor = (row['exp_minor'] as num?)?.toInt() ?? 0;
    final int netBalanceMinor = totalIncomeMinor - totalExpensesMinor;

    return LegacyUnresolvedSummary(
      booksCount: (row['books_cnt'] as num?)?.toInt() ?? 0,
      categoriesCount: (row['cats_cnt'] as num?)?.toInt() ?? 0,
      customCategoriesCount: (row['custom_cats_cnt'] as num?)?.toInt() ?? 0,
      expensesCount: (row['exps_cnt'] as num?)?.toInt() ?? 0,
      investmentsCount: (row['invs_cnt'] as num?)?.toInt() ?? 0,
      pendingDeletesCount: (row['pending_cnt'] as num?)?.toInt() ?? 0,
      totalIncomeMinor: totalIncomeMinor,
      totalExpensesMinor: totalExpensesMinor,
      netBalanceMinor: netBalanceMinor,
      totalInvestmentsMinor: (row['inv_minor'] as num?)?.toInt() ?? 0,
      legacyEmail: row['legacy_email']?.toString(),
    );
  }

  /// Loads detailed unresolved rows ONLY after explicit user action ("Review").
  Future<LegacyUnresolvedPreview> getLegacyUnresolvedPreview() async {
    final db = await database;
    const scope = AuthSessionService.legacyUnresolvedScope;
    final summary = await getLegacyUnresolvedSummary();

    final books = await db.query(
      'books',
      where: 'owner_scope = ?',
      whereArgs: [scope],
      orderBy: 'created_at DESC',
    );
    final categories = await db.query(
      'categories',
      where: 'owner_scope = ?',
      whereArgs: [scope],
      orderBy: 'is_default ASC, name ASC',
    );
    final rawExpenses = await db.rawQuery('''
      SELECT e.*,
        c.name AS category_name,
        c.icon AS category_icon,
        c.color AS category_color,
        b.name AS book_name
      FROM expenses e
      LEFT JOIN categories c ON e.category_id = c.id AND c.owner_scope = e.owner_scope
      LEFT JOIN books b ON e.book_id = b.id AND b.owner_scope = e.owner_scope
      WHERE e.owner_scope = ?
      ORDER BY e.date DESC
    ''', [scope]);
    final expenses = rawExpenses.map((r) => _formatExpenseRow(r)).toList();
    final investments = await db.query(
      'investments',
      where: 'owner_scope = ?',
      whereArgs: [scope],
      orderBy: 'created_at DESC',
    );
    final pendingDeletes = await db.query(
      'pending_sync',
      where: 'owner_scope = ?',
      whereArgs: [scope],
      orderBy: 'created_at DESC',
    );

    return LegacyUnresolvedPreview(
      summary: summary,
      books: books,
      categories: categories,
      expenses: expenses,
      investments: investments,
      pendingDeletes: pendingDeletes,
    );
  }

  static bool _isEquivalentCanonicalDefaultCategory(Map<String, dynamic> cat) {
    final bool isDefault = (cat['is_default'] as num?)?.toInt() == 1;
    final String name = (cat['name']?.toString() ?? '').trim();
    final String cid = (cat['client_id']?.toString() ?? '').trim();
    if (!isDefault || name.isEmpty || cid.isEmpty) return false;
    return recognizedDefaultCategoryNamesLower.contains(name.toLowerCase()) &&
        cid == canonicalDefaultCategoryClientId(name);
  }

  /// Claims `legacy_unresolved` records into `user:<userId>` inside a single
  /// collision-safe transaction.
  ///
  /// When [requireEmailMatch] is true, only claims records if `app_meta` has a
  /// matching `legacy_unresolved_email`. UI callers must obtain explicit user
  /// confirmation before setting [requireEmailMatch] to false.
  ///
  /// Collision handling:
  /// - Canonical default category collisions reassign legacy expenses onto the
  ///   authenticated account's equivalent default category before deleting only
  ///   the redundant default stub (failing cleanly if `server_id`s conflict).
  /// - Custom category `client_id` collisions preserve both categories and all
  ///   expense relationships by assigning a fresh UUID to the legacy category
  ///   (unless conflicting synced `server_id`s prevent safe resolution).
  /// - Any `server_id` conflict or unresolvable collision throws
  ///   [LegacyClaimConflictException], rolling back the entire transaction.
  Future<int> claimLegacyUnresolvedRecords({
    required int userId,
    required String email,
    bool requireEmailMatch = true,
  }) async {
    return await SyncEngine.runGuardedDataOperation<int>(
      operationType: 'DatabaseHelper.claimLegacyUnresolvedRecords',
      ownerScope: AuthSessionService.legacyUnresolvedScope,
      action: (_) async {
        if (userId <= 0) return 0;
        final db = await database;
        final normalizedEmail = email.trim().toLowerCase();

        return await db.transaction((txn) async {
      final metaRows = await txn.query(
        'app_meta',
        where: 'key = ?',
        whereArgs: [metaLegacyUnresolvedEmail],
        limit: 1,
      );
      final String? storedEmail = metaRows.isNotEmpty
          ? metaRows.first['value']?.toString().trim().toLowerCase()
          : null;

      if (requireEmailMatch) {
        if (storedEmail == null ||
            storedEmail.isEmpty ||
            storedEmail != normalizedEmail) {
          return 0;
        }
      }

      final targetScope = AuthSessionService.userOwnerScope(userId);
      const legacyScope = AuthSessionService.legacyUnresolvedScope;
      int totalUpdated = 0;

      // 1. Claim categories safely
      final legacyCats = await txn.query(
        'categories',
        where: 'owner_scope = ?',
        whereArgs: [legacyScope],
        orderBy: 'id ASC',
      );
      for (final cat in legacyCats) {
        final int catId = cat['id'] as int;
        final String cid = (cat['client_id']?.toString() ?? '').trim();
        final int? legacyServerId = (cat['server_id'] as num?)?.toInt();

        if (legacyServerId != null) {
          final serverConflict = await txn.query(
            'categories',
            columns: ['id', 'owner_scope'],
            where: 'server_id = ? AND owner_scope != ?',
            whereArgs: [legacyServerId, legacyScope],
            limit: 1,
          );
          if (serverConflict.isNotEmpty) {
            throw LegacyClaimConflictException(
              tableName: 'categories',
              serverId: legacyServerId,
              clientId: cid,
              reason:
                  'Category "${cat['name']}" conflicts with an existing record sharing server ID $legacyServerId.',
            );
          }
        }

        if (cid.isNotEmpty) {
          final existingByClient = await txn.query(
            'categories',
            where: 'owner_scope = ? AND client_id = ?',
            whereArgs: [targetScope, cid],
            limit: 1,
          );
          if (existingByClient.isNotEmpty) {
            final targetCat = existingByClient.first;
            final int targetCatId = targetCat['id'] as int;
            final int? targetServerId = (targetCat['server_id'] as num?)?.toInt();

            if (_isEquivalentCanonicalDefaultCategory(cat) &&
                _isEquivalentCanonicalDefaultCategory(targetCat)) {
              if (legacyServerId != null &&
                  targetServerId != null &&
                  legacyServerId != targetServerId) {
                throw LegacyClaimConflictException(
                  tableName: 'categories',
                  serverId: legacyServerId,
                  clientId: cid,
                  reason:
                      'Default category "${cat['name']}" has conflicting server IDs ($legacyServerId vs $targetServerId).',
                );
              }

              await txn.update(
                'expenses',
                {'category_id': targetCatId},
                where: 'category_id = ? AND owner_scope = ?',
                whereArgs: [catId, legacyScope],
              );
              await txn.delete(
                'categories',
                where: 'id = ? AND owner_scope = ?',
                whereArgs: [catId, legacyScope],
              );
              if (legacyServerId != null && targetServerId == null) {
                await txn.update(
                  'categories',
                  {
                    'server_id': legacyServerId,
                    'synced': cat['synced'] ?? 1,
                  },
                  where: 'id = ? AND owner_scope = ?',
                  whereArgs: [targetCatId, targetScope],
                  conflictAlgorithm: ConflictAlgorithm.abort,
                );
              }
              totalUpdated++;
              continue;
            }

            // Custom category collision: never delete or merge unrelated custom categories.
            if (legacyServerId != null && targetServerId != null) {
              throw LegacyClaimConflictException(
                tableName: 'categories',
                serverId: legacyServerId,
                clientId: cid,
                reason:
                    'Custom category "${cat['name']}" shares client ID $cid with an already synced category ($targetServerId vs $legacyServerId).',
              );
            }

            await txn.update(
              'categories',
              {
                'client_id': generateUuidV4(),
                'owner_scope': targetScope,
              },
              where: 'id = ? AND owner_scope = ?',
              whereArgs: [catId, legacyScope],
              conflictAlgorithm: ConflictAlgorithm.abort,
            );
            totalUpdated++;
            continue;
          }
        }

        await txn.update(
          'categories',
          {'owner_scope': targetScope},
          where: 'id = ? AND owner_scope = ?',
          whereArgs: [catId, legacyScope],
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        totalUpdated++;
      }

      // 2. Claim books, expenses, and investments cleanly without overwriting
      for (final table in const ['books', 'expenses', 'investments']) {
        final rows = await txn.query(
          table,
          columns: ['id', 'client_id', 'server_id'],
          where: 'owner_scope = ?',
          whereArgs: [legacyScope],
          orderBy: 'id ASC',
        );
        for (final row in rows) {
          final int rowId = row['id'] as int;
          final String cid = (row['client_id']?.toString() ?? '').trim();
          final int? rowServerId = (row['server_id'] as num?)?.toInt();

          if (rowServerId != null) {
            final serverConflict = await txn.query(
              table,
              columns: ['id', 'owner_scope'],
              where: 'server_id = ? AND owner_scope != ?',
              whereArgs: [rowServerId, legacyScope],
              limit: 1,
            );
            if (serverConflict.isNotEmpty) {
              throw LegacyClaimConflictException(
                tableName: table,
                serverId: rowServerId,
                clientId: cid,
                reason:
                    'Conflict in $table: server ID $rowServerId already belongs to another scope.',
              );
            }
          }

          if (cid.isNotEmpty) {
            final clientConflict = await txn.query(
              table,
              columns: ['id', 'server_id'],
              where: 'owner_scope = ? AND client_id = ?',
              whereArgs: [targetScope, cid],
              limit: 1,
            );
            if (clientConflict.isNotEmpty) {
              throw LegacyClaimConflictException(
                tableName: table,
                serverId: rowServerId ??
                    (clientConflict.first['server_id'] as num?)?.toInt(),
                clientId: cid,
                reason:
                    'Conflict in $table: client ID $cid already exists in the authenticated account.',
              );
            }
          }

          totalUpdated += await txn.update(
            table,
            {'owner_scope': targetScope},
            where: 'id = ? AND owner_scope = ?',
            whereArgs: [rowId, legacyScope],
            conflictAlgorithm: ConflictAlgorithm.abort,
          );
        }
      }

      // 3. Claim pending_sync entries while preserving deletion/sync intent
      final pendingRows = await txn.query(
        'pending_sync',
        where: 'owner_scope = ?',
        whereArgs: [legacyScope],
        orderBy: 'id ASC',
      );
      for (final pending in pendingRows) {
        final int pendingId = pending['id'] as int;
        final String tName = pending['table_name']?.toString() ?? '';
        final int? pServerId = (pending['server_id'] as num?)?.toInt();
        final String action = pending['action']?.toString() ?? '';

        if (pServerId != null) {
          final duplicate = await txn.query(
            'pending_sync',
            columns: ['id'],
            where:
                'owner_scope = ? AND table_name = ? AND server_id = ? AND action = ?',
            whereArgs: [targetScope, tName, pServerId, action],
            limit: 1,
          );
          if (duplicate.isNotEmpty) {
            await txn.delete(
              'pending_sync',
              where: 'id = ? AND owner_scope = ?',
              whereArgs: [pendingId, legacyScope],
            );
            totalUpdated++;
            continue;
          }
        }

        totalUpdated += await txn.update(
          'pending_sync',
          {'owner_scope': targetScope},
          where: 'id = ? AND owner_scope = ?',
          whereArgs: [pendingId, legacyScope],
        );
      }

      await txn.delete(
        'app_meta',
        where: 'key IN (?, ?)',
        whereArgs: [metaLegacyUnresolvedEmail, metaLegacyRecoveryNeeded],
      );

      final fkViolations = await txn.rawQuery('PRAGMA foreign_key_check');
      if (fkViolations.isNotEmpty) {
        throw StateError(
          'Claiming legacy_unresolved records violated FK integrity: $fkViolations',
        );
      }

          return totalUpdated;
        });
      },
    );
  }

  /// Explicitly discards `legacy_unresolved` records ONLY after explicit user action.
  Future<int> discardLegacyUnresolvedRecords() async {
    return await SyncEngine.runGuardedDataOperation<int>(
      operationType: 'DatabaseHelper.discardLegacyUnresolvedRecords',
      ownerScope: AuthSessionService.legacyUnresolvedScope,
      action: (_) async {
        final db = await database;
        const legacyScope = AuthSessionService.legacyUnresolvedScope;

        return await db.transaction((txn) async {
          int deleted = 0;
          for (final table in const [
            'expenses',
            'books',
            'categories',
            'investments',
            'pending_sync',
          ]) {
            deleted += await txn.delete(
              table,
              where: 'owner_scope = ?',
              whereArgs: [legacyScope],
            );
          }
          await txn.delete(
            'app_meta',
            where: 'key IN (?, ?)',
            whereArgs: [metaLegacyUnresolvedEmail, metaLegacyRecoveryNeeded],
          );
          return deleted;
        });
      },
    );
  }

  // ==========================================
  // BACKLOG COMPATIBILITY METHODS
  // ==========================================

  Future<void> insertExpense({
    required String description,
    required double amount,
    required bool credit,
    required String date,
    required int categoryId,
    required String categoryName,
    required int bookId,
    String? ownerScope,
  }) async {
    await SyncEngine.runGuardedDataOperation<void>(
      operationType: 'DatabaseHelper.insertExpense',
      ownerScope: ownerScope,
      action: (_) async {
        final db = await database;
        final nowStr = DateTime.now().toIso8601String();
        final scope = _resolveWriteOwnerScope(ownerScope);
        final minor = MoneyUtils.toMinorUnits(amount);

        final bookCheck = await db.query(
          'books',
          columns: ['id'],
          where: 'id = ? AND owner_scope = ?',
          whereArgs: [bookId, scope],
          limit: 1,
        );
        if (bookCheck.isEmpty) {
          throw StateError(
            'Refusing to insert expense into book $bookId outside scope "$scope".',
          );
        }

        int resolvedCategoryId = categoryId;
        final catCheck = await db.query(
          'categories',
          columns: ['id'],
          where: 'id = ? AND owner_scope = ?',
          whereArgs: [categoryId, scope],
          limit: 1,
        );
        if (catCheck.isEmpty) {
          final anyScopeCat = await db.query(
            'categories',
            columns: ['id'],
            where: 'id = ?',
            whereArgs: [categoryId],
            limit: 1,
          );
          if (anyScopeCat.isEmpty) {
            await db.insert('categories', {
              'id': categoryId,
              'client_id': generateUuidV4(),
              'owner_scope': scope,
              'migration_status': 0,
              'is_default': 0,
              'name': categoryName,
              'icon': 'More',
              'color': '#000000',
              'created_at': nowStr,
              'updated_at': nowStr,
              'synced': 1,
            });
          } else {
            final scopedCat = await getOrCreateCategoryByName(
              categoryName,
              ownerScope: scope,
            );
            resolvedCategoryId = scopedCat['id'] as int;
          }
        }

        await db.insert('expenses', {
          'client_id': generateUuidV4(),
          'owner_scope': scope,
          'migration_status': 0,
          'description': description,
          'amount': MoneyUtils.fromMinorUnits(minor),
          'amount_minor': minor,
          'credit': credit ? 1 : 0,
          'date': date,
          'category_id': resolvedCategoryId,
          'book_id': bookId,
          'created_at': nowStr,
          'updated_at': nowStr,
          'synced': 0,
        });
        debugPrint("Expense inserted locally via compat");
      },
    );
  }

  Future<List<Map<String, dynamic>>> getAllExpenses({String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope, alias: 'e');
    final list = await db.rawQuery('''
      SELECT e.*, c.name as category_name, c.icon as category_icon, c.color as category_color
      FROM expenses e
      LEFT JOIN categories c ON e.category_id = c.id AND c.owner_scope = e.owner_scope
      WHERE ${filter.clause}
      ORDER BY e.date DESC
    ''', filter.args);
    return list.map((row) => _formatExpenseRow(row)).toList();
  }

  Future<List<Map<String, dynamic>>> getUnsyncedExpenses({String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope, alias: 'e');
    final list = await db.rawQuery('''
      SELECT e.*, c.name as category_name, c.icon as category_icon, c.color as category_color
      FROM expenses e
      LEFT JOIN categories c ON e.category_id = c.id AND c.owner_scope = e.owner_scope
      WHERE (e.synced = 0 OR e.synced = 2) AND ${filter.clause}
    ''', filter.args);
    return list.map((row) => _formatExpenseRow(row)).toList();
  }

  Future<void> markExpenseAsSynced(int id, {String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    await db.update(
      'expenses',
      {'synced': 1},
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [id, ...filter.args],
    );
  }

  Map<String, dynamic> _formatExpenseRow(Map<String, dynamic> row) {
    final Map<String, dynamic> formatted = Map<String, dynamic>.from(row);
    formatted['credit'] = row['credit'] == 1;
    formatted['synced'] = row['synced'];
    if (row['amount_minor'] is int && row['amount'] == null) {
      formatted['amount'] = MoneyUtils.fromMinorUnits(row['amount_minor'] as int);
    }
    if (row['category_id'] != null) {
      formatted['category'] = {
        'id': row['category_id'],
        'name': row['category_name'] ?? "Others",
        'icon': row['category_icon'] ?? "More",
        'color': row['category_color'] ?? "#000000",
      };
    } else {
      formatted['category'] = null;
    }
    return formatted;
  }

  // ==========================================
  // GENERAL LOCAL CRUD: BOOKS
  // ==========================================

  Future<int> insertLocalBook(
    Map<String, dynamic> book, {
    String? ownerScope,
  }) async {
    final db = await database;
    final cleanBook = Map<String, dynamic>.from(book)..remove('balance');
    final resolvedScope =
        _resolveWriteOwnerScope(ownerScope ?? cleanBook['owner_scope']?.toString());
    cleanBook['owner_scope'] = resolvedScope;
    final existingCid = cleanBook['client_id']?.toString().trim() ?? '';
    if (existingCid.isEmpty) {
      cleanBook['client_id'] = generateUuidV4();
    }
    cleanBook['migration_status'] ??= 0;

    return await db.transaction((txn) async {
      return await _insertEntityTx(txn, 'books', cleanBook, resolvedScope);
    });
  }

  Future<int> updateLocalBook(
    int localId,
    Map<String, dynamic> book, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final cleanBook = Map<String, dynamic>.from(book)
      ..remove('balance')
      ..remove('owner_scope');
    if (cleanBook.isEmpty) return 0;
    return await db.update(
      'books',
      cleanBook,
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
  }

  Future<int> deleteLocalBook(int localId, {String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    await db.delete(
      'expenses',
      where: 'book_id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
    return await db.delete(
      'books',
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
  }

  Future<Map<String, dynamic>?> getLocalBookById(
    int localId, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'books',
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<Map<String, dynamic>?> getLocalBookByServerId(
    int serverId, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'books',
      where: 'server_id = ? AND ${filter.clause}',
      whereArgs: [serverId, ...filter.args],
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<Map<String, dynamic>?> getLocalBookByClientId(
    String clientId, {
    String? ownerScope,
  }) async {
    final trimmed = clientId.trim();
    if (trimmed.isEmpty) return null;
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'books',
      where: 'client_id = ? AND ${filter.clause}',
      whereArgs: [trimmed, ...filter.args],
      limit: 1,
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<double> getBookBalance(int localBookId, {String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final result = await db.rawQuery('''
      SELECT COALESCE(
        SUM(
          CASE
            WHEN credit = 1 THEN COALESCE(amount_minor, CAST(ROUND(COALESCE(amount, 0.0) * 100) AS INTEGER))
            ELSE -COALESCE(amount_minor, CAST(ROUND(COALESCE(amount, 0.0) * 100) AS INTEGER))
          END
        ),
        0
      ) AS balance_minor
      FROM expenses
      WHERE book_id = ? AND ${filter.clause}
    ''', [localBookId, ...filter.args]);
    if (result.isNotEmpty) {
      final minor = (result.first['balance_minor'] as num?)?.toInt() ?? 0;
      return MoneyUtils.fromMinorUnits(minor);
    }
    return 0.0;
  }

  Future<double> getTotalBalance({String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope, alias: 'b');
    final result = await db.rawQuery('''
      SELECT COALESCE(
        SUM(
          CASE
            WHEN e.credit = 1 THEN COALESCE(e.amount_minor, CAST(ROUND(COALESCE(e.amount, 0.0) * 100) AS INTEGER))
            ELSE -COALESCE(e.amount_minor, CAST(ROUND(COALESCE(e.amount, 0.0) * 100) AS INTEGER))
          END
        ),
        0
      ) AS total_minor
      FROM expenses e
      JOIN books b ON e.book_id = b.id AND e.owner_scope = b.owner_scope
      WHERE b.archived = 0 AND ${filter.clause}
    ''', filter.args);
    if (result.isNotEmpty) {
      final minor = (result.first['total_minor'] as num?)?.toInt() ?? 0;
      return MoneyUtils.fromMinorUnits(minor);
    }
    return 0.0;
  }

  /// Returns entry counts and latest expense timestamps grouped by book_id
  /// strictly within the active or specified [ownerScope].
  Future<Map<int, ({int count, String? latestDate})>> getExpenseStatsForBooks({
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final rows = await db.rawQuery('''
      SELECT book_id, COUNT(*) AS entry_count, MAX(date) AS latest_date
      FROM expenses
      WHERE book_id IS NOT NULL AND ${filter.clause}
      GROUP BY book_id
    ''', filter.args);
    final Map<int, ({int count, String? latestDate})> stats = {};
    for (final row in rows) {
      final int? bookId = (row['book_id'] as num?)?.toInt();
      if (bookId == null) continue;
      final int count = (row['entry_count'] as num?)?.toInt() ?? 0;
      final String? latestDate = row['latest_date']?.toString();
      stats[bookId] = (count: count, latestDate: latestDate);
    }
    return stats;
  }

  /// Returns the total number of expense entries across all books (active and
  /// archived) within the active or specified [ownerScope].
  Future<int> getTotalExpenseCount({String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final rows = await db.rawQuery('''
      SELECT COUNT(*) AS total_count
      FROM expenses
      WHERE book_id IS NOT NULL AND ${filter.clause}
    ''', filter.args);
    if (rows.isEmpty) return 0;
    return (rows.first['total_count'] as num?)?.toInt() ?? 0;
  }

  static const String _balanceMinorExpr = '''
    COALESCE(
      SUM(
        CASE
          WHEN e.credit = 1 THEN COALESCE(e.amount_minor, CAST(ROUND(COALESCE(e.amount, 0.0) * 100) AS INTEGER))
          ELSE -COALESCE(e.amount_minor, CAST(ROUND(COALESCE(e.amount, 0.0) * 100) AS INTEGER))
        END
      ),
      0
    ) / 100.0
  ''';

  Future<List<Map<String, dynamic>>> getLocalBooks({
    required int archived,
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope, alias: 'b');
    if (archived == 1) {
      return await db.rawQuery('''
        SELECT b.*,
          $_balanceMinorExpr as balance
        FROM books b
        LEFT JOIN expenses e ON e.book_id = b.id AND e.owner_scope = b.owner_scope
        WHERE b.archived = 1
          AND ${filter.clause}
          AND NOT (
            b.server_id IS NULL
            AND (
              (b.name = '2023 Personal Expenses' AND (b.subtitle = 'JAN 2023 - DEC 2023' OR b.subtitle IS NULL OR b.subtitle = '')) OR
              (b.name = 'Freelance Q4 2022' AND (b.subtitle = 'OCT 2022 - DEC 2022' OR b.subtitle IS NULL OR b.subtitle = '')) OR
              (b.name = 'Home Renovation Fund' AND (b.subtitle = 'MAR 2021 - DEC 2021' OR b.subtitle IS NULL OR b.subtitle = ''))
            )
            AND b.id NOT IN (SELECT DISTINCT book_id FROM expenses WHERE book_id IS NOT NULL AND owner_scope = b.owner_scope)
          )
        GROUP BY b.id
        ORDER BY b.created_at DESC
      ''', filter.args);
    }
    return await db.rawQuery('''
      SELECT b.*,
        $_balanceMinorExpr as balance
      FROM books b
      LEFT JOIN expenses e ON e.book_id = b.id AND e.owner_scope = b.owner_scope
      WHERE b.archived = ? AND ${filter.clause}
      GROUP BY b.id
      ORDER BY b.created_at DESC
    ''', [archived, ...filter.args]);
  }

  Future<List<Map<String, dynamic>>> searchLocalBooks(
    String query,
    int archived, {
    String? ownerScope,
  }) async {
    final db = await database;
    final trimmed = query.trim();
    final filter = _scopeFilter(ownerScope: ownerScope, alias: 'b');
    if (archived == 1) {
      return await db.rawQuery('''
        SELECT b.*,
          $_balanceMinorExpr as balance
        FROM books b
        LEFT JOIN expenses e ON e.book_id = b.id AND e.owner_scope = b.owner_scope
        WHERE b.archived = 1
          AND ${filter.clause}
          AND (b.name LIKE ? OR b.subtitle LIKE ?)
          AND NOT (
            b.server_id IS NULL
            AND (
              (b.name = '2023 Personal Expenses' AND (b.subtitle = 'JAN 2023 - DEC 2023' OR b.subtitle IS NULL OR b.subtitle = '')) OR
              (b.name = 'Freelance Q4 2022' AND (b.subtitle = 'OCT 2022 - DEC 2022' OR b.subtitle IS NULL OR b.subtitle = '')) OR
              (b.name = 'Home Renovation Fund' AND (b.subtitle = 'MAR 2021 - DEC 2021' OR b.subtitle IS NULL OR b.subtitle = ''))
            )
            AND b.id NOT IN (SELECT DISTINCT book_id FROM expenses WHERE book_id IS NOT NULL AND owner_scope = b.owner_scope)
          )
        GROUP BY b.id
        ORDER BY b.created_at DESC
      ''', [...filter.args, '%$trimmed%', '%$trimmed%']);
    }
    return await db.rawQuery('''
      SELECT b.*,
        $_balanceMinorExpr as balance
      FROM books b
      LEFT JOIN expenses e ON e.book_id = b.id AND e.owner_scope = b.owner_scope
      WHERE b.archived = ? AND ${filter.clause} AND (b.name LIKE ? OR b.subtitle LIKE ?)
      GROUP BY b.id
      ORDER BY b.created_at DESC
    ''', [archived, ...filter.args, '%$trimmed%', '%$trimmed%']);
  }

  /// Removes preloaded/default system-generated books from the archived state.
  /// Never touches `legacy_unresolved` records.
  Future<int> removeDefaultArchivedBooks([Database? dbExecutor]) async {
    final db = dbExecutor ?? await database;
    return await db.rawDelete('''
      DELETE FROM books
      WHERE archived = 1
        AND server_id IS NULL
        AND owner_scope != '${AuthSessionService.legacyUnresolvedScope}'
        AND (
          (name = '2023 Personal Expenses' AND (subtitle = 'JAN 2023 - DEC 2023' OR subtitle IS NULL OR subtitle = '')) OR
          (name = 'Freelance Q4 2022' AND (subtitle = 'OCT 2022 - DEC 2022' OR subtitle IS NULL OR subtitle = '')) OR
          (name = 'Home Renovation Fund' AND (subtitle = 'MAR 2021 - DEC 2021' OR subtitle IS NULL OR subtitle = ''))
        )
        AND id NOT IN (SELECT DISTINCT book_id FROM expenses WHERE book_id IS NOT NULL)
    ''');
  }

  // ==========================================
  // GENERAL LOCAL CRUD: CATEGORIES
  // ==========================================

  Future<int> insertLocalCategory(
    Map<String, dynamic> category, {
    String? ownerScope,
  }) async {
    final db = await database;
    final clean = Map<String, dynamic>.from(category);
    final resolvedScope =
        _resolveWriteOwnerScope(ownerScope ?? clean['owner_scope']?.toString());
    clean['owner_scope'] = resolvedScope;
    final existingCid = clean['client_id']?.toString().trim() ?? '';
    if (existingCid.isEmpty) {
      clean['client_id'] = generateUuidV4();
    }
    clean['migration_status'] ??= 0;
    clean['is_default'] ??= 0;

    return await db.transaction((txn) async {
      return await _insertEntityTx(txn, 'categories', clean, resolvedScope);
    });
  }

  Future<int> updateLocalCategory(
    int localId,
    Map<String, dynamic> category, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final clean = Map<String, dynamic>.from(category)..remove('owner_scope');
    if (clean.isEmpty) return 0;
    return await db.update(
      'categories',
      clean,
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
  }

  Future<int> deleteLocalCategory(int localId, {String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    await db.update(
      'expenses',
      {'category_id': null},
      where: 'category_id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
    return await db.delete(
      'categories',
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
  }

  Future<Map<String, dynamic>?> getLocalCategoryById(
    int localId, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'categories',
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<Map<String, dynamic>?> getLocalCategoryByServerId(
    int serverId, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'categories',
      where: 'server_id = ? AND ${filter.clause}',
      whereArgs: [serverId, ...filter.args],
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<Map<String, dynamic>?> getLocalCategoryByClientId(
    String clientId, {
    String? ownerScope,
  }) async {
    final trimmed = clientId.trim();
    if (trimmed.isEmpty) return null;
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'categories',
      where: 'client_id = ? AND ${filter.clause}',
      whereArgs: [trimmed, ...filter.args],
      limit: 1,
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<Map<String, dynamic>?> getLocalCategoryByName(
    String name, {
    String? ownerScope,
  }) async {
    final db = await database;
    final trimmed = name.trim().toLowerCase();
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'categories',
      where: 'LOWER(name) = ? AND ${filter.clause}',
      whereArgs: [trimmed, ...filter.args],
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<List<Map<String, dynamic>>> getLocalCategories({String? ownerScope}) async {
    return await SyncEngine.runGuardedDataOperation<List<Map<String, dynamic>>>(
      operationType: 'DatabaseHelper.getLocalCategories',
      ownerScope: ownerScope,
      action: (_) async {
        final db = await database;
        final filter = _scopeFilter(ownerScope: ownerScope);
        final list = await db.query(
          'categories',
          where: filter.clause,
          whereArgs: filter.args,
          orderBy: 'name ASC',
        );
        if (list.isEmpty) {
          if (!_canAutoSeedCategories(ownerScope)) {
            return const [];
          }
          await seedDefaultCategories(
            db,
            ownerScope: _resolveWriteOwnerScope(ownerScope),
          );
          return await db.query(
            'categories',
            where: filter.clause,
            whereArgs: filter.args,
            orderBy: 'name ASC',
          );
        }
        return list;
      },
    );
  }

  Future<void> seedDefaultCategories(
    Database db, {
    String? ownerScope,
  }) async {
    await SyncEngine.runGuardedDataOperation<void>(
      operationType: 'DatabaseHelper.seedDefaultCategories',
      ownerScope: ownerScope,
      action: (_) async {
        final nowStr = DateTime.now().toIso8601String();
        final scope = _resolveWriteOwnerScope(ownerScope);
        final defaultCategories = [
          {'name': 'Food', 'icon': 'Food', 'color': '#000000'},
          {'name': 'Transportation', 'icon': 'Transportation', 'color': '#000000'},
          {'name': 'Shopping', 'icon': 'Shopping', 'color': '#000000'},
          {'name': 'Home', 'icon': 'Home', 'color': '#000000'},
          {'name': 'Utilities', 'icon': 'Utilities', 'color': '#000000'},
          {'name': 'Healthcare', 'icon': 'Healthcare', 'color': '#000000'},
          {'name': 'Travel', 'icon': 'Travel', 'color': '#000000'},
          {'name': 'Education', 'icon': 'Education', 'color': '#000000'},
          {'name': 'Savings', 'icon': 'Savings', 'color': '#000000'},
          {'name': 'Investment', 'icon': 'Investment', 'color': '#000000'},
          {'name': 'Receipt', 'icon': 'Receipt', 'color': '#000000'},
          {'name': 'Other', 'icon': 'More', 'color': '#000000'},
          {'name': 'Cash', 'icon': 'Money', 'color': '#000000'},
          {'name': 'UPI', 'icon': 'Receipt', 'color': '#000000'},
          {'name': 'Bank', 'icon': 'Investment', 'color': '#000000'},
        ];

        for (final cat in defaultCategories) {
          final catName = cat['name']!;
          await db.insert(
            'categories',
            {
              'client_id': canonicalDefaultCategoryClientId(catName),
              'owner_scope': scope,
              'migration_status': 0,
              'is_default': 1,
              'name': catName,
              'icon': cat['icon'],
              'color': cat['color'],
              'created_at': nowStr,
              'updated_at': nowStr,
              'synced': 1,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      },
    );
  }

  Future<List<Map<String, dynamic>>> searchLocalCategories(
    String query, {
    String? ownerScope,
  }) async {
    final db = await database;
    final trimmed = query.trim();
    final filter = _scopeFilter(ownerScope: ownerScope);
    return await db.query(
      'categories',
      where: 'name LIKE ? AND ${filter.clause}',
      whereArgs: ['%$trimmed%', ...filter.args],
      orderBy: 'name ASC',
    );
  }

  Future<Map<String, dynamic>> getOrCreateCategoryByName(
    String name, {
    String icon = 'Receipt',
    String? ownerScope,
  }) async {
    return await SyncEngine.runGuardedDataOperation<Map<String, dynamic>>(
      operationType: 'DatabaseHelper.getOrCreateCategoryByName',
      ownerScope: ownerScope,
      action: (_) async {
        final db = await database;
        final trimmed = name.trim();
        final scope = _resolveWriteOwnerScope(ownerScope);
        final filter = _scopeFilter(ownerScope: ownerScope);
        final list = await db.query(
          'categories',
          where: 'LOWER(name) = ? AND ${filter.clause}',
          whereArgs: [trimmed.toLowerCase(), ...filter.args],
        );
        if (list.isNotEmpty) {
          return list.first;
        }
        final nowStr = DateTime.now().toIso8601String();
        final bool isDefault =
            recognizedDefaultCategoryNamesLower.contains(trimmed.toLowerCase());
        final String cid = isDefault
            ? canonicalDefaultCategoryClientId(trimmed)
            : generateUuidV4();
        final row = {
          'client_id': cid,
          'owner_scope': scope,
          'migration_status': 0,
          'is_default': isDefault ? 1 : 0,
          'name': trimmed,
          'icon': icon,
          'color': '#000000',
          'created_at': nowStr,
          'updated_at': nowStr,
          'synced': 1,
        };
        final id = await db.insert('categories', row);
        return {'id': id, ...row};
      },
    );
  }

  // ==========================================
  // GENERAL LOCAL CRUD: EXPENSES
  // ==========================================

  Future<int> insertLocalExpense(
    Map<String, dynamic> expense, {
    String? ownerScope,
  }) async {
    final db = await database;
    final clean = Map<String, dynamic>.from(expense);
    final resolvedScope =
        _resolveWriteOwnerScope(ownerScope ?? clean['owner_scope']?.toString());
    clean['owner_scope'] = resolvedScope;
    final existingCid = clean['client_id']?.toString().trim() ?? '';
    if (existingCid.isEmpty) {
      clean['client_id'] = generateUuidV4();
    }
    clean['migration_status'] ??= 0;

    final int? bookId = (clean['book_id'] as num?)?.toInt();
    if (bookId != null) {
      final parentBook = await db.query(
        'books',
        columns: ['id'],
        where: 'id = ? AND owner_scope = ?',
        whereArgs: [bookId, resolvedScope],
        limit: 1,
      );
      if (parentBook.isEmpty) {
        throw StateError(
          'Refusing to insert expense for book $bookId outside owner_scope "$resolvedScope".',
        );
      }
    }

    final int? categoryId = (clean['category_id'] as num?)?.toInt();
    if (categoryId != null) {
      final parentCat = await db.query(
        'categories',
        columns: ['id'],
        where: 'id = ? AND owner_scope = ?',
        whereArgs: [categoryId, resolvedScope],
        limit: 1,
      );
      if (parentCat.isEmpty) {
        throw StateError(
          'Refusing to insert expense referencing category $categoryId outside owner_scope "$resolvedScope".',
        );
      }
    }

    if (clean['amount_minor'] == null) {
      final minor = MoneyUtils.toMinorUnits(clean['amount']);
      clean['amount_minor'] = minor;
      if (clean['amount'] != null) {
        clean['amount'] = MoneyUtils.fromMinorUnits(minor);
      }
    } else if (clean['amount'] == null) {
      clean['amount'] = MoneyUtils.fromMinorUnits(clean['amount_minor'] as int);
    }

    return await db.transaction((txn) async {
      return await _insertEntityTx(txn, 'expenses', clean, resolvedScope);
    });
  }

  Future<int> updateLocalExpense(
    int localId,
    Map<String, dynamic> expense, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final clean = Map<String, dynamic>.from(expense)..remove('owner_scope');
    if (clean.isEmpty) return 0;

    if (clean.containsKey('book_id')) {
      final int? bookId = (clean['book_id'] as num?)?.toInt();
      if (bookId == null) {
        throw StateError(
          'Refusing to update expense with null or invalid book_id.',
        );
      }
      final parentBook = await db.query(
        'books',
        columns: ['id'],
        where: 'id = ? AND ${filter.clause}',
        whereArgs: [bookId, ...filter.args],
        limit: 1,
      );
      if (parentBook.isEmpty) {
        throw StateError(
          'Refusing to update expense to reference book $bookId outside active owner_scope.',
        );
      }
    }

    final int? categoryId = (clean['category_id'] as num?)?.toInt();
    if (categoryId != null) {
      final parentCat = await db.query(
        'categories',
        columns: ['id'],
        where: 'id = ? AND ${filter.clause}',
        whereArgs: [categoryId, ...filter.args],
        limit: 1,
      );
      if (parentCat.isEmpty) {
        throw StateError(
          'Refusing to update expense to reference category $categoryId outside active owner_scope.',
        );
      }
    }

    if (clean.containsKey('amount') && !clean.containsKey('amount_minor')) {
      final minor = MoneyUtils.toMinorUnits(clean['amount']);
      clean['amount_minor'] = minor;
      if (clean['amount'] != null) {
        clean['amount'] = MoneyUtils.fromMinorUnits(minor);
      }
    }
    return await db.update(
      'expenses',
      clean,
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
  }

  Future<int> deleteLocalExpense(int localId, {String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    return await db.delete(
      'expenses',
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
  }

  Future<Map<String, dynamic>?> getLocalExpenseById(
    int localId, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope, alias: 'e');
    final list = await db.rawQuery('''
      SELECT e.*, c.name as category_name, c.icon as category_icon, c.color as category_color
      FROM expenses e
      LEFT JOIN categories c ON e.category_id = c.id AND c.owner_scope = e.owner_scope
      WHERE e.id = ? AND ${filter.clause}
    ''', [localId, ...filter.args]);
    return list.isNotEmpty ? _formatExpenseRow(list.first) : null;
  }

  Future<Map<String, dynamic>?> getLocalExpenseByServerId(
    int serverId, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'expenses',
      where: 'server_id = ? AND ${filter.clause}',
      whereArgs: [serverId, ...filter.args],
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<Map<String, dynamic>?> getLocalExpenseByClientId(
    String clientId, {
    String? ownerScope,
  }) async {
    final trimmed = clientId.trim();
    if (trimmed.isEmpty) return null;
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'expenses',
      where: 'client_id = ? AND ${filter.clause}',
      whereArgs: [trimmed, ...filter.args],
      limit: 1,
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<List<Map<String, dynamic>>> getLocalExpensesByBook(
    int localBookId, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope, alias: 'e');
    final list = await db.rawQuery('''
      SELECT e.*, c.name as category_name, c.icon as category_icon, c.color as category_color
      FROM expenses e
      LEFT JOIN categories c ON e.category_id = c.id AND c.owner_scope = e.owner_scope
      WHERE e.book_id = ? AND ${filter.clause}
      ORDER BY e.date DESC
    ''', [localBookId, ...filter.args]);
    return list.map((row) => _formatExpenseRow(row)).toList();
  }

  Future<List<Map<String, dynamic>>> searchLocalExpenses(
    int localBookId,
    String query, {
    String? ownerScope,
  }) async {
    final db = await database;
    final trimmed = query.trim();
    final filter = _scopeFilter(ownerScope: ownerScope, alias: 'e');
    final list = await db.rawQuery('''
      SELECT e.*, c.name as category_name, c.icon as category_icon, c.color as category_color
      FROM expenses e
      LEFT JOIN categories c ON e.category_id = c.id AND c.owner_scope = e.owner_scope
      WHERE e.book_id = ? AND ${filter.clause} AND (e.description LIKE ? OR c.name LIKE ?)
      ORDER BY e.date DESC
    ''', [localBookId, ...filter.args, '%$trimmed%', '%$trimmed%']);
    return list.map((row) => _formatExpenseRow(row)).toList();
  }

  // ==========================================
  // GENERAL LOCAL CRUD: INVESTMENTS
  // ==========================================

  Future<int> insertLocalInvestment(
    Map<String, dynamic> investment, {
    String? ownerScope,
  }) async {
    final db = await database;
    final clean = Map<String, dynamic>.from(investment);
    final resolvedScope =
        _resolveWriteOwnerScope(ownerScope ?? clean['owner_scope']?.toString());
    clean['owner_scope'] = resolvedScope;
    final existingCid = clean['client_id']?.toString().trim() ?? '';
    if (existingCid.isEmpty) {
      clean['client_id'] = generateUuidV4();
    }
    clean['migration_status'] ??= 0;

    if (clean['amount_minor'] == null) {
      final minor = MoneyUtils.toMinorUnits(clean['amount']);
      clean['amount_minor'] = minor;
      if (clean['amount'] != null) {
        clean['amount'] = MoneyUtils.fromMinorUnits(minor);
      }
    } else if (clean['amount'] == null) {
      clean['amount'] = MoneyUtils.fromMinorUnits(clean['amount_minor'] as int);
    }

    return await db.transaction((txn) async {
      return await _insertEntityTx(txn, 'investments', clean, resolvedScope);
    });
  }

  Future<int> updateLocalInvestment(
    int localId,
    Map<String, dynamic> investment, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final clean = Map<String, dynamic>.from(investment)..remove('owner_scope');
    if (clean.isEmpty) return 0;
    if (clean.containsKey('amount') && !clean.containsKey('amount_minor')) {
      final minor = MoneyUtils.toMinorUnits(clean['amount']);
      clean['amount_minor'] = minor;
      if (clean['amount'] != null) {
        clean['amount'] = MoneyUtils.fromMinorUnits(minor);
      }
    }
    return await db.update(
      'investments',
      clean,
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
  }

  Future<int> deleteLocalInvestment(int localId, {String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    return await db.delete(
      'investments',
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
  }

  Future<Map<String, dynamic>?> getLocalInvestmentById(
    int localId, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'investments',
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [localId, ...filter.args],
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<Map<String, dynamic>?> getLocalInvestmentByServerId(
    int serverId, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'investments',
      where: 'server_id = ? AND ${filter.clause}',
      whereArgs: [serverId, ...filter.args],
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<Map<String, dynamic>?> getLocalInvestmentByClientId(
    String clientId, {
    String? ownerScope,
  }) async {
    final trimmed = clientId.trim();
    if (trimmed.isEmpty) return null;
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final list = await db.query(
      'investments',
      where: 'client_id = ? AND ${filter.clause}',
      whereArgs: [trimmed, ...filter.args],
      limit: 1,
    );
    return list.isNotEmpty ? list.first : null;
  }

  Future<List<Map<String, dynamic>>> getLocalInvestments({String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    return await db.query(
      'investments',
      where: filter.clause,
      whereArgs: filter.args,
      orderBy: 'created_at DESC',
    );
  }

  Future<List<Map<String, dynamic>>> searchLocalInvestments(
    String query, {
    String? ownerScope,
  }) async {
    final db = await database;
    final trimmed = query.trim();
    final filter = _scopeFilter(ownerScope: ownerScope);
    return await db.query(
      'investments',
      where: 'description LIKE ? AND ${filter.clause}',
      whereArgs: ['%$trimmed%', ...filter.args],
      orderBy: 'created_at DESC',
    );
  }

  // ==========================================
  // SYNCHRONIZATION HELPERS
  // ==========================================

  Future<List<Map<String, dynamic>>> getUnsyncedRecords(
    String tableName, {
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    return await db.query(
      tableName,
      where: '(synced = 0 OR synced = 2) AND ${filter.clause}',
      whereArgs: filter.args,
    );
  }

  Future<void> updateSyncStatus(
    String tableName,
    int localId,
    int serverId, {
    String? updatedAt,
    String? ownerScope,
  }) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    final Map<String, dynamic> updateData = {
      'server_id': serverId,
      'synced': 1,
      'migration_status': 0,
    };
    if (updatedAt != null) {
      updateData['updated_at'] = updatedAt;
    }
    await db.transaction((txn) async {
      final targetRows = await txn.query(
        tableName,
        columns: ['id', 'owner_scope'],
        where: 'id = ? AND ${filter.clause}',
        whereArgs: [localId, ...filter.args],
        limit: 1,
      );
      if (targetRows.isEmpty) return;

      final rowScope = targetRows.first['owner_scope']?.toString() ?? '';
      final conflictRows = await txn.query(
        tableName,
        columns: ['id', 'owner_scope'],
        where: 'server_id = ? AND owner_scope != ?',
        whereArgs: [serverId, rowScope],
        limit: 1,
      );
      if (conflictRows.isNotEmpty) {
        throw ServerIdScopeConflictException(
          tableName: tableName,
          serverId: serverId,
          existingOwnerScope:
              conflictRows.first['owner_scope']?.toString() ?? '',
          attemptedOwnerScope: rowScope,
        );
      }

      await txn.update(
        tableName,
        updateData,
        where: 'id = ? AND ${filter.clause}',
        whereArgs: [localId, ...filter.args],
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
    });
  }

  // ==========================================
  // PENDING SYNC QUEUE OPERATIONS
  // ==========================================

  Future<void> logPendingDelete(
    String tableName,
    int serverId, {
    String? ownerScope,
    String? clientId,
  }) async {
    final resolvedScope = _resolveWriteOwnerScope(ownerScope);
    if (resolvedScope == AuthSessionService.guestOwnerScope) {
      throw StateError(
        'Refusing to enqueue pending cloud delete for "guest" scope.',
      );
    }
    if (!allowUninitializedWritesForTesting &&
        resolvedScope == AuthSessionService.legacyUnresolvedScope) {
      throw StateError(
        'Refusing to enqueue pending cloud delete for "legacy_unresolved" scope.',
      );
    }
    final db = await database;
    await db.insert('pending_sync', {
      'table_name': tableName,
      'server_id': serverId,
      'client_id': clientId,
      'owner_scope': resolvedScope,
      'action': 'DELETE',
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> getPendingDeletes({String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    return await db.query(
      'pending_sync',
      where: "action = ? AND ${filter.clause}",
      whereArgs: ['DELETE', ...filter.args],
    );
  }

  Future<void> removePendingSync(int id, {String? ownerScope}) async {
    final db = await database;
    final filter = _scopeFilter(ownerScope: ownerScope);
    await db.delete(
      'pending_sync',
      where: 'id = ? AND ${filter.clause}',
      whereArgs: [id, ...filter.args],
    );
  }

  // ==========================================
  // SESSION & USER DATA PURGE
  // ==========================================

  /// Purges all local rows belonging to a specific [ownerScope].
  ///
  /// Rejects empty scopes, `'unscoped'` outside tests, and `'legacy_unresolved'`
  /// (which may only be discarded explicitly via [discardLegacyUnresolvedRecords]).
  Future<void> clearScopeData(String ownerScope) async {
    await SyncEngine.runGuardedDataOperation<void>(
      operationType: 'DatabaseHelper.clearScopeData',
      ownerScope: ownerScope,
      action: (_) async {
        final trimmed = ownerScope.trim();
        if (trimmed.isEmpty) {
          throw ArgumentError.value(ownerScope, 'ownerScope', 'Cannot be empty.');
        }
        if (trimmed == AuthSessionService.legacyUnresolvedScope) {
          throw StateError(
            'Refusing to purge "legacy_unresolved" via clearScopeData. Use discardLegacyUnresolvedRecords().',
          );
        }
        if (!allowUninitializedWritesForTesting &&
            trimmed == AuthSessionService.unscopedDefaultScope) {
          throw StateError(
            'Refusing to purge "unscoped" via clearScopeData in production.',
          );
        }
        final db = await database;
        await db.transaction((txn) async {
          await txn.delete('expenses', where: 'owner_scope = ?', whereArgs: [trimmed]);
          await txn.delete('books', where: 'owner_scope = ?', whereArgs: [trimmed]);
          await txn.delete('categories', where: 'owner_scope = ?', whereArgs: [trimmed]);
          await txn.delete('investments', where: 'owner_scope = ?', whereArgs: [trimmed]);
          await txn.delete('pending_sync', where: 'owner_scope = ?', whereArgs: [trimmed]);
        });
      },
    );
  }

  /// Purges all non-legacy data across tables while preserving `legacy_unresolved`
  /// rows so unverified legacy user data is never silently discarded.
  Future<void> clearNonLegacyData() async {
    await SyncEngine.runGuardedDataOperation<void>(
      operationType: 'DatabaseHelper.clearNonLegacyData',
      action: (_) async {
        final db = await database;
        const legacy = AuthSessionService.legacyUnresolvedScope;
        await db.transaction((txn) async {
          await txn.delete('expenses', where: 'owner_scope != ?', whereArgs: [legacy]);
          await txn.delete('books', where: 'owner_scope != ?', whereArgs: [legacy]);
          await txn.delete('categories', where: 'owner_scope != ?', whereArgs: [legacy]);
          await txn.delete('investments', where: 'owner_scope != ?', whereArgs: [legacy]);
          await txn.delete('pending_sync', where: 'owner_scope != ?', whereArgs: [legacy]);
        });
      },
    );
  }

  /// Purges all local transaction and ledger tables to ensure user data isolation.
  Future<void> clearAllData() async {
    await SyncEngine.runGuardedDataOperation<void>(
      operationType: 'DatabaseHelper.clearAllData',
      action: (_) async {
        final db = await database;
        await db.delete('expenses');
        await db.delete('books');
        await db.delete('categories');
        await db.delete('investments');
        await db.delete('pending_sync');
      },
    );
  }
}
