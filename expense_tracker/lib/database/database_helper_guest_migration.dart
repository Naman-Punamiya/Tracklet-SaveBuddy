part of 'database_helper.dart';

class GuestMigrationPreparedAttempt {
  final MigrationManifest manifest;
  final List<Map<String, dynamic>> categories;
  final List<Map<String, dynamic>> books;
  final List<Map<String, dynamic>> expenses;
  final List<Map<String, dynamic>> investments;
  final Map<MigrationEntityKey, Map<String, dynamic>> snapshotByKey;

  const GuestMigrationPreparedAttempt({
    required this.manifest,
    required this.categories,
    required this.books,
    required this.expenses,
    required this.investments,
    required this.snapshotByKey,
  });
}

class GuestComponentCategorySpec {
  final int localId;
  final String clientId;
  final int serverId;
  final bool isCanonicalDefault;
  final bool isLinkedExisting;
  final String normalizedName;

  const GuestComponentCategorySpec({
    required this.localId,
    required this.clientId,
    required this.serverId,
    required this.isCanonicalDefault,
    required this.isLinkedExisting,
    required this.normalizedName,
  });
}

class GuestComponentBookSpec {
  final int localId;
  final String clientId;
  final int serverId;

  const GuestComponentBookSpec({
    required this.localId,
    required this.clientId,
    required this.serverId,
  });
}

class GuestComponentExpenseSpec {
  final int localId;
  final String clientId;
  final int serverId;
  final int guestBookId;
  final int? guestCategoryId;

  const GuestComponentExpenseSpec({
    required this.localId,
    required this.clientId,
    required this.serverId,
    required this.guestBookId,
    required this.guestCategoryId,
  });
}

class GuestComponentInvestmentSpec {
  final int localId;
  final String clientId;
  final int serverId;

  const GuestComponentInvestmentSpec({
    required this.localId,
    required this.clientId,
    required this.serverId,
  });
}

class GuestTransitionComponent {
  final String componentId;
  final List<GuestComponentCategorySpec> canonicalDefaults;
  final List<GuestComponentCategorySpec> customCategories;
  final List<GuestComponentBookSpec> books;
  final List<GuestComponentExpenseSpec> expenses;
  final List<GuestComponentInvestmentSpec> investments;

  const GuestTransitionComponent({
    required this.componentId,
    this.canonicalDefaults = const [],
    this.customCategories = const [],
    this.books = const [],
    this.expenses = const [],
    this.investments = const [],
  });
}

extension GuestMigrationDatabaseExtension on DatabaseHelper {
  Future<String?> _getAppMetaTx(Transaction txn, String key) async {
    final rows =
        await txn.query('app_meta', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value']?.toString();
  }

  Future<void> _setAppMetaTx(
    Transaction txn,
    String key,
    String? value,
  ) async {
    if (value == null) {
      await txn.delete('app_meta', where: 'key = ?', whereArgs: [key]);
    } else {
      await txn.insert(
        'app_meta',
        {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Future<MigrationCheckpoint> getMigrationCheckpointTx(Transaction txn) async {
    final stateRaw = await _getAppMetaTx(txn, DatabaseHelper.metaMigrationState);
    final outcomeRaw =
        await _getAppMetaTx(txn, DatabaseHelper.metaMigrationOutcome);
    final uidRaw =
        await _getAppMetaTx(txn, DatabaseHelper.metaMigrationTargetUserId);
    final emailRaw =
        await _getAppMetaTx(txn, DatabaseHelper.metaMigrationTargetEmail);
    final hadCommittedRaw =
        await _getAppMetaTx(txn, DatabaseHelper.metaMigrationHadCommitted);
    final manifestRaw =
        await _getAppMetaTx(txn, DatabaseHelper.metaMigrationManifest);
    final updatedAtRaw =
        await _getAppMetaTx(txn, DatabaseHelper.metaMigrationUpdatedAt);

    MigrationManifest? parsedManifest;
    if (manifestRaw != null && manifestRaw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(manifestRaw);
        if (decoded is Map) {
          parsedManifest =
              MigrationManifest.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }

    return MigrationCheckpoint(
      state: MigrationStateValue.fromWire(stateRaw),
      outcome: MigrationOutcomeValue.fromWire(outcomeRaw),
      targetUserId: uidRaw != null ? int.tryParse(uidRaw) : null,
      targetEmail: emailRaw,
      hadCommittedRecords: hadCommittedRaw == '1',
      manifest: parsedManifest,
      updatedAt: updatedAtRaw,
    );
  }

  Future<MigrationCheckpoint> getMigrationCheckpoint() async {
    final db = await database;
    return await db.transaction((txn) => getMigrationCheckpointTx(txn));
  }

  Future<void> _saveCheckpointAndManifestTx(
    Transaction txn, {
    required MigrationStateValue state,
    required MigrationOutcomeValue outcome,
    required int? targetUserId,
    required String? targetEmail,
    required bool hadCommittedRecords,
    required MigrationManifest? manifest,
  }) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    await _setAppMetaTx(txn, DatabaseHelper.metaMigrationState, state.wireName);
    await _setAppMetaTx(
      txn,
      DatabaseHelper.metaMigrationOutcome,
      outcome.wireName,
    );
    await _setAppMetaTx(
      txn,
      DatabaseHelper.metaMigrationTargetUserId,
      targetUserId?.toString(),
    );
    await _setAppMetaTx(txn, DatabaseHelper.metaMigrationTargetEmail, targetEmail);
    await _setAppMetaTx(
      txn,
      DatabaseHelper.metaMigrationHadCommitted,
      hadCommittedRecords ? '1' : '0',
    );
    await _setAppMetaTx(
      txn,
      DatabaseHelper.metaMigrationManifest,
      manifest != null ? jsonEncode(manifest.toJson()) : null,
    );
    await _setAppMetaTx(txn, DatabaseHelper.metaMigrationUpdatedAt, nowIso);
  }

  /// Computes aggregate guest counts and integer minor-unit totals strictly
  /// under `owner_scope = 'guest'`.
  Future<GuestMigrationSummary> getGuestMigrationSummary() async {
    final db = await database;
    const scope = AuthSessionService.guestOwnerScope;

    final rows = await db.rawQuery('''
      SELECT
        (SELECT COUNT(*) FROM books WHERE owner_scope = ?) AS books_cnt,
        (SELECT COUNT(*) FROM categories WHERE owner_scope = ?) AS cats_cnt,
        (SELECT COUNT(*) FROM categories WHERE owner_scope = ? AND is_default = 0) AS custom_cats_cnt,
        (SELECT COUNT(*) FROM expenses WHERE owner_scope = ?) AS exps_cnt,
        (SELECT COUNT(*) FROM investments WHERE owner_scope = ?) AS invs_cnt,
        (SELECT COALESCE(SUM(CASE WHEN credit = 1 THEN COALESCE(amount_minor, CAST(ROUND(COALESCE(amount, 0.0) * 100) AS INTEGER)) ELSE 0 END), 0) FROM expenses WHERE owner_scope = ?) AS inc_minor,
        (SELECT COALESCE(SUM(CASE WHEN credit != 1 OR credit IS NULL THEN COALESCE(amount_minor, CAST(ROUND(COALESCE(amount, 0.0) * 100) AS INTEGER)) ELSE 0 END), 0) FROM expenses WHERE owner_scope = ?) AS exp_minor,
        (SELECT COALESCE(SUM(COALESCE(amount_minor, CAST(ROUND(COALESCE(amount, 0.0) * 100) AS INTEGER))), 0) FROM investments WHERE owner_scope = ?) AS inv_minor
    ''', [scope, scope, scope, scope, scope, scope, scope, scope]);

    final row = rows.first;
    final int totalIncomeMinor = (row['inc_minor'] as num?)?.toInt() ?? 0;
    final int totalExpensesMinor = (row['exp_minor'] as num?)?.toInt() ?? 0;

    return GuestMigrationSummary(
      booksCount: (row['books_cnt'] as num?)?.toInt() ?? 0,
      categoriesCount: (row['cats_cnt'] as num?)?.toInt() ?? 0,
      customCategoriesCount: (row['custom_cats_cnt'] as num?)?.toInt() ?? 0,
      expensesCount: (row['exps_cnt'] as num?)?.toInt() ?? 0,
      investmentsCount: (row['invs_cnt'] as num?)?.toInt() ?? 0,
      totalIncomeMinor: totalIncomeMinor,
      totalExpensesMinor: totalExpensesMinor,
      netBalanceMinor: totalIncomeMinor - totalExpensesMinor,
      totalInvestmentsMinor: (row['inv_minor'] as num?)?.toInt() ?? 0,
    );
  }

  /// Loads detailed guest rows ONLY when user explicitly opens Migration Review.
  Future<GuestMigrationPreview> getGuestMigrationPreview() async {
    final db = await database;
    const scope = AuthSessionService.guestOwnerScope;
    final summary = await getGuestMigrationSummary();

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

    return GuestMigrationPreview(
      summary: summary,
      books: books,
      categories: categories,
      expenses: expenses,
      investments: investments,
    );
  }

  /// Validates both SQLite FK constraints and owner-scope relational consistency
  /// on the exact active [txn] connection immediately before commit.
  Future<void> assertTransactionRelationalAndScopeIntegrity(
    Transaction txn, {
    required String contextLabel,
  }) async {
    final fkViolations = await txn.rawQuery('PRAGMA foreign_key_check');
    if (fkViolations.isNotEmpty) {
      throw GuestMigrationIntegrityException(
        relation: 'foreign_key_check',
        message: 'PRAGMA foreign_key_check failed ($contextLabel): $fkViolations',
        violations: fkViolations.map((e) => Map<String, dynamic>.from(e)).toList(),
      );
    }

    final bookViolations = await txn.rawQuery('''
      SELECT e.id AS expense_id,
             e.owner_scope AS expense_scope,
             e.book_id AS fk_id,
             b.id AS parent_id,
             b.owner_scope AS parent_scope
      FROM expenses e
      LEFT JOIN books b ON b.id = e.book_id
      WHERE e.book_id IS NOT NULL
        AND (
          b.id IS NULL
          OR e.owner_scope != b.owner_scope
        )
    ''');
    if (bookViolations.isNotEmpty) {
      throw GuestMigrationIntegrityException(
        relation: 'expenses.book_id',
        message:
            'Owner-scope mismatch on expenses -> books ($contextLabel): $bookViolations',
        violations: bookViolations.map((e) => Map<String, dynamic>.from(e)).toList(),
      );
    }

    final categoryViolations = await txn.rawQuery('''
      SELECT e.id AS expense_id,
             e.owner_scope AS expense_scope,
             e.category_id AS fk_id,
             c.id AS parent_id,
             c.owner_scope AS parent_scope
      FROM expenses e
      LEFT JOIN categories c ON c.id = e.category_id
      WHERE e.category_id IS NOT NULL
        AND (
          c.id IS NULL
          OR e.owner_scope != c.owner_scope
        )
    ''');
    if (categoryViolations.isNotEmpty) {
      throw GuestMigrationIntegrityException(
        relation: 'expenses.category_id',
        message:
            'Owner-scope mismatch on expenses -> categories ($contextLabel): $categoryViolations',
        violations:
            categoryViolations.map((e) => Map<String, dynamic>.from(e)).toList(),
      );
    }
  }

  /// Ensures all `'guest'` rows have valid `client_id`s, validates FKs,
  /// invalidates any old `lastResponse`, and persists the `in_flight_http`
  /// checkpoint + manifest before issuing `POST /api/sync/migrate`.
  Future<GuestMigrationPreparedAttempt> prepareGuestMigrationAttempt({
    required int userId,
    required String email,
  }) async {
    final db = await database;
    const guest = AuthSessionService.guestOwnerScope;
    final normalizedEmail = email.trim().toLowerCase();

    return await db.transaction((txn) async {
      final cp = await getMigrationCheckpointTx(txn);
      if (cp.isCrossAccountConflictFor(userId)) {
        throw StateError(
          'Pending migration belongs to account ${cp.targetEmail ?? cp.targetUserId} and cannot be overwritten silently by user $userId.',
        );
      }

      if (DatabaseHelper.debugMigrationTransactionHook != null) {
        await DatabaseHelper.debugMigrationTransactionHook!(txn, 'before_prepare_writes');
      }

      // 1. Backfill missing client_ids cleanly inside 'guest'
      final rawCats = await txn.query(
        'categories',
        where: 'owner_scope = ?',
        whereArgs: [guest],
        orderBy: 'id ASC',
      );
      for (final c in rawCats) {
        final cid = (c['client_id']?.toString() ?? '').trim();
        if (cid.isEmpty) {
          final name = (c['name']?.toString() ?? '').trim().toLowerCase();
          final isDef = (c['is_default'] as num?)?.toInt() == 1;
          final newCid =
              (isDef && DatabaseHelper.recognizedDefaultCategoryNamesLower.contains(name))
                  ? DatabaseHelper.canonicalDefaultCategoryClientId(name)
                  : DatabaseHelper.generateUuidV4();
          await txn.update(
            'categories',
            {'client_id': newCid},
            where: 'id = ? AND owner_scope = ?',
            whereArgs: [c['id'], guest],
            conflictAlgorithm: ConflictAlgorithm.abort,
          );
        }
      }

      for (final table in const ['books', 'expenses', 'investments']) {
        final rows = await txn.query(
          table,
          where: 'owner_scope = ?',
          whereArgs: [guest],
          orderBy: 'id ASC',
        );
        for (final r in rows) {
          final cid = (r['client_id']?.toString() ?? '').trim();
          if (cid.isEmpty) {
            await txn.update(
              table,
              {'client_id': DatabaseHelper.generateUuidV4()},
              where: 'id = ? AND owner_scope = ?',
              whereArgs: [r['id'], guest],
              conflictAlgorithm: ConflictAlgorithm.abort,
            );
          }
        }
      }

      final cats = await txn.query(
        'categories',
        where: 'owner_scope = ?',
        whereArgs: [guest],
        orderBy: 'is_default DESC, id ASC',
      );
      final books = await txn.query(
        'books',
        where: 'owner_scope = ?',
        whereArgs: [guest],
        orderBy: 'id ASC',
      );
      final expenses = await txn.query(
        'expenses',
        where: 'owner_scope = ?',
        whereArgs: [guest],
        orderBy: 'id ASC',
      );
      final investments = await txn.query(
        'investments',
        where: 'owner_scope = ?',
        whereArgs: [guest],
        orderBy: 'id ASC',
      );

      final bool hasAnyUserData =
          books.isNotEmpty ||
          cats.any((c) => (c['is_default'] as num?)?.toInt() != 1) ||
          expenses.isNotEmpty ||
          investments.isNotEmpty;
      if (!hasAnyUserData) {
        final emptyManifest = MigrationManifest(
          targetUserId: userId,
          targetEmail: normalizedEmail,
          attemptSeq: cp.manifest?.attemptSeq ?? 0,
        );
        return GuestMigrationPreparedAttempt(
          manifest: emptyManifest,
          categories: const [],
          books: const [],
          expenses: const [],
          investments: const [],
          snapshotByKey: const {},
        );
      }

      await assertTransactionRelationalAndScopeIntegrity(
        txn,
        contextLabel: 'prepareGuestMigrationAttempt',
      );

      // Determine only categories actually needed or custom (plus defaults referenced by expenses)
      final usedCategoryIds = <int>{};
      for (final e in expenses) {
        final cid = (e['category_id'] as num?)?.toInt();
        if (cid != null) usedCategoryIds.add(cid);
      }
      final catsToMigrate = cats.where((c) {
        final id = (c['id'] as num).toInt();
        final isDef = (c['is_default'] as num?)?.toInt() == 1;
        return !isDef || usedCategoryIds.contains(id);
      }).toList();

      final existingManifest = (cp.manifest != null && cp.manifest!.targetUserId == userId)
          ? cp.manifest!
          : MigrationManifest(targetUserId: userId, targetEmail: normalizedEmail);

      existingManifest.attemptSeq += 1;
      existingManifest.lastResponse = null; // Clear old response envelope cleanly

      final snapshotByKey = <MigrationEntityKey, Map<String, dynamic>>{};

      void registerRow(MigrationEntityType type, Map<String, dynamic> row) {
        final cid = (row['client_id']?.toString() ?? '').trim();
        final localId = (row['id'] as num).toInt();
        final key = MigrationEntityKey(type, cid);
        snapshotByKey[key] = Map<String, dynamic>.from(row);

        final prior = existingManifest.entries[key];
        final bool isDefCat = type == MigrationEntityType.category &&
            (row['is_default'] as num?)?.toInt() == 1;
        final String? nameStr = row['name']?.toString().trim();
        final bool isCanonical = isDefCat &&
            nameStr != null &&
            DatabaseHelper.recognizedDefaultCategoryNamesLower
                .contains(nameStr.toLowerCase()) &&
            cid == DatabaseHelper.canonicalDefaultCategoryClientId(nameStr.toLowerCase());

        existingManifest.entries[key] = MigrationManifestEntry(
          entityType: type,
          localId: localId,
          originalClientId: prior?.originalClientId ?? cid,
          currentClientId: cid,
          identityOrigin: prior?.identityOrigin ?? IdentityOrigin.originalGuest,
          submissionState: SubmissionState.sentInFlight,
          resolvedServerId: prior?.resolvedServerId,
          replacesClientId: prior?.replacesClientId,
          expectedName: nameStr,
          isCanonicalDefault: isCanonical,
        );
      }

      for (final c in catsToMigrate) {
        registerRow(MigrationEntityType.category, c);
      }
      for (final b in books) {
        registerRow(MigrationEntityType.book, b);
      }
      for (final e in expenses) {
        registerRow(MigrationEntityType.expense, e);
      }
      for (final inv in investments) {
        registerRow(MigrationEntityType.investment, inv);
      }

      await _saveCheckpointAndManifestTx(
        txn,
        state: MigrationStateValue.inFlightHttp,
        outcome: MigrationOutcomeValue.none,
        targetUserId: userId,
        targetEmail: normalizedEmail,
        hadCommittedRecords: cp.hadCommittedRecords,
        manifest: existingManifest,
      );

      if (DatabaseHelper.debugMigrationTransactionHook != null) {
        await DatabaseHelper.debugMigrationTransactionHook!(txn, 'before_prepare_commit');
      }

      return GuestMigrationPreparedAttempt(
        manifest: existingManifest,
        categories: catsToMigrate,
        books: books,
        expenses: expenses,
        investments: investments,
        snapshotByKey: snapshotByKey,
      );
    });
  }

  /// Validates all 5 invariants for reusing a target canonical default category
  /// (`AND`, never single-property `OR`), and checks cross-scope server_id collisions.
  Future<int> _resolveOrCreateTargetCanonicalDefaultTx(
    Transaction txn, {
    required GuestComponentCategorySpec spec,
    required Map<String, dynamic> guestCatRow,
    required String targetScope,
    required Set<int> migratingExpenseIdsUsingCat,
  }) async {
    const guest = AuthSessionService.guestOwnerScope;
    final nowStr = DateTime.now().toIso8601String();
    final expectedClientId =
        DatabaseHelper.canonicalDefaultCategoryClientId(spec.normalizedName);
    if (spec.clientId != expectedClientId ||
        !DatabaseHelper.recognizedDefaultCategoryNamesLower
            .contains(spec.normalizedName)) {
      throw GuestMigrationLocalConflictException(
        entityType: MigrationEntityType.category,
        clientId: spec.clientId,
        serverId: spec.serverId,
        message: 'Category "${guestCatRow['name']}" is not a valid canonical default category.',
      );
    }

    // 1. Check global server_id scope safety across other scopes
    final crossScope = await txn.query(
      'categories',
      columns: ['id', 'owner_scope'],
      where: 'server_id = ? AND owner_scope != ? AND owner_scope != ?',
      whereArgs: [spec.serverId, guest, targetScope],
      limit: 1,
    );
    if (crossScope.isNotEmpty) {
      throw ServerIdScopeConflictException(
        tableName: 'categories',
        serverId: spec.serverId,
        existingOwnerScope: crossScope.first['owner_scope']?.toString() ?? '',
        attemptedOwnerScope: targetScope,
      );
    }

    // 2. Count remaining 'guest' expenses OUTSIDE this component still depending on spec.localId
    final nonMovingRows = migratingExpenseIdsUsingCat.isEmpty
        ? await txn.rawQuery(
            'SELECT COUNT(*) AS cnt FROM expenses WHERE owner_scope = ? AND category_id = ?',
            [guest, spec.localId],
          )
        : await txn.rawQuery('''
            SELECT COUNT(*) AS cnt
            FROM expenses
            WHERE owner_scope = ?
              AND category_id = ?
              AND id NOT IN (${List.filled(migratingExpenseIdsUsingCat.length, '?').join(', ')})
          ''', [guest, spec.localId, ...migratingExpenseIdsUsingCat]);
    final bool hasGuestFallbackNeed =
        ((nonMovingRows.first['cnt'] as num?)?.toInt() ?? 0) > 0;

    // 3. Look up targetScope rows by canonical client_id and returned server_id
    final byClientList = await txn.query(
      'categories',
      where: 'owner_scope = ? AND client_id = ?',
      whereArgs: [targetScope, expectedClientId],
      limit: 2,
    );
    final byServerList = await txn.query(
      'categories',
      where: 'owner_scope = ? AND server_id = ?',
      whereArgs: [targetScope, spec.serverId],
      limit: 2,
    );

    if (byClientList.isNotEmpty &&
        byServerList.isNotEmpty &&
        byClientList.first['id'] != byServerList.first['id']) {
      throw GuestMigrationLocalConflictException(
        entityType: MigrationEntityType.category,
        clientId: expectedClientId,
        serverId: spec.serverId,
        message: 'Target account has separate conflicting category rows for canonical default "${spec.normalizedName}" and server ID ${spec.serverId}.',
      );
    }

    final Map<String, dynamic>? existingTarget = byClientList.isNotEmpty
        ? byClientList.first
        : (byServerList.isNotEmpty ? byServerList.first : null);

    int targetCatId;
    if (existingTarget != null) {
      // STRICT 5-invariant check (&&, NEVER ||)
      final int existingIsDef = (existingTarget['is_default'] as num?)?.toInt() ?? 0;
      final String existingNormName =
          (existingTarget['name']?.toString() ?? '').trim().toLowerCase();
      final String existingCid =
          (existingTarget['client_id']?.toString() ?? '').trim();
      final int? existingServerId = (existingTarget['server_id'] as num?)?.toInt();
      final String existingScope =
          (existingTarget['owner_scope']?.toString() ?? '').trim();

      final bool allFivePass = existingIsDef == 1 &&
          existingNormName == spec.normalizedName &&
          existingCid == expectedClientId &&
          (existingServerId == null || existingServerId == spec.serverId) &&
          existingScope == targetScope;

      if (!allFivePass) {
        throw GuestMigrationLocalConflictException(
          entityType: MigrationEntityType.category,
          clientId: expectedClientId,
          serverId: spec.serverId,
          message:
              'Target category ${existingTarget['id']} failed strict 5-invariant canonical default verification for "${spec.normalizedName}".',
        );
      }

      targetCatId = (existingTarget['id'] as num).toInt();
      if (existingServerId == null) {
        await txn.update(
          'categories',
          {
            'server_id': spec.serverId,
            'synced': 1,
            'migration_status': 0,
            'updated_at': nowStr,
          },
          where: 'id = ? AND owner_scope = ?',
          whereArgs: [targetCatId, targetScope],
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      }

      if (migratingExpenseIdsUsingCat.isNotEmpty) {
        await txn.rawUpdate('''
          UPDATE expenses
          SET category_id = ?
          WHERE owner_scope = ?
            AND id IN (${List.filled(migratingExpenseIdsUsingCat.length, '?').join(', ')})
        ''', [targetCatId, guest, ...migratingExpenseIdsUsingCat]);
      }

      // Delete guest stub ONLY if 0 guest expenses (and 0 overall expenses) depend on it
      if (!hasGuestFallbackNeed) {
        final totalRefs = await txn.rawQuery(
          'SELECT COUNT(*) AS cnt FROM expenses WHERE category_id = ?',
          [spec.localId],
        );
        if (((totalRefs.first['cnt'] as num?)?.toInt() ?? 0) == 0) {
          await txn.delete(
            'categories',
            where: 'id = ? AND owner_scope = ?',
            whereArgs: [spec.localId, guest],
          );
        }
      }
      return targetCatId;
    }

    // Target does NOT yet have a canonical row for expectedClientId
    if (hasGuestFallbackNeed) {
      // Split cleanly: insert new canonical row in targetScope (server_id = S),
      // keeping guestCatRow in 'guest' (server_id = NULL) for blocked guest expenses
      targetCatId = await txn.insert(
        'categories',
        {
          'server_id': spec.serverId,
          'client_id': expectedClientId,
          'owner_scope': targetScope,
          'migration_status': 0,
          'is_default': 1,
          'name': guestCatRow['name']?.toString() ?? spec.normalizedName,
          'icon': guestCatRow['icon']?.toString() ?? 'More',
          'color': guestCatRow['color']?.toString() ?? '#000000',
          'created_at': guestCatRow['created_at'] ?? nowStr,
          'updated_at': nowStr,
          'synced': 1,
        },
        conflictAlgorithm: ConflictAlgorithm.abort,
      );

      if (migratingExpenseIdsUsingCat.isNotEmpty) {
        await txn.rawUpdate('''
          UPDATE expenses
          SET category_id = ?
          WHERE owner_scope = ?
            AND id IN (${List.filled(migratingExpenseIdsUsingCat.length, '?').join(', ')})
        ''', [targetCatId, guest, ...migratingExpenseIdsUsingCat]);
      }
      return targetCatId;
    }

    // Zero guest dependents remain: move canonical default stub in place (preserving PK)
    await txn.update(
      'categories',
      {
        'owner_scope': targetScope,
        'server_id': spec.serverId,
        'synced': 1,
        'migration_status': 0,
        'updated_at': nowStr,
      },
      where: 'id = ? AND owner_scope = ?',
      whereArgs: [spec.localId, guest],
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
    return spec.localId;
  }

  /// Transitions all closed [components] atomically per component and updates
  /// persisted manifest + checkpoint state cleanly.
  Future<ApplyGuestMigrationComponentsResult> applyGuestMigrationComponents({
    required int userId,
    required String email,
    required List<GuestTransitionComponent> components,
    required MigrationManifest updatedManifest,
    required bool hasHeldOrConflictedItems,
  }) async {
    final db = await database;
    const guest = AuthSessionService.guestOwnerScope;
    final targetScope = AuthSessionService.userOwnerScope(userId);
    final nowStr = DateTime.now().toIso8601String();

    int committedComponents = 0;
    int tCats = 0;
    int tBooks = 0;
    int tExps = 0;
    int tInvs = 0;
    final List<MigrationComponentFailure> failures = [];

    for (final component in components) {
      final Map<MigrationEntityKey, MigrationManifestEntry> stagedEntries = {};
      int compCats = 0;
      int compBooks = 0;
      int compExps = 0;
      int compInvs = 0;

      void stageTransitioned(MigrationEntityKey key, int resolvedServerId) {
        final prior = stagedEntries[key] ?? updatedManifest.entries[key];
        if (prior != null) {
          stagedEntries[key] = prior.copyWith(
            submissionState: SubmissionState.transitionedLocal,
            resolvedServerId: resolvedServerId,
            clearConflictReason: true,
          );
        }
      }

      try {
        await db.transaction((txn) async {
          stagedEntries.clear();
          compCats = 0;
          compBooks = 0;
          compExps = 0;
          compInvs = 0;

          final cp = await getMigrationCheckpointTx(txn);
          if (cp.targetUserId != null && cp.targetUserId != userId) {
            throw StateError(
              'Refusing component transition: checkpoint bound to user ${cp.targetUserId}, active user $userId.',
            );
          }

          final Map<int, int> bookIdMap = {};
          final Map<int, int> catIdMap = {};

          // 1. Resolve canonical default categories used by this component
          for (final defSpec in component.canonicalDefaults) {
            final gRows = await txn.query(
              'categories',
              where: 'id = ? AND owner_scope = ?',
              whereArgs: [defSpec.localId, guest],
              limit: 1,
            );
            if (gRows.isEmpty) {
              throw GuestMigrationLocalConflictException(
                entityType: MigrationEntityType.category,
                clientId: defSpec.clientId,
                serverId: defSpec.serverId,
                message: 'Guest canonical category ${defSpec.localId} disappeared prior to transition.',
              );
            }
            final expIdsForCat = component.expenses
                .where((e) => e.guestCategoryId == defSpec.localId)
                .map((e) => e.localId)
                .toSet();

            final resolvedTargetCatId = await _resolveOrCreateTargetCanonicalDefaultTx(
              txn,
              spec: defSpec,
              guestCatRow: gRows.first,
              targetScope: targetScope,
              migratingExpenseIdsUsingCat: expIdsForCat,
            );
            catIdMap[defSpec.localId] = resolvedTargetCatId;
            stageTransitioned(
              MigrationEntityKey(MigrationEntityType.category, defSpec.clientId),
              defSpec.serverId,
            );
            compCats++;
          }

          // 2. Transition custom categories in this component
          for (final catSpec in component.customCategories) {
            final resolvedId = await _transitionNonDefaultEntityTx(
              txn,
              tableName: 'categories',
              entityType: MigrationEntityType.category,
              localId: catSpec.localId,
              clientId: catSpec.clientId,
              serverId: catSpec.serverId,
              targetScope: targetScope,
              nowStr: nowStr,
              childTableToRemap: 'expenses',
              childFkColumn: 'category_id',
              allowedChildIdsToRemap:
                  component.expenses.map((e) => e.localId).toSet(),
            );
            catIdMap[catSpec.localId] = resolvedId;
            stageTransitioned(
              MigrationEntityKey(MigrationEntityType.category, catSpec.clientId),
              catSpec.serverId,
            );
            compCats++;
          }

          // 3. Transition books in this component
          for (final bookSpec in component.books) {
            final resolvedBookId = await _transitionNonDefaultEntityTx(
              txn,
              tableName: 'books',
              entityType: MigrationEntityType.book,
              localId: bookSpec.localId,
              clientId: bookSpec.clientId,
              serverId: bookSpec.serverId,
              targetScope: targetScope,
              nowStr: nowStr,
              childTableToRemap: 'expenses',
              childFkColumn: 'book_id',
              allowedChildIdsToRemap: component.expenses
                  .where((e) => e.guestBookId == bookSpec.localId)
                  .map((e) => e.localId)
                  .toSet(),
            );
            bookIdMap[bookSpec.localId] = resolvedBookId;
            stageTransitioned(
              MigrationEntityKey(MigrationEntityType.book, bookSpec.clientId),
              bookSpec.serverId,
            );
            compBooks++;
          }

          // 4. Transition expenses in this component
          for (final expSpec in component.expenses) {
            final resolvedExpId = await _transitionNonDefaultEntityTx(
              txn,
              tableName: 'expenses',
              entityType: MigrationEntityType.expense,
              localId: expSpec.localId,
              clientId: expSpec.clientId,
              serverId: expSpec.serverId,
              targetScope: targetScope,
              nowStr: nowStr,
            );
            // Ensure remapped FKs point cleanly to targetScope parent IDs
            final targetBookId = bookIdMap[expSpec.guestBookId];
            final targetCatId = expSpec.guestCategoryId != null
                ? catIdMap[expSpec.guestCategoryId!]
                : null;
            if (targetBookId != null || targetCatId != null) {
              final updates = <String, Object?>{};
              if (targetBookId != null) updates['book_id'] = targetBookId;
              if (targetCatId != null) updates['category_id'] = targetCatId;
              await txn.update(
                'expenses',
                updates,
                where: 'id = ? AND owner_scope = ?',
                whereArgs: [resolvedExpId, targetScope],
                conflictAlgorithm: ConflictAlgorithm.abort,
              );
            }
            stageTransitioned(
              MigrationEntityKey(MigrationEntityType.expense, expSpec.clientId),
              expSpec.serverId,
            );
            compExps++;
          }

          // 5. Transition investments in this component
          for (final invSpec in component.investments) {
            await _transitionNonDefaultEntityTx(
              txn,
              tableName: 'investments',
              entityType: MigrationEntityType.investment,
              localId: invSpec.localId,
              clientId: invSpec.clientId,
              serverId: invSpec.serverId,
              targetScope: targetScope,
              nowStr: nowStr,
            );
            stageTransitioned(
              MigrationEntityKey(MigrationEntityType.investment, invSpec.clientId),
              invSpec.serverId,
            );
            compInvs++;
          }

          if (DatabaseHelper.debugMigrationTransactionHook != null) {
            await DatabaseHelper.debugMigrationTransactionHook!(
              txn,
              'component_before_integrity:${component.componentId}',
            );
          }

          await assertTransactionRelationalAndScopeIntegrity(
            txn,
            contextLabel: 'applyComponent:${component.componentId}',
          );

          final stagedManifest = MigrationManifest(
            version: updatedManifest.version,
            targetUserId: updatedManifest.targetUserId,
            targetEmail: updatedManifest.targetEmail,
            attemptSeq: updatedManifest.attemptSeq,
            entries: {
              ...updatedManifest.entries,
              ...stagedEntries,
            },
            supersededLineage:
                Map<MigrationEntityKey, SupersededLineageRecord>.from(
              updatedManifest.supersededLineage,
            ),
            lastResponse: updatedManifest.lastResponse,
          );

          await _setAppMetaTx(txn, DatabaseHelper.metaMigrationHadCommitted, '1');
          await _setAppMetaTx(
            txn,
            DatabaseHelper.metaMigrationManifest,
            jsonEncode(stagedManifest.toJson()),
          );

          if (DatabaseHelper.debugMigrationTransactionHook != null) {
            await DatabaseHelper.debugMigrationTransactionHook!(
              txn,
              'component_before_commit:${component.componentId}',
            );
          }
        });

        // Merge staged entries ONLY after SQLite transaction committed successfully
        updatedManifest.entries.addAll(stagedEntries);
        committedComponents++;
        tCats += compCats;
        tBooks += compBooks;
        tExps += compExps;
        tInvs += compInvs;
      } on ServerIdScopeConflictException catch (e) {
        failures.add(MigrationComponentFailure(componentId: component.componentId, error: e));
        if (e.existingOwnerScope == AuthSessionService.legacyUnresolvedScope) {
          await setAppMeta(DatabaseHelper.metaLegacyRecoveryNeeded, '1');
        }
      } catch (e) {
        failures.add(MigrationComponentFailure(componentId: component.componentId, error: e));
      }
    }

    // Final checkpoint / empty default-stub cleanup strictly after component loop
    await db.transaction((txn) async {
      final cp = await getMigrationCheckpointTx(txn);
      final remainingUserCount = await _countGuestUserDataTx(txn);
      if (remainingUserCount == 0 && !hasHeldOrConflictedItems && failures.isEmpty) {
        await txn.delete(
          'categories',
          where:
              'owner_scope = ? AND is_default = 1 AND id NOT IN (SELECT DISTINCT category_id FROM expenses WHERE category_id IS NOT NULL)',
          whereArgs: [guest],
        );
        await assertTransactionRelationalAndScopeIntegrity(
          txn,
          contextLabel: 'cleanupDefaultStubs',
        );
      }

      final bool effectiveHadCommitted =
          cp.hadCommittedRecords || committedComponents > 0;

      MigrationStateValue finalState;
      MigrationOutcomeValue finalOutcome = MigrationOutcomeValue.none;
      if (failures.isNotEmpty) {
        finalState = MigrationStateValue.localTransitionFailed;
      } else if (remainingUserCount == 0 && !hasHeldOrConflictedItems) {
        finalState = MigrationStateValue.completed;
        finalOutcome = effectiveHadCommitted
            ? MigrationOutcomeValue.migrated
            : MigrationOutcomeValue.none;
      } else if (updatedManifest.entries.values
          .any((e) => e.submissionState == SubmissionState.conflicted)) {
        finalState = MigrationStateValue.partialConflicts;
      } else {
        finalState = MigrationStateValue.needsRetry;
      }

      await _saveCheckpointAndManifestTx(
        txn,
        state: finalState,
        outcome: finalOutcome,
        targetUserId: userId,
        targetEmail: email.trim().toLowerCase(),
        hadCommittedRecords: effectiveHadCommitted,
        manifest: updatedManifest,
      );
    });

    return ApplyGuestMigrationComponentsResult(
      committedComponentsCount: committedComponents,
      transitionedCategoriesCount: tCats,
      transitionedBooksCount: tBooks,
      transitionedExpensesCount: tExps,
      transitionedInvestmentsCount: tInvs,
      failures: failures,
    );
  }

  Future<int> _transitionNonDefaultEntityTx(
    Transaction txn, {
    required String tableName,
    required MigrationEntityType entityType,
    required int localId,
    required String clientId,
    required int serverId,
    required String targetScope,
    required String nowStr,
    String? childTableToRemap,
    String? childFkColumn,
    Set<int> allowedChildIdsToRemap = const {},
  }) async {
    const guest = AuthSessionService.guestOwnerScope;

    final gRows = await txn.query(
      tableName,
      where: 'id = ? AND owner_scope = ?',
      whereArgs: [localId, guest],
      limit: 1,
    );
    if (gRows.isEmpty) {
      throw GuestMigrationLocalConflictException(
        entityType: entityType,
        clientId: clientId,
        serverId: serverId,
        message: '$tableName row $localId missing from guest prior to transition.',
      );
    }
    final gRow = gRows.first;

    // 1. Global server_id check against other scopes
    final otherScopeServer = await txn.query(
      tableName,
      columns: ['id', 'owner_scope'],
      where: 'server_id = ? AND owner_scope != ? AND owner_scope != ?',
      whereArgs: [serverId, guest, targetScope],
      limit: 1,
    );
    if (otherScopeServer.isNotEmpty) {
      throw ServerIdScopeConflictException(
        tableName: tableName,
        serverId: serverId,
        existingOwnerScope:
            otherScopeServer.first['owner_scope']?.toString() ?? '',
        attemptedOwnerScope: targetScope,
      );
    }

    // 2. Check existing rows in targetScope by client_id or server_id
    final byClient = await txn.query(
      tableName,
      where: 'owner_scope = ? AND client_id = ?',
      whereArgs: [targetScope, clientId],
      limit: 1,
    );
    final byServer = await txn.query(
      tableName,
      where: 'owner_scope = ? AND server_id = ?',
      whereArgs: [targetScope, serverId],
      limit: 1,
    );

    if (byServer.isNotEmpty &&
        (byServer.first['client_id']?.toString().trim() ?? '') != clientId) {
      throw GuestMigrationLocalConflictException(
        entityType: entityType,
        clientId: clientId,
        serverId: serverId,
        message:
            'Target account already has $tableName with server_id $serverId under a different client_id.',
      );
    }

    if (byClient.isNotEmpty) {
      final targetRow = byClient.first;
      final int targetId = (targetRow['id'] as num).toInt();
      final int? targetServerId = (targetRow['server_id'] as num?)?.toInt();

      if (targetServerId != null && targetServerId != serverId) {
        throw GuestMigrationLocalConflictException(
          entityType: entityType,
          clientId: clientId,
          serverId: serverId,
          message:
              'Target account $tableName has mismatched server_id ($targetServerId vs $serverId) for $clientId.',
        );
      }

      if (!_areMigratingRowsCompatible(entityType, gRow, targetRow)) {
        throw GuestMigrationLocalConflictException(
          entityType: entityType,
          clientId: clientId,
          serverId: serverId,
          message:
              'Target account already holds a locally modified $tableName with client_id $clientId.',
        );
      }

      if (targetServerId == null) {
        await txn.update(
          tableName,
          {
            'server_id': serverId,
            'synced': 1,
            'migration_status': 0,
            'updated_at': nowStr,
          },
          where: 'id = ? AND owner_scope = ?',
          whereArgs: [targetId, targetScope],
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      }

      if (childTableToRemap != null &&
          childFkColumn != null &&
          allowedChildIdsToRemap.isNotEmpty) {
        await txn.rawUpdate('''
          UPDATE $childTableToRemap
          SET $childFkColumn = ?
          WHERE owner_scope = ?
            AND id IN (${List.filled(allowedChildIdsToRemap.length, '?').join(', ')})
        ''', [targetId, guest, ...allowedChildIdsToRemap]);
      }

      await txn.delete(
        tableName,
        where: 'id = ? AND owner_scope = ?',
        whereArgs: [localId, guest],
      );
      return targetId;
    }

    // Standard PK-preserving in-place transition
    await txn.update(
      tableName,
      {
        'owner_scope': targetScope,
        'server_id': serverId,
        'synced': 1,
        'migration_status': 0,
        'updated_at': nowStr,
      },
      where: 'id = ? AND owner_scope = ?',
      whereArgs: [localId, guest],
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
    return localId;
  }

  bool _areMigratingRowsCompatible(
    MigrationEntityType type,
    Map<String, dynamic> guestRow,
    Map<String, dynamic> targetRow,
  ) {
    String norm(dynamic v) => (v?.toString() ?? '').trim();
    switch (type) {
      case MigrationEntityType.category:
        return norm(guestRow['name']) == norm(targetRow['name']) &&
            norm(guestRow['icon']) == norm(targetRow['icon']) &&
            norm(guestRow['color']) == norm(targetRow['color']);
      case MigrationEntityType.book:
        return norm(guestRow['name']) == norm(targetRow['name']) &&
            norm(guestRow['subtitle']) == norm(targetRow['subtitle']) &&
            ((guestRow['archived'] as num?)?.toInt() ?? 0) ==
                ((targetRow['archived'] as num?)?.toInt() ?? 0);
      case MigrationEntityType.expense:
        return MoneyUtils.rowMinorUnits(guestRow) ==
                MoneyUtils.rowMinorUnits(targetRow) &&
            ((guestRow['credit'] as num?)?.toInt() ?? 0) ==
                ((targetRow['credit'] as num?)?.toInt() ?? 0) &&
            norm(guestRow['description']) == norm(targetRow['description']) &&
            norm(guestRow['date']) == norm(targetRow['date']);
      case MigrationEntityType.investment:
        return MoneyUtils.rowMinorUnits(guestRow) ==
                MoneyUtils.rowMinorUnits(targetRow) &&
            norm(guestRow['description']) == norm(targetRow['description']);
    }
  }

  Future<int> _countGuestUserDataTx(Transaction txn) async {
    const guest = AuthSessionService.guestOwnerScope;
    Future<int> count(String sql) async {
      final res = await txn.rawQuery(sql, [guest]);
      return (res.first['cnt'] as num?)?.toInt() ?? 0;
    }

    return (await count('SELECT COUNT(*) AS cnt FROM books WHERE owner_scope = ?')) +
        (await count(
            'SELECT COUNT(*) AS cnt FROM categories WHERE owner_scope = ? AND is_default = 0')) +
        (await count('SELECT COUNT(*) AS cnt FROM expenses WHERE owner_scope = ?')) +
        (await count('SELECT COUNT(*) AS cnt FROM investments WHERE owner_scope = ?'));
  }

  // ==========================================
  // STABLE MULTI-KEY TARGET LOOKUP & CONFLICT RESOLUTION
  // ==========================================

  Future<({Map<String, dynamic>? sqlRow, MigrationManifestEntry? entry})>
      _resolveConflictTargetTx(
    Transaction txn,
    MigrationManifest manifest,
    ConflictTargetRef ref,
  ) async {
    const guest = AuthSessionService.guestOwnerScope;
    final tableName = ref.entityType.tableName;

    Map<String, dynamic>? sqlByLocalId;
    if (ref.localId != null) {
      final rows = await txn.query(
        tableName,
        where: 'id = ? AND owner_scope = ?',
        whereArgs: [ref.localId, guest],
        limit: 1,
      );
      if (rows.isNotEmpty) sqlByLocalId = rows.first;
    }

    final entriesByLocalId = ref.localId == null
        ? <MigrationManifestEntry>[]
        : manifest.entries.values
            .where((e) => e.entityType == ref.entityType && e.localId == ref.localId)
            .toList();

    final entryByCurrent =
        manifest.entries[MigrationEntityKey(ref.entityType, ref.clientId)];

    Map<String, dynamic>? sqlByClient;
    if (ref.clientId.trim().isNotEmpty) {
      final rows = await txn.query(
        tableName,
        where: 'client_id = ? AND owner_scope = ?',
        whereArgs: [ref.clientId.trim(), guest],
        limit: 1,
      );
      if (rows.isNotEmpty) sqlByClient = rows.first;
    }

    final entriesByLineage = <MigrationManifestEntry>[];
    for (final lEntry in manifest.supersededLineage.entries) {
      if (lEntry.key.entityType != ref.entityType) continue;
      if (lEntry.value.historicalSubmittedClientIds.contains(ref.clientId.trim())) {
        final active = manifest.entries[lEntry.key];
        if (active != null) entriesByLineage.add(active);
      }
    }

    if (entriesByLineage.length > 1 || entriesByLocalId.length > 1) {
      throw GuestMigrationAmbiguousTargetException(
        entityType: ref.entityType,
        clientId: ref.clientId,
        localId: ref.localId,
        message:
            'Ambiguous conflict target for ${ref.entityType.wireName} (${ref.clientId}).',
      );
    }

    final MigrationManifestEntry? matchedManifestByClient =
        entryByCurrent ?? (entriesByLineage.isNotEmpty ? entriesByLineage.single : null);

    if (sqlByLocalId != null &&
        matchedManifestByClient != null &&
        matchedManifestByClient.localId != null &&
        matchedManifestByClient.localId != sqlByLocalId['id']) {
      throw GuestMigrationAmbiguousTargetException(
        entityType: ref.entityType,
        clientId: ref.clientId,
        localId: ref.localId,
        message:
            'Target localId ${ref.localId} disagrees with manifest localId ${matchedManifestByClient.localId}.',
      );
    }

    if (sqlByLocalId != null &&
        sqlByClient != null &&
        sqlByLocalId['id'] != sqlByClient['id']) {
      throw GuestMigrationAmbiguousTargetException(
        entityType: ref.entityType,
        clientId: ref.clientId,
        localId: ref.localId,
        message: 'Target localId ${ref.localId} and clientId ${ref.clientId} refer to different rows.',
      );
    }

    final MigrationManifestEntry? resolvedEntry = entriesByLocalId.isNotEmpty
        ? entriesByLocalId.single
        : matchedManifestByClient;

    Map<String, dynamic>? resolvedSqlRow = sqlByLocalId ?? sqlByClient;
    if (resolvedSqlRow == null && resolvedEntry?.localId != null) {
      final rows = await txn.query(
        tableName,
        where: 'id = ? AND owner_scope = ?',
        whereArgs: [resolvedEntry!.localId, guest],
        limit: 1,
      );
      if (rows.isNotEmpty) resolvedSqlRow = rows.first;
    }

    return (sqlRow: resolvedSqlRow, entry: resolvedEntry);
  }

  /// Regenerates a single entity's `client_id` atomically across its SQLite row,
  /// `pending_sync` (`AND server_id IS ?`), `lastResponse` invalidation, active
  /// `manifest.entries`, and deduplicated `supersededLineage`.
  Future<String> _regenerateEntityIdentityWithLineageTx(
    Transaction txn, {
    required MigrationEntityType entityType,
    required Map<String, dynamic> sqlRow,
    required MigrationManifest manifest,
    required String resolutionReason,
    int? overrideCategoryId,
  }) async {
    const guest = AuthSessionService.guestOwnerScope;
    final tableName = entityType.tableName;
    final int localId = (sqlRow['id'] as num).toInt();
    final String oldCid = (sqlRow['client_id']?.toString() ?? '').trim();
    final int? oldServerId = (sqlRow['server_id'] as num?)?.toInt();
    final oldKey = MigrationEntityKey(entityType, oldCid);
    final newCid = DatabaseHelper.generateUuidV4();
    final newKey = MigrationEntityKey(entityType, newCid);
    final nowIso = DateTime.now().toIso8601String();

    final priorEntry = manifest.entries[oldKey];
    final priorLineage = manifest.supersededLineage.remove(oldKey);

    final mergedHistory = <String>[
      ...(priorLineage?.historicalSubmittedClientIds ?? const <String>[]),
    ];
    void addHist(String? candidate) {
      final s = (candidate ?? '').trim();
      if (s.isNotEmpty && !mergedHistory.contains(s)) {
        mergedHistory.add(s);
      }
    }

    addHist(priorEntry?.originalClientId);
    addHist(oldCid);

    final mergedReasons = <String>[
      ...(priorLineage?.reasons ?? const <String>[]),
    ];
    if (!mergedReasons.contains(resolutionReason)) {
      mergedReasons.add(resolutionReason);
    }

    // 1. Update entity row
    final rowUpdates = <String, Object?>{
      'client_id': newCid,
      'server_id': null,
      'synced': 0,
      'migration_status': 0,
      'updated_at': nowIso,
    };
    if (overrideCategoryId != null && entityType == MigrationEntityType.expense) {
      rowUpdates['category_id'] = overrideCategoryId;
    }
    await txn.update(
      tableName,
      rowUpdates,
      where: 'id = ? AND owner_scope = ?',
      whereArgs: [localId, guest],
      conflictAlgorithm: ConflictAlgorithm.abort,
    );

    // 2. Reconcile stale non-DELETE pending_sync entries via null-safe IS ?
    await txn.rawUpdate('''
      UPDATE pending_sync
      SET client_id = ?, server_id = NULL
      WHERE owner_scope = ?
        AND table_name = ?
        AND client_id = ?
        AND server_id IS ?
        AND action != 'DELETE'
    ''', [newCid, guest, tableName, oldCid, oldServerId]);

    // 3. Invalidate old lastResponse entry
    manifest.lastResponse?.itemsByKey.remove(oldKey);

    // 4. Replace active manifest entry
    manifest.entries.remove(oldKey);
    manifest.entries[newKey] = MigrationManifestEntry(
      entityType: entityType,
      localId: localId,
      originalClientId: priorEntry?.originalClientId ?? oldCid,
      currentClientId: newCid,
      identityOrigin: IdentityOrigin.regeneratedConflictCopy,
      submissionState: SubmissionState.notSent,
      resolvedServerId: null,
      replacesClientId: oldCid,
      expectedName: sqlRow['name']?.toString().trim() ?? priorEntry?.expectedName,
      isCanonicalDefault: false,
    );

    // 5. Write deduplicated supersededLineage keyed under newKey
    manifest.supersededLineage[newKey] = SupersededLineageRecord(
      originalSubmittedClientId:
          priorLineage?.originalSubmittedClientId ?? priorEntry?.originalClientId ?? oldCid,
      historicalSubmittedClientIds: mergedHistory,
      reasons: mergedReasons,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );

    return newCid;
  }

  Future<void> _reconcileDependentExpenseOnParentConflictTx(
    Transaction txn, {
    required Map<String, dynamic> expRow,
    required MigrationManifest manifest,
    required String resolutionReason,
    int? overrideCategoryId,
  }) async {
    const guest = AuthSessionService.guestOwnerScope;
    final int expLocalId = (expRow['id'] as num).toInt();
    String currentExpCid = (expRow['client_id']?.toString() ?? '').trim();
    if (currentExpCid.isEmpty) {
      currentExpCid = DatabaseHelper.generateUuidV4();
      await txn.update(
        'expenses',
        {'client_id': currentExpCid},
        where: 'id = ? AND owner_scope = ?',
        whereArgs: [expLocalId, guest],
      );
    }

    final key = MigrationEntityKey(MigrationEntityType.expense, currentExpCid);
    final expEntry = manifest.entries[key];

    // Branch A: Already regenerated and not yet re-submitted -> preserve currentExpCid!
    if (expEntry != null &&
        expEntry.identityOrigin == IdentityOrigin.regeneratedConflictCopy &&
        expEntry.submissionState == SubmissionState.notSent) {
      if (overrideCategoryId != null) {
        await txn.update(
          'expenses',
          {'category_id': overrideCategoryId, 'synced': 0},
          where: 'id = ? AND owner_scope = ?',
          whereArgs: [expLocalId, guest],
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      }
      final existingLineage = manifest.supersededLineage[key];
      if (existingLineage != null &&
          !existingLineage.reasons.contains(resolutionReason)) {
        manifest.supersededLineage[key] = SupersededLineageRecord(
          originalSubmittedClientId: existingLineage.originalSubmittedClientId,
          historicalSubmittedClientIds: existingLineage.historicalSubmittedClientIds,
          reasons: [...existingLineage.reasons, resolutionReason],
          updatedAt: DateTime.now().toUtc().toIso8601String(),
        );
      }
      return;
    }

    // Branch B1 & B2: Untracked (expEntry == null) OR existing ORIGINAL_GUEST/NOT_SENT
    if (expEntry == null ||
        (expEntry.identityOrigin == IdentityOrigin.originalGuest &&
            expEntry.submissionState == SubmissionState.notSent)) {
      if (overrideCategoryId != null) {
        await txn.update(
          'expenses',
          {'category_id': overrideCategoryId, 'synced': 0},
          where: 'id = ? AND owner_scope = ?',
          whereArgs: [expLocalId, guest],
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      }
      if (expEntry == null) {
        // Atomically create missing manifest entry preserving currentExpCid
        manifest.entries[key] = MigrationManifestEntry(
          entityType: MigrationEntityType.expense,
          localId: expLocalId,
          originalClientId: currentExpCid,
          currentClientId: currentExpCid,
          identityOrigin: IdentityOrigin.originalGuest,
          submissionState: SubmissionState.notSent,
          resolvedServerId: null,
        );
      }
      return;
    }

    // Branch C: Previously submitted / ambiguous -> regenerate exactly one UUID with lineage
    await _regenerateEntityIdentityWithLineageTx(
      txn,
      entityType: MigrationEntityType.expense,
      sqlRow: expRow,
      manifest: manifest,
      resolutionReason: resolutionReason,
      overrideCategoryId: overrideCategoryId,
    );
  }

  /// Idempotent `Keep Both` resolution across Books, Custom Categories,
  /// Standalone Expenses, and Investments.
  Future<ConflictResolutionResult> resolveConflictKeepBoth({
    required int userId,
    required ConflictTargetRef target,
  }) async {
    final db = await database;
    const guest = AuthSessionService.guestOwnerScope;

    return await db.transaction((txn) async {
      final cp = await getMigrationCheckpointTx(txn);
      final manifest = cp.manifest;
      if (cp.targetUserId != null && cp.targetUserId != userId) {
        throw StateError('Cross-account conflict resolution is forbidden.');
      }
      if (manifest == null || manifest.targetUserId != userId) {
        throw StateError('No active migration manifest bound to user $userId.');
      }

      final resolved = await _resolveConflictTargetTx(txn, manifest, target);
      final sqlRow = resolved.sqlRow;
      final activeEntry = resolved.entry;

      if (sqlRow == null) {
        return const ConflictResolutionResult(alreadyResolved: true);
      }

      final int localId = (sqlRow['id'] as num).toInt();
      final String currentCid = (sqlRow['client_id']?.toString() ?? '').trim();

      // Genuine idempotency gate: unless the regenerated copy itself received
      // a brand-new server conflict, never regenerate again (protects both
      // NOT_SENT and ambiguous SENT_IN_FLIGHT states across timeouts/restarts).
      if (activeEntry != null &&
          activeEntry.identityOrigin == IdentityOrigin.regeneratedConflictCopy &&
          activeEntry.submissionState != SubmissionState.conflicted) {
        return ConflictResolutionResult(
          alreadyResolved: true,
          localId: localId,
          resolvedClientId: currentCid,
        );
      }

      final reason = switch (target.entityType) {
        MigrationEntityType.book => 'KEEP_BOTH_BOOK',
        MigrationEntityType.category => 'KEEP_BOTH_CATEGORY',
        _ => 'KEEP_BOTH_ENTITY',
      };

      final newCid = await _regenerateEntityIdentityWithLineageTx(
        txn,
        entityType: target.entityType,
        sqlRow: sqlRow,
        manifest: manifest,
        resolutionReason: reason,
      );

      // Handle dependent child expenses cleanly without double-regenerating
      if (target.entityType == MigrationEntityType.book ||
          target.entityType == MigrationEntityType.category) {
        final fkCol =
            target.entityType == MigrationEntityType.book ? 'book_id' : 'category_id';
        final children = await txn.query(
          'expenses',
          where: 'owner_scope = ? AND $fkCol = ?',
          whereArgs: [guest, localId],
          orderBy: 'id ASC',
        );
        for (final exp in children) {
          await _reconcileDependentExpenseOnParentConflictTx(
            txn,
            expRow: exp,
            manifest: manifest,
            resolutionReason: reason,
          );
        }
      }

      if (DatabaseHelper.debugMigrationTransactionHook != null) {
        await DatabaseHelper.debugMigrationTransactionHook!(txn, 'keep_both_before_integrity');
      }

      await assertTransactionRelationalAndScopeIntegrity(
        txn,
        contextLabel: 'resolveConflictKeepBoth:${target.entityType.wireName}',
      );

      final bool hasConflictsLeft = manifest.entries.values
          .any((e) => e.submissionState == SubmissionState.conflicted);
      await _saveCheckpointAndManifestTx(
        txn,
        state: hasConflictsLeft
            ? MigrationStateValue.partialConflicts
            : MigrationStateValue.needsRetry,
        outcome: MigrationOutcomeValue.none,
        targetUserId: userId,
        targetEmail: cp.targetEmail,
        hadCommittedRecords: cp.hadCommittedRecords,
        manifest: manifest,
      );

      return ConflictResolutionResult(
        alreadyResolved: false,
        localId: localId,
        resolvedClientId: newCid,
      );
    });
  }

  /// Resolves a conflicted custom category by reassigning all dependent guest
  /// expenses to canonical `'Other'`, regenerating IDs only where needed.
  Future<ConflictResolutionResult> resolveCustomCategoryConflictMoveToOther({
    required int userId,
    required ConflictTargetRef target,
  }) async {
    assert(target.entityType == MigrationEntityType.category);
    final db = await database;
    const guest = AuthSessionService.guestOwnerScope;

    return await db.transaction((txn) async {
      final cp = await getMigrationCheckpointTx(txn);
      final manifest = cp.manifest;
      if (cp.targetUserId != null && cp.targetUserId != userId) {
        throw StateError('Cross-account conflict resolution is forbidden.');
      }
      if (manifest == null || manifest.targetUserId != userId) {
        throw StateError('No active migration manifest bound to user $userId.');
      }

      final resolved = await _resolveConflictTargetTx(txn, manifest, target);
      final catRow = resolved.sqlRow;
      if (catRow == null) {
        return const ConflictResolutionResult(alreadyResolved: true);
      }

      final int catId = (catRow['id'] as num).toInt();
      final String oldCatCid = (catRow['client_id']?.toString() ?? '').trim();
      final int? oldCatServerId = (catRow['server_id'] as num?)?.toInt();

      // Ensure guest canonical 'Other' exists
      const otherCid = 'default-other';
      final otherRows = await txn.query(
        'categories',
        where: 'owner_scope = ? AND client_id = ?',
        whereArgs: [guest, otherCid],
        limit: 1,
      );
      int otherCatId;
      if (otherRows.isNotEmpty) {
        otherCatId = (otherRows.first['id'] as num).toInt();
      } else {
        final nowStr = DateTime.now().toIso8601String();
        otherCatId = await txn.insert('categories', {
          'client_id': otherCid,
          'owner_scope': guest,
          'migration_status': 0,
          'is_default': 1,
          'name': 'Other',
          'icon': 'More',
          'color': '#000000',
          'created_at': nowStr,
          'updated_at': nowStr,
          'synced': 0,
        });
      }

      final children = await txn.query(
        'expenses',
        where: 'owner_scope = ? AND category_id = ?',
        whereArgs: [guest, catId],
        orderBy: 'id ASC',
      );
      for (final exp in children) {
        await _reconcileDependentExpenseOnParentConflictTx(
          txn,
          expRow: exp,
          manifest: manifest,
          resolutionReason: 'MOVE_TO_OTHER',
          overrideCategoryId: otherCatId,
        );
      }

      await txn.delete(
        'categories',
        where: 'id = ? AND owner_scope = ?',
        whereArgs: [catId, guest],
      );
      await txn.rawDelete('''
        DELETE FROM pending_sync
        WHERE owner_scope = ?
          AND table_name = 'categories'
          AND client_id = ?
          AND server_id IS ?
          AND action != 'DELETE'
      ''', [guest, oldCatCid, oldCatServerId]);

      final oldCatKey = MigrationEntityKey(MigrationEntityType.category, oldCatCid);
      manifest.lastResponse?.itemsByKey.remove(oldCatKey);
      manifest.entries.remove(oldCatKey);
      manifest.supersededLineage.remove(oldCatKey);

      if (DatabaseHelper.debugMigrationTransactionHook != null) {
        await DatabaseHelper.debugMigrationTransactionHook!(txn, 'move_to_other_before_integrity');
      }

      await assertTransactionRelationalAndScopeIntegrity(
        txn,
        contextLabel: 'resolveCustomCategoryConflictMoveToOther',
      );

      final bool hasConflictsLeft = manifest.entries.values
          .any((e) => e.submissionState == SubmissionState.conflicted);
      await _saveCheckpointAndManifestTx(
        txn,
        state: hasConflictsLeft
            ? MigrationStateValue.partialConflicts
            : MigrationStateValue.needsRetry,
        outcome: MigrationOutcomeValue.none,
        targetUserId: userId,
        targetEmail: cp.targetEmail,
        hadCommittedRecords: cp.hadCommittedRecords,
        manifest: manifest,
      );

      return ConflictResolutionResult(
        alreadyResolved: false,
        localId: otherCatId,
        resolvedClientId: otherCid,
      );
    });
  }

  /// Discards ONLY local `'guest'` records (never touching cloud records and
  /// never enqueueing cloud `DELETE` rows into `pending_sync`).
  Future<ConflictResolutionResult> resolveConflictDiscardEntity({
    required int userId,
    required ConflictTargetRef target,
  }) async {
    final db = await database;
    const guest = AuthSessionService.guestOwnerScope;

    return await db.transaction((txn) async {
      final cp = await getMigrationCheckpointTx(txn);
      final manifest = cp.manifest;
      if (cp.targetUserId != null && cp.targetUserId != userId) {
        throw StateError('Cross-account discard is forbidden.');
      }
      if (manifest == null || manifest.targetUserId != userId) {
        throw StateError('No active migration manifest bound to user $userId.');
      }

      final resolved = await _resolveConflictTargetTx(txn, manifest, target);
      final sqlRow = resolved.sqlRow;
      if (sqlRow == null) {
        return const ConflictResolutionResult(alreadyResolved: true);
      }

      final int localId = (sqlRow['id'] as num).toInt();
      final String cid = (sqlRow['client_id']?.toString() ?? '').trim();
      final int? oldServerId = (sqlRow['server_id'] as num?)?.toInt();

      if (target.entityType == MigrationEntityType.book) {
        // Capture live guest child expenses BEFORE deleting book
        final liveChildren = await txn.query(
          'expenses',
          where: 'owner_scope = ? AND book_id = ?',
          whereArgs: [guest, localId],
        );
        for (final exp in liveChildren) {
          final eCid = (exp['client_id']?.toString() ?? '').trim();
          final eServerId = (exp['server_id'] as num?)?.toInt();
          final eKey = MigrationEntityKey(MigrationEntityType.expense, eCid);
          await txn.rawDelete('''
            DELETE FROM pending_sync
            WHERE owner_scope = ?
              AND table_name = 'expenses'
              AND client_id = ?
              AND server_id IS ?
              AND action != 'DELETE'
          ''', [guest, eCid, eServerId]);
          manifest.lastResponse?.itemsByKey.remove(eKey);
          manifest.entries.remove(eKey);
          manifest.supersededLineage.remove(eKey);
        }
        await txn.delete(
          'expenses',
          where: 'owner_scope = ? AND book_id = ?',
          whereArgs: [guest, localId],
        );
      } else if (target.entityType == MigrationEntityType.category) {
        // Ensure no expenses still reference this category before deleting
        final remExps = await txn.query(
          'expenses',
          columns: ['id'],
          where: 'owner_scope = ? AND category_id = ?',
          whereArgs: [guest, localId],
          limit: 1,
        );
        if (remExps.isNotEmpty) {
          throw GuestMigrationLocalConflictException(
            entityType: MigrationEntityType.category,
            clientId: cid,
            message:
                'Cannot discard guest category while guest expenses still reference it.',
          );
        }
      }

      await txn.delete(
        target.entityType.tableName,
        where: 'id = ? AND owner_scope = ?',
        whereArgs: [localId, guest],
      );
      await txn.rawDelete('''
        DELETE FROM pending_sync
        WHERE owner_scope = ?
          AND table_name = ?
          AND client_id = ?
          AND server_id IS ?
          AND action != 'DELETE'
      ''', [guest, target.entityType.tableName, cid, oldServerId]);

      final oldKey = MigrationEntityKey(target.entityType, cid);
      manifest.lastResponse?.itemsByKey.remove(oldKey);
      manifest.entries.remove(oldKey);
      manifest.supersededLineage.remove(oldKey);

      await assertTransactionRelationalAndScopeIntegrity(
        txn,
        contextLabel: 'resolveConflictDiscardEntity:${target.entityType.wireName}',
      );

      final remainingUserCount = await _countGuestUserDataTx(txn);
      final bool hasAnomalies = manifest.entries.values
          .any((e) => e.submissionState == SubmissionState.missingOrAnomaly);
      final bool hasConflicts = manifest.entries.values
          .any((e) => e.submissionState == SubmissionState.conflicted);

      MigrationStateValue nextState;
      MigrationOutcomeValue nextOutcome = MigrationOutcomeValue.none;
      if (remainingUserCount == 0 && !hasAnomalies && !hasConflicts) {
        await txn.delete(
          'categories',
          where:
              'owner_scope = ? AND is_default = 1 AND id NOT IN (SELECT DISTINCT category_id FROM expenses WHERE category_id IS NOT NULL)',
          whereArgs: [guest],
        );
        nextState = MigrationStateValue.completed;
        nextOutcome = cp.hadCommittedRecords
            ? MigrationOutcomeValue.partiallyMigrated
            : MigrationOutcomeValue.discarded;
      } else if (hasConflicts) {
        nextState = MigrationStateValue.partialConflicts;
      } else {
        nextState = MigrationStateValue.needsRetry;
      }

      await _saveCheckpointAndManifestTx(
        txn,
        state: nextState,
        outcome: nextOutcome,
        targetUserId: userId,
        targetEmail: cp.targetEmail,
        hadCommittedRecords: cp.hadCommittedRecords,
        manifest: manifest,
      );

      return ConflictResolutionResult(alreadyResolved: false, localId: localId);
    });
  }

  /// Discards ALL remaining user guest records explicitly without touching
  /// any cloud records or enqueueing any cloud deletions.
  Future<void> discardAllGuestDataForMigration({
    int? activeUserId,
    String? activeEmail,
  }) async {
    final db = await database;
    const guest = AuthSessionService.guestOwnerScope;

    await db.transaction((txn) async {
      final cp = await getMigrationCheckpointTx(txn);

      // Remove only non-DELETE queue items for live guest rows
      for (final table in const ['expenses', 'books', 'categories', 'investments']) {
        final rows = await txn.query(
          table,
          columns: ['client_id', 'server_id'],
          where: 'owner_scope = ?',
          whereArgs: [guest],
        );
        for (final r in rows) {
          final cid = (r['client_id']?.toString() ?? '').trim();
          final sid = (r['server_id'] as num?)?.toInt();
          if (cid.isNotEmpty) {
            await txn.rawDelete('''
              DELETE FROM pending_sync
              WHERE owner_scope = ?
                AND table_name = ?
                AND client_id = ?
                AND server_id IS ?
                AND action != 'DELETE'
            ''', [guest, table, cid, sid]);
          }
        }
      }

      await txn.delete('expenses', where: 'owner_scope = ?', whereArgs: [guest]);
      await txn.delete('books', where: 'owner_scope = ?', whereArgs: [guest]);
      await txn.delete('categories', where: 'owner_scope = ?', whereArgs: [guest]);
      await txn.delete('investments', where: 'owner_scope = ?', whereArgs: [guest]);

      await assertTransactionRelationalAndScopeIntegrity(
        txn,
        contextLabel: 'discardAllGuestDataForMigration',
      );

      final outcome = cp.hadCommittedRecords
          ? MigrationOutcomeValue.partiallyMigrated
          : MigrationOutcomeValue.discarded;

      await _saveCheckpointAndManifestTx(
        txn,
        state: MigrationStateValue.completed,
        outcome: outcome,
        targetUserId: activeUserId ?? cp.targetUserId,
        targetEmail: activeEmail?.trim().toLowerCase() ?? cp.targetEmail,
        hadCommittedRecords: cp.hadCommittedRecords,
        manifest: null,
      );
    });
  }

  /// Explicit Account B recovery action when Account A has an interrupted
  /// migration checkpoint: assigns fresh UUIDs to `'guest'` rows so Account B
  /// never reuses Account A's `client_id`s, clears Account A's checkpoint, and
  /// resets state cleanly to `idle`.
  Future<void> abandonCrossAccountMigrationAndRegenerateGuestIds({
    required int newUserId,
    required String newEmail,
  }) async {
    final db = await database;
    const guest = AuthSessionService.guestOwnerScope;

    await db.transaction((txn) async {
      final manifestDummy = MigrationManifest(
        targetUserId: newUserId,
        targetEmail: newEmail.trim().toLowerCase(),
      );
      for (final type in const [
        MigrationEntityType.category,
        MigrationEntityType.book,
        MigrationEntityType.expense,
        MigrationEntityType.investment,
      ]) {
        final rows = await txn.query(
          type.tableName,
          where: 'owner_scope = ?',
          whereArgs: [guest],
        );
        for (final r in rows) {
          if (type == MigrationEntityType.category &&
              (r['is_default'] as num?)?.toInt() == 1) {
            continue;
          }
          await _regenerateEntityIdentityWithLineageTx(
            txn,
            entityType: type,
            sqlRow: r,
            manifest: manifestDummy,
            resolutionReason: 'CROSS_ACCOUNT_FRESH_COPY',
          );
        }
      }

      await assertTransactionRelationalAndScopeIntegrity(
        txn,
        contextLabel: 'abandonCrossAccountMigration',
      );

      await _saveCheckpointAndManifestTx(
        txn,
        state: MigrationStateValue.idle,
        outcome: MigrationOutcomeValue.none,
        targetUserId: null,
        targetEmail: null,
        hadCommittedRecords: false,
        manifest: null,
      );
    });
  }

  /// Reconciles persisted SQLite state with `app_meta` checkpoint & manifest
  /// upon startup for [activeUserId].
  ///
  /// Does not assume uncommitted rollback; verifies both `'guest'` and
  /// `user:<activeUserId>` via independent non-ambiguous lookups.
  Future<MigrationCheckpoint> reconcilePersistedMigrationStateOnStartup({
    required int activeUserId,
    required String activeEmail,
  }) async {
    final rawState = await getAppMeta(DatabaseHelper.metaMigrationState);
    if (rawState == null ||
        rawState == MigrationStateValue.idle.wireName ||
        rawState == MigrationStateValue.completed.wireName) {
      return await getMigrationCheckpoint();
    }

    final db = await database;
    const guest = AuthSessionService.guestOwnerScope;
    final targetScope = AuthSessionService.userOwnerScope(activeUserId);

    return await db.transaction((txn) async {
      final cp = await getMigrationCheckpointTx(txn);
      if (cp.targetUserId == null ||
          cp.targetUserId != activeUserId ||
          cp.manifest == null) {
        return cp;
      }
      if (cp.state == MigrationStateValue.idle ||
          cp.state == MigrationStateValue.completed) {
        return cp;
      }

      final manifest = cp.manifest!;
      manifest.lastResponse = null; // Never trust stale unapplied response across restarts

      bool anyTransitionedNow = false;

      for (final entryKey in List<MigrationEntityKey>.from(manifest.entries.keys)) {
        final entry = manifest.entries[entryKey]!;
        if (entry.submissionState == SubmissionState.transitionedLocal) {
          continue;
        }

        final tableName = entry.entityType.tableName;

        // Step 1: Two independent queries in 'guest'
        Map<String, dynamic>? guestById;
        if (entry.localId != null) {
          final rows = await txn.query(
            tableName,
            where: 'owner_scope = ? AND id = ?',
            whereArgs: [guest, entry.localId],
            limit: 1,
          );
          if (rows.isNotEmpty) guestById = rows.first;
        }

        Map<String, dynamic>? guestByClient;
        if (entry.currentClientId.isNotEmpty) {
          final rows = await txn.query(
            tableName,
            where: 'owner_scope = ? AND client_id = ?',
            whereArgs: [guest, entry.currentClientId],
            limit: 1,
          );
          if (rows.isNotEmpty) guestByClient = rows.first;
        }

        Map<String, dynamic>? confirmedGuestRow;
        bool guestAnomaly = false;

        if (guestById != null && guestByClient != null) {
          if (guestById['id'] != guestByClient['id']) {
            guestAnomaly = true;
          } else {
            final actualCid = (guestById['client_id']?.toString() ?? '').trim();
            if (guestById['id'] == entry.localId &&
                actualCid == entry.currentClientId &&
                guestById['owner_scope'] == guest) {
              confirmedGuestRow = guestById;
            } else {
              guestAnomaly = true;
            }
          }
        } else if (guestById != null && guestByClient == null) {
          // Local PK exists with unexpected client_id -> do NOT regenerate/guess!
          guestAnomaly = true;
        } else if (guestById == null && guestByClient != null) {
          final actualCid = (guestByClient['client_id']?.toString() ?? '').trim();
          if (entry.localId == null &&
              actualCid == entry.currentClientId &&
              guestByClient['owner_scope'] == guest) {
            confirmedGuestRow = guestByClient;
            manifest.entries[entryKey] =
                entry.copyWith(localId: (guestByClient['id'] as num).toInt());
          } else {
            guestAnomaly = true;
          }
        }

        if (guestAnomaly) {
          manifest.entries[entryKey] = entry.copyWith(
            submissionState: SubmissionState.missingOrAnomaly,
            conflictReason:
                'Guest record identity mismatch detected during startup recovery.',
          );
          continue;
        }

        if (confirmedGuestRow != null) {
          // Still cleanly in 'guest' (either Rule B REGENERATED_CONFLICT_COPY/NOT_SENT or Rule C awaiting retry)
          continue;
        }

        // Step 2: guestRow == null -> check targetScope STRICTLY (resolvedServerId != null guard!)
        final targetByClientRows = await txn.query(
          tableName,
          where: 'owner_scope = ? AND client_id = ?',
          whereArgs: [targetScope, entry.currentClientId],
          limit: 2,
        );

        Map<String, dynamic>? matchedTargetRow;
        bool targetAnomaly = false;

        if (targetByClientRows.isNotEmpty) {
          final row = targetByClientRows.first;
          final int? rowServerId = (row['server_id'] as num?)?.toInt();
          if (rowServerId == null) {
            // Two NULL server_ids or un-synced row NEVER prove completed migration
            targetAnomaly = true;
          } else if (entry.resolvedServerId != null &&
              rowServerId != entry.resolvedServerId) {
            targetAnomaly = true;
          } else if (row['owner_scope'] == targetScope &&
              (row['client_id']?.toString() ?? '').trim() ==
                  entry.currentClientId) {
            matchedTargetRow = row;
          } else {
            targetAnomaly = true;
          }
        } else if (entry.resolvedServerId != null &&
            entry.entityType == MigrationEntityType.category &&
            entry.isCanonicalDefault &&
            entry.expectedName != null) {
          // Canonical default category fallback check ONLY when resolvedServerId != null
          final normalizedExpected = entry.expectedName!.trim().toLowerCase();
          final expectedCanonCid =
              DatabaseHelper.canonicalDefaultCategoryClientId(normalizedExpected);
          final targetByServerRows = await txn.query(
            'categories',
            where: 'owner_scope = ? AND server_id = ?',
            whereArgs: [targetScope, entry.resolvedServerId],
            limit: 2,
          );
          if (targetByServerRows.isNotEmpty) {
            final row = targetByServerRows.first;
            final isDef = (row['is_default'] as num?)?.toInt() == 1;
            final normName = (row['name']?.toString() ?? '').trim().toLowerCase();
            final cid = (row['client_id']?.toString() ?? '').trim();
            final sid = (row['server_id'] as num?)?.toInt();
            if (isDef &&
                normName == normalizedExpected &&
                cid == expectedCanonCid &&
                sid == entry.resolvedServerId &&
                row['owner_scope'] == targetScope) {
              matchedTargetRow = row;
            } else {
              targetAnomaly = true;
            }
          }
        }

        if (!targetAnomaly && matchedTargetRow != null) {
          final int confirmedServerId =
              (matchedTargetRow['server_id'] as num).toInt();
          manifest.entries[entryKey] = entry.copyWith(
            submissionState: SubmissionState.transitionedLocal,
            resolvedServerId: confirmedServerId,
            clearConflictReason: true,
          );
          anyTransitionedNow = true;
        } else {
          // Neither guest nor valid target row exists -> NEVER mark completed!
          manifest.entries[entryKey] = entry.copyWith(
            submissionState: SubmissionState.missingOrAnomaly,
            conflictReason:
                'Expected local record missing from both guest and account scopes.',
          );
        }
      }

      final remainingUserCount = await _countGuestUserDataTx(txn);
      final bool hasAnomalies = manifest.entries.values
          .any((e) => e.submissionState == SubmissionState.missingOrAnomaly);
      final bool hasConflicts = manifest.entries.values
          .any((e) => e.submissionState == SubmissionState.conflicted);
      final bool hasNotSentOrInFlight = manifest.entries.values.any((e) =>
          e.submissionState == SubmissionState.notSent ||
          e.submissionState == SubmissionState.sentInFlight);
      final bool hadCommitted = cp.hadCommittedRecords || anyTransitionedNow;

      MigrationStateValue nextState;
      MigrationOutcomeValue nextOutcome = MigrationOutcomeValue.none;

      if (remainingUserCount == 0 &&
          !hasAnomalies &&
          !hasConflicts &&
          !hasNotSentOrInFlight) {
        nextState = MigrationStateValue.completed;
        nextOutcome = hadCommitted
            ? MigrationOutcomeValue.migrated
            : MigrationOutcomeValue.none;
      } else if (hasConflicts) {
        nextState = MigrationStateValue.partialConflicts;
      } else if (cp.state == MigrationStateValue.inFlightHttp) {
        nextState = MigrationStateValue.inFlightHttp;
      } else if (cp.state == MigrationStateValue.localTransitionFailed) {
        nextState = MigrationStateValue.localTransitionFailed;
      } else {
        nextState = MigrationStateValue.needsRetry;
      }

      await _saveCheckpointAndManifestTx(
        txn,
        state: nextState,
        outcome: nextOutcome,
        targetUserId: activeUserId,
        targetEmail: activeEmail.trim().toLowerCase(),
        hadCommittedRecords: hadCommitted,
        manifest: manifest,
      );

      return await getMigrationCheckpointTx(txn);
    });
  }

  /// Dismisses missing/anomalous manifest entries strictly after explicit user action.
  Future<void> acknowledgeMigrationAnomaliesAndRecalculate({
    required int userId,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      final cp = await getMigrationCheckpointTx(txn);
      final manifest = cp.manifest;
      if (manifest == null || manifest.targetUserId != userId) return;

      final keysToRemove = manifest.entries.entries
          .where((e) => e.value.submissionState == SubmissionState.missingOrAnomaly)
          .map((e) => e.key)
          .toList();
      for (final k in keysToRemove) {
        manifest.entries.remove(k);
        manifest.supersededLineage.remove(k);
        manifest.lastResponse?.itemsByKey.remove(k);
      }

      final remainingUserCount = await _countGuestUserDataTx(txn);
      final hasConflicts = manifest.entries.values
          .any((e) => e.submissionState == SubmissionState.conflicted);
      final hasPending = manifest.entries.values.any((e) =>
          e.submissionState == SubmissionState.notSent ||
          e.submissionState == SubmissionState.sentInFlight);

      MigrationStateValue nextState;
      MigrationOutcomeValue nextOutcome = MigrationOutcomeValue.none;
      if (remainingUserCount == 0 && !hasConflicts && !hasPending) {
        nextState = MigrationStateValue.completed;
        nextOutcome = cp.hadCommittedRecords
            ? MigrationOutcomeValue.partiallyMigrated
            : MigrationOutcomeValue.discarded;
      } else if (hasConflicts) {
        nextState = MigrationStateValue.partialConflicts;
      } else {
        nextState = MigrationStateValue.needsRetry;
      }

      await _saveCheckpointAndManifestTx(
        txn,
        state: nextState,
        outcome: nextOutcome,
        targetUserId: userId,
        targetEmail: cp.targetEmail,
        hadCommittedRecords: cp.hadCommittedRecords,
        manifest: manifest,
      );
    });
  }
}
