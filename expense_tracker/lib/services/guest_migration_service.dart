import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:expense_tracker/constant.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:expense_tracker/services/guest_migration_models.dart';
import 'package:expense_tracker/services/money_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';

enum ClassifiedDisposition {
  safeCreated,
  safeAlreadyExists,
  safeLinkedExisting,
  conflicted,
  missing,
  duplicateResponse,
  malformed,
  contradictory,
  heldByParent,
  heldByClosure,
}

class ParsedConflictItem {
  final MigrationEntityType entityType;
  final String clientId;
  final int? existingServerId;
  final String reason;

  const ParsedConflictItem({
    required this.entityType,
    required this.clientId,
    required this.existingServerId,
    required this.reason,
  });

  MigrationEntityKey get key => MigrationEntityKey(entityType, clientId);
}

class ClassifiedRecordResult {
  final MigrationEntityKey key;
  final ClassifiedDisposition disposition;
  final int? serverId;
  final String? conflictReason;

  const ClassifiedRecordResult({
    required this.key,
    required this.disposition,
    this.serverId,
    this.conflictReason,
  });

  bool get isInitiallySafe =>
      disposition == ClassifiedDisposition.safeCreated ||
      disposition == ClassifiedDisposition.safeAlreadyExists ||
      disposition == ClassifiedDisposition.safeLinkedExisting;
}

class ValidatedMigrationClassification {
  final Map<MigrationEntityKey, ClassifiedRecordResult> resultsByKey;
  final List<ParsedConflictItem> conflicts;
  final List<MigrationEntityKey> unexpectedItems;
  final MigrationLastResponse lastResponse;

  const ValidatedMigrationClassification({
    required this.resultsByKey,
    required this.conflicts,
    required this.unexpectedItems,
    required this.lastResponse,
  });

  bool get hasAnomalies =>
      unexpectedItems.isNotEmpty ||
      resultsByKey.values.any(
        (r) =>
            r.disposition == ClassifiedDisposition.missing ||
            r.disposition == ClassifiedDisposition.duplicateResponse ||
            r.disposition == ClassifiedDisposition.malformed ||
            r.disposition == ClassifiedDisposition.contradictory,
      );
}

enum GuestMigrationOutcomeStatus {
  emptyNoOp,
  migratedAll,
  partialWithConflictsOrFailures,
  offlineOrNetworkError,
  busySyncInProgress,
  protocolError,
  sessionChangedAborted,
  crossAccountBlocked,
  validationError,
}

class GuestMigrationResult {
  final GuestMigrationOutcomeStatus status;
  final String message;
  final ApplyGuestMigrationComponentsResult? transitionResult;
  final List<ParsedConflictItem> conflicts;
  final List<MigrationEntityKey> unexpectedItems;
  final List<ActiveOperationSnapshot> stalledOperations;
  final MigrationCheckpoint? checkpoint;

  const GuestMigrationResult({
    required this.status,
    required this.message,
    this.transitionResult,
    this.conflicts = const [],
    this.unexpectedItems = const [],
    this.stalledOperations = const [],
    this.checkpoint,
  });
}

class GuestMigrationService {
  GuestMigrationService._();
  static final GuestMigrationService instance = GuestMigrationService._();

  static http.Client Function()? clientFactory;

  static void resetForTesting() {
    clientFactory = null;
  }

  /// Validates and classifies raw `/api/sync/migrate` HTTP response JSON strictly
  /// against [snapshotByKey] using type-safe `(entityType, clientId)` keys.
  ValidatedMigrationClassification validateAndClassifyResponse({
    required int statusCode,
    required String rawBody,
    required int attemptSeq,
    required Map<MigrationEntityKey, Map<String, dynamic>> snapshotByKey,
  }) {
    if (statusCode != 200) {
      throw MigrationProtocolException(
        'Migration rejected by server with HTTP $statusCode.',
      );
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(rawBody);
    } catch (_) {
      throw const MigrationProtocolException('Migration response was not valid JSON.');
    }
    if (decoded is! Map) {
      throw const MigrationProtocolException('Migration response must be a JSON object.');
    }
    final map = Map<String, dynamic>.from(decoded);
    if (map['success'] != true) {
      throw const MigrationProtocolException(
        'Migration response did not confirm success=true.',
      );
    }

    for (final field in const [
      'categories',
      'books',
      'expenses',
      'investments',
      'conflicts',
    ]) {
      final val = map[field];
      if (val != null && val is! List) {
        throw MigrationProtocolException(
          'Malformed response field "$field": expected array.',
        );
      }
    }

    // Parse & validate conflicts first (abort if any conflict entry cannot be parsed safely)
    final conflicts = <ParsedConflictItem>[];
    final conflictsByKey = <MigrationEntityKey, List<ParsedConflictItem>>{};
    final seenConflictKeys = <MigrationEntityKey>{};
    final duplicateConflictKeys = <MigrationEntityKey>{};
    final unexpectedItems = <MigrationEntityKey>[];

    final rawConflicts = (map['conflicts'] as List?) ?? const [];
    for (final rawC in rawConflicts) {
      if (rawC is! Map) {
        throw const MigrationProtocolException('Malformed conflict object in response.');
      }
      final cm = Map<String, dynamic>.from(rawC);
      final eType = MigrationEntityType.fromWire(cm['entityType']?.toString());
      final cid = (cm['clientId']?.toString() ?? '').trim();
      final reason = (cm['reason']?.toString() ?? '').trim();
      final rawExistingSid = cm['existingServerId'];
      int? existingSid;
      if (rawExistingSid != null) {
        if (rawExistingSid is int) {
          existingSid = rawExistingSid;
        } else if (rawExistingSid is num && rawExistingSid % 1 == 0) {
          existingSid = rawExistingSid.toInt();
        } else {
          throw const MigrationProtocolException(
            'Malformed conflict entry: existingServerId must be an integer.',
          );
        }
        if (existingSid <= 0) {
          throw const MigrationProtocolException(
            'Malformed conflict entry: existingServerId must be positive.',
          );
        }
      }
      if (eType == null || cid.isEmpty || reason.isEmpty) {
        throw const MigrationProtocolException(
          'Malformed conflict entry missing entityType, clientId, or reason.',
        );
      }
      final parsed = ParsedConflictItem(
        entityType: eType,
        clientId: cid,
        existingServerId: existingSid,
        reason: reason,
      );
      if (!snapshotByKey.containsKey(parsed.key)) {
        if (!unexpectedItems.contains(parsed.key)) {
          unexpectedItems.add(parsed.key);
        }
      }
      if (!seenConflictKeys.add(parsed.key)) {
        duplicateConflictKeys.add(parsed.key);
      }
      conflicts.add(parsed);
      conflictsByKey.putIfAbsent(parsed.key, () => []).add(parsed);
    }

    final resultsByKey = <MigrationEntityKey, ClassifiedRecordResult>{};
    final seenInResponse = <MigrationEntityKey>{};
    final lastResponseItems = <MigrationEntityKey, LastResponseItemRecord>{};

    void parseArray(String arrayField, MigrationEntityType expectedType) {
      final rawList = (map[arrayField] as List?) ?? const [];
      for (final rawItem in rawList) {
        if (rawItem is! Map) {
          throw MigrationProtocolException(
            'Malformed entry inside "$arrayField": expected object.',
          );
        }
        final item = Map<String, dynamic>.from(rawItem);
        final cid = (item['clientId']?.toString() ?? '').trim();
        final serverIdNum = item['serverId'];
        final int? serverId =
            serverIdNum is int ? serverIdNum : (serverIdNum is num && serverIdNum % 1 == 0 ? serverIdNum.toInt() : null);
        final status = (item['status']?.toString() ?? '').trim();

        if (cid.isEmpty) {
          throw MigrationProtocolException(
            'Malformed item inside "$arrayField": missing clientId.',
          );
        }
        final key = MigrationEntityKey(expectedType, cid);

        if (!snapshotByKey.containsKey(key)) {
          if (!unexpectedItems.contains(key)) {
            unexpectedItems.add(key);
          }
          continue;
        }

        if (!seenInResponse.add(key)) {
          resultsByKey[key] = ClassifiedRecordResult(
            key: key,
            disposition: ClassifiedDisposition.duplicateResponse,
            conflictReason: 'Duplicate response item for ${key.storageKey}.',
          );
          lastResponseItems.remove(key);
          continue;
        }

        if (serverId == null ||
            serverId <= 0 ||
            (status != 'CREATED' &&
                status != 'ALREADY_EXISTS' &&
                status != 'LINKED_EXISTING')) {
          resultsByKey[key] = ClassifiedRecordResult(
            key: key,
            disposition: ClassifiedDisposition.malformed,
            conflictReason: 'Invalid serverId or status ("$status") in response.',
          );
          continue;
        }

        final itemConflicts = conflictsByKey[key];
        final bool inConflicts =
            itemConflicts != null && itemConflicts.isNotEmpty;

        if (inConflicts && status != 'ALREADY_EXISTS') {
          resultsByKey[key] = ClassifiedRecordResult(
            key: key,
            disposition: ClassifiedDisposition.contradictory,
            conflictReason:
                'Contradictory response: status "$status" appeared with conflict.',
          );
          continue;
        }

        if (inConflicts &&
            itemConflicts.any((c) =>
                c.existingServerId != null && c.existingServerId != serverId)) {
          resultsByKey[key] = ClassifiedRecordResult(
            key: key,
            disposition: ClassifiedDisposition.contradictory,
            conflictReason:
                'Contradictory serverId in conflict vs entity result.',
          );
          continue;
        }

        if (status == 'LINKED_EXISTING') {
          if (expectedType != MigrationEntityType.category) {
            resultsByKey[key] = ClassifiedRecordResult(
              key: key,
              disposition: ClassifiedDisposition.contradictory,
              conflictReason:
                  'LINKED_EXISTING is invalid for ${expectedType.wireName}.',
            );
            continue;
          }
          final snap = snapshotByKey[key]!;
          final bool isDef = (snap['is_default'] as num?)?.toInt() == 1;
          final String normalizedName =
              (snap['name']?.toString() ?? '').trim().toLowerCase();
          final String expectedCanonicalCid =
              DatabaseHelper.canonicalDefaultCategoryClientId(normalizedName);
          final int? snapServerId = (snap['server_id'] as num?)?.toInt();
          final bool serverIdCompatible =
              snapServerId == null || snapServerId == serverId;
          final bool validCanon = isDef &&
              DatabaseHelper.recognizedDefaultCategoryNamesLower
                  .contains(normalizedName) &&
              cid == expectedCanonicalCid &&
              serverIdCompatible;
          if (!validCanon) {
            resultsByKey[key] = ClassifiedRecordResult(
              key: key,
              disposition: ClassifiedDisposition.contradictory,
              conflictReason:
                  'LINKED_EXISTING returned for non-canonical or custom category "${snap['name']}".',
            );
            continue;
          }
        }

        lastResponseItems[key] =
            LastResponseItemRecord(serverId: serverId, status: status);

        if (inConflicts) {
          resultsByKey[key] = ClassifiedRecordResult(
            key: key,
            disposition: ClassifiedDisposition.conflicted,
            serverId: serverId,
            conflictReason: itemConflicts.map((c) => c.reason).join('; '),
          );
          continue;
        }

        final disp = switch (status) {
          'CREATED' => ClassifiedDisposition.safeCreated,
          'ALREADY_EXISTS' => ClassifiedDisposition.safeAlreadyExists,
          'LINKED_EXISTING' => ClassifiedDisposition.safeLinkedExisting,
          _ => ClassifiedDisposition.malformed,
        };
        resultsByKey[key] = ClassifiedRecordResult(
          key: key,
          disposition: disp,
          serverId: serverId,
        );
      }
    }

    parseArray('categories', MigrationEntityType.category);
    parseArray('books', MigrationEntityType.book);
    parseArray('expenses', MigrationEntityType.expense);
    parseArray('investments', MigrationEntityType.investment);

    // Every requested key missing from response becomes MISSING
    for (final key in snapshotByKey.keys) {
      if (!resultsByKey.containsKey(key)) {
        final itemConflicts = conflictsByKey[key];
        resultsByKey[key] = ClassifiedRecordResult(
          key: key,
          disposition: itemConflicts != null && itemConflicts.isNotEmpty
              ? ClassifiedDisposition.conflicted
              : ClassifiedDisposition.missing,
          conflictReason: itemConflicts?.map((c) => c.reason).join('; ') ??
              'Record omitted from server migration response.',
        );
      }
    }

    // Duplicate conflict entries for a key must always surface as an anomaly
    for (final dupKey in duplicateConflictKeys) {
      if (!snapshotByKey.containsKey(dupKey)) continue;
      lastResponseItems.remove(dupKey);
      resultsByKey[dupKey] = ClassifiedRecordResult(
        key: dupKey,
        disposition: ClassifiedDisposition.duplicateResponse,
        conflictReason:
            'Duplicate conflict entries returned for ${dupKey.storageKey}.',
      );
    }

    return ValidatedMigrationClassification(
      resultsByKey: resultsByKey,
      conflicts: conflicts,
      unexpectedItems: unexpectedItems,
      lastResponse: MigrationLastResponse(
        attemptSeq: attemptSeq,
        receivedAt: DateTime.now().toUtc().toIso8601String(),
        itemsByKey: lastResponseItems,
      ),
    );
  }

  /// Executes end-to-end guest-to-account migration safely under [SyncEngine]
  /// lock protection, strict response validation, dependency closure, and
  /// per-component atomic SQLite transactions.
  Future<GuestMigrationResult> migrateGuestData({
    http.Client? client,
    Duration syncDrainTimeout = const Duration(seconds: 20),
    Duration httpTimeout = const Duration(seconds: 30),
  }) async {
    final session = AuthSessionService.instance;
    if (!session.isAuthenticated || session.userId <= 0) {
      return const GuestMigrationResult(
        status: GuestMigrationOutcomeStatus.validationError,
        message: 'Must be signed into an authenticated account to migrate guest data.',
      );
    }

    final int capturedUserId = session.userId;
    final String capturedEmail = session.email.trim();
    final String capturedScope = session.activeOwnerScope;
    final String capturedBasicAuth = session.basicAuthHeader;
    if (capturedBasicAuth.isEmpty) {
      return const GuestMigrationResult(
        status: GuestMigrationOutcomeStatus.validationError,
        message: 'Authentication credentials missing.',
      );
    }

    final existingCp = await DatabaseHelper.instance.getMigrationCheckpoint();
    if (existingCp.isCrossAccountConflictFor(capturedUserId)) {
      return GuestMigrationResult(
        status: GuestMigrationOutcomeStatus.crossAccountBlocked,
        message:
            'A pending migration belongs to ${existingCp.targetEmail ?? "another account"}. Resolve it explicitly before migrating into $capturedEmail.',
        checkpoint: existingCp,
      );
    }

    if (!await ConnectivityService.isOnline()) {
      return GuestMigrationResult(
        status: GuestMigrationOutcomeStatus.offlineOrNetworkError,
        message: 'No internet connection. Your guest records remain safely stored offline.',
        checkpoint: existingCp,
      );
    }

    try {
      await SyncEngine.acquireMigrationLock(
        capturedScope,
        drainTimeout: syncDrainTimeout,
      );
    } on MigrationSyncBusyException catch (busy) {
      return GuestMigrationResult(
        status: GuestMigrationOutcomeStatus.busySyncInProgress,
        message: busy.message,
        stalledOperations: busy.stalledOperations,
        checkpoint: existingCp,
      );
    }

    bool triggerPostMigrationSync = false;
    try {
      final prepared = await DatabaseHelper.instance.prepareGuestMigrationAttempt(
        userId: capturedUserId,
        email: capturedEmail,
      );

      final bool hasAnyUserData = prepared.books.isNotEmpty ||
          prepared.expenses.isNotEmpty ||
          prepared.investments.isNotEmpty ||
          prepared.categories
              .any((c) => (c['is_default'] as num?)?.toInt() != 1);

      if (!hasAnyUserData) {
        return const GuestMigrationResult(
          status: GuestMigrationOutcomeStatus.emptyNoOp,
          message: 'No guest data to migrate.',
        );
      }

      // Build exact DTO payload without passing userId
      final preflightError = _validatePreflightRecords(prepared);
      if (preflightError != null) {
        final cpAfter = await _markNeedsRetryKeepingGuest(
          capturedUserId,
          capturedEmail,
          prepared.manifest,
          httpRequestAttempted: false,
        );
        return GuestMigrationResult(
          status: GuestMigrationOutcomeStatus.validationError,
          message: preflightError,
          checkpoint: cpAfter,
        );
      }

      final payload = _buildMigrationPayload(prepared);
      final http.Client activeClient =
          client ?? clientFactory?.call() ?? http.Client();
      final bool ownsClient = client == null && clientFactory == null;

      late final http.Response response;
      try {
        response = await activeClient
            .post(
              Uri.parse(syncMigrateUrl),
              headers: {
                'Authorization': capturedBasicAuth,
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: jsonEncode(payload),
            )
            .timeout(httpTimeout);
      } on TimeoutException {
        final cpAfter = await _markNeedsRetryKeepingGuest(
          capturedUserId,
          capturedEmail,
          prepared.manifest,
        );
        return GuestMigrationResult(
          status: GuestMigrationOutcomeStatus.offlineOrNetworkError,
          message:
              'Migration request timed out. Retrying later is safe and will not create duplicates.',
          checkpoint: cpAfter,
        );
      } on SocketException catch (e) {
        final cpAfter = await _markNeedsRetryKeepingGuest(
          capturedUserId,
          capturedEmail,
          prepared.manifest,
        );
        return GuestMigrationResult(
          status: GuestMigrationOutcomeStatus.offlineOrNetworkError,
          message: 'Network error during migration: ${e.message}',
          checkpoint: cpAfter,
        );
      } on http.ClientException catch (e) {
        final cpAfter = await _markNeedsRetryKeepingGuest(
          capturedUserId,
          capturedEmail,
          prepared.manifest,
        );
        return GuestMigrationResult(
          status: GuestMigrationOutcomeStatus.offlineOrNetworkError,
          message: 'Connection error during migration: ${e.message}',
          checkpoint: cpAfter,
        );
      } finally {
        if (ownsClient) {
          activeClient.close();
        }
      }

      // Verify session did not change mid-HTTP before updating any local state
      if (!session.isAuthenticated || session.userId != capturedUserId) {
        return const GuestMigrationResult(
          status: GuestMigrationOutcomeStatus.sessionChangedAborted,
          message:
              'Account session changed while migration request was in flight. Pending checkpoint remains bound to the original account.',
        );
      }

      late final ValidatedMigrationClassification classification;
      try {
        classification = validateAndClassifyResponse(
          statusCode: response.statusCode,
          rawBody: response.body,
          attemptSeq: prepared.manifest.attemptSeq,
          snapshotByKey: prepared.snapshotByKey,
        );
      } on MigrationProtocolException catch (e) {
        final cpAfter = await _markNeedsRetryKeepingGuest(
          capturedUserId,
          capturedEmail,
          prepared.manifest,
        );
        return GuestMigrationResult(
          status: GuestMigrationOutcomeStatus.protocolError,
          message: e.message,
          checkpoint: cpAfter,
        );
      }

      // Update manifest entries with validated classification
      prepared.manifest.lastResponse = classification.lastResponse;
      for (final entry in classification.resultsByKey.entries) {
        final key = entry.key;
        final classified = entry.value;
        final prior = prepared.manifest.entries[key];
        if (prior == null) continue;
        final SubmissionState nextSubState = switch (classified.disposition) {
          ClassifiedDisposition.safeCreated => SubmissionState.serverConfirmedCreated,
          ClassifiedDisposition.safeAlreadyExists =>
            SubmissionState.serverConfirmedAlreadyExists,
          ClassifiedDisposition.safeLinkedExisting =>
            SubmissionState.serverConfirmedLinked,
          ClassifiedDisposition.conflicted => SubmissionState.conflicted,
          ClassifiedDisposition.missing ||
          ClassifiedDisposition.duplicateResponse ||
          ClassifiedDisposition.malformed ||
          ClassifiedDisposition.contradictory =>
            SubmissionState.missingOrAnomaly,
          ClassifiedDisposition.heldByParent ||
          ClassifiedDisposition.heldByClosure =>
            prior.submissionState,
        };
        prepared.manifest.entries[key] = prior.copyWith(
          submissionState: nextSubState,
          resolvedServerId: classified.serverId,
          conflictReason: classified.conflictReason,
        );
      }

      // Two-pass closure & union-find components
      final plan = _computeSafeTransitionPlan(
        prepared: prepared,
        classification: classification,
      );

      final applyResult =
          await DatabaseHelper.instance.applyGuestMigrationComponents(
        userId: capturedUserId,
        email: capturedEmail,
        components: plan.safeComponents,
        updatedManifest: prepared.manifest,
        hasHeldOrConflictedItems: plan.hasHeldOrBlockedItems,
      );

      final updatedCheckpoint =
          await DatabaseHelper.instance.getMigrationCheckpoint();

      if (applyResult.committedComponentsCount > 0) {
        triggerPostMigrationSync = true;
      }

      if (!plan.hasHeldOrBlockedItems &&
          !applyResult.hasFailures &&
          !classification.hasAnomalies) {
        return GuestMigrationResult(
          status: GuestMigrationOutcomeStatus.migratedAll,
          message: 'All local guest data has been migrated to your account.',
          transitionResult: applyResult,
          conflicts: classification.conflicts,
          unexpectedItems: classification.unexpectedItems,
          checkpoint: updatedCheckpoint,
        );
      }

      return GuestMigrationResult(
        status: GuestMigrationOutcomeStatus.partialWithConflictsOrFailures,
        message: applyResult.hasFailures
            ? 'Some records could not be updated locally and remain safely in guest storage.'
            : 'Migration completed partially. Remaining records need review in your local guest list.',
        transitionResult: applyResult,
        conflicts: classification.conflicts,
        unexpectedItems: classification.unexpectedItems,
        checkpoint: updatedCheckpoint,
      );
    } finally {
      SyncEngine.releaseMigrationLock();
      if (triggerPostMigrationSync) {
        AppDataEvents.notify(
          const DatabaseChangeEvent(type: DataChangeEvent.syncCompleted),
        );
      }
      if (triggerPostMigrationSync &&
          session.isAuthenticated &&
          session.userId == capturedUserId) {
        unawaited(
          SyncEngine.syncAll(capturedBasicAuth, client: client).catchError((e) {
            debugPrint('Post-migration sync error: $e');
          }),
        );
      }
    }
  }

  Future<MigrationCheckpoint> _markNeedsRetryKeepingGuest(
    int userId,
    String email,
    MigrationManifest manifest, {
    bool httpRequestAttempted = true,
  }) async {
    final db = await DatabaseHelper.instance.database;
    return await db.transaction((txn) async {
      for (final key in manifest.entries.keys.toList()) {
        final e = manifest.entries[key]!;
        if (e.submissionState == SubmissionState.sentInFlight) {
          // Only demote back to NOT_SENT if no HTTP request was ever attempted.
          // Once HTTP may have reached the backend, preserve SENT_IN_FLIGHT
          // (including regeneratedConflictCopy) so uncertain receipt protection
          // is never silently discarded.
          manifest.entries[key] = e.copyWith(
            submissionState: (!httpRequestAttempted &&
                    e.identityOrigin == IdentityOrigin.regeneratedConflictCopy)
                ? SubmissionState.notSent
                : SubmissionState.sentInFlight,
          );
        }
      }
      await txn.insert(
        'app_meta',
        {
          'key': DatabaseHelper.metaMigrationState,
          'value': MigrationStateValue.needsRetry.wireName,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert(
        'app_meta',
        {
          'key': DatabaseHelper.metaMigrationManifest,
          'value': jsonEncode(manifest.toJson()),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return await DatabaseHelper.instance.getMigrationCheckpointTx(txn);
    });
  }

  String? _validatePreflightRecords(GuestMigrationPreparedAttempt prepared) {
    final bookIds = {
      for (final b in prepared.books) (b['id'] as num).toInt(): b,
    };
    final catIds = {
      for (final c in prepared.categories) (c['id'] as num).toInt(): c,
    };

    for (final c in prepared.categories) {
      if ((c['name']?.toString() ?? '').trim().isEmpty) {
        return 'A guest category is missing a name.';
      }
    }
    for (final b in prepared.books) {
      if ((b['name']?.toString() ?? '').trim().isEmpty) {
        return 'A guest book is missing a name.';
      }
    }
    for (final e in prepared.expenses) {
      final int? bid = (e['book_id'] as num?)?.toInt();
      if (bid == null || !bookIds.containsKey(bid)) {
        return 'A guest expense has an invalid book reference.';
      }
      final int? cid = (e['category_id'] as num?)?.toInt();
      if (cid != null && !catIds.containsKey(cid)) {
        return 'A guest expense references an unknown category.';
      }
      if ((e['date']?.toString() ?? '').trim().isEmpty) {
        return 'A guest expense is missing a transaction date.';
      }
      if (MoneyUtils.rowMinorUnits(e) < 0) {
        return 'Negative expense amounts cannot be migrated.';
      }
    }
    for (final inv in prepared.investments) {
      if ((inv['description']?.toString() ?? '').trim().isEmpty) {
        return 'A guest investment is missing a description.';
      }
      if (MoneyUtils.rowMinorUnits(inv) < 0) {
        return 'Negative investment amounts cannot be migrated.';
      }
    }
    return null;
  }

  Map<String, dynamic> _buildMigrationPayload(
    GuestMigrationPreparedAttempt prepared,
  ) {
    final bookClientById = <int, String>{
      for (final b in prepared.books)
        (b['id'] as num).toInt(): (b['client_id']?.toString() ?? '').trim(),
    };
    final catClientById = <int, String>{
      for (final c in prepared.categories)
        (c['id'] as num).toInt(): (c['client_id']?.toString() ?? '').trim(),
    };

    return {
      'categories': prepared.categories.map((c) {
        return {
          'clientId': (c['client_id']?.toString() ?? '').trim(),
          'name': (c['name']?.toString() ?? '').trim(),
          'icon': (c['icon']?.toString() ?? 'More').trim(),
          'color': (c['color']?.toString() ?? '#000000').trim(),
          'isDefault': (c['is_default'] as num?)?.toInt() == 1,
        };
      }).toList(),
      'books': prepared.books.map((b) {
        return {
          'clientId': (b['client_id']?.toString() ?? '').trim(),
          'name': (b['name']?.toString() ?? '').trim(),
          'subtitle': (b['subtitle']?.toString() ?? '').trim(),
          'archived': (b['archived'] as num?)?.toInt() == 1,
        };
      }).toList(),
      'expenses': prepared.expenses.map((e) {
        final int minor = MoneyUtils.rowMinorUnits(e);
        final int bid = (e['book_id'] as num).toInt();
        final int? cid = (e['category_id'] as num?)?.toInt();
        return {
          'clientId': (e['client_id']?.toString() ?? '').trim(),
          'description': (e['description']?.toString() ?? '').trim(),
          'amount': double.parse(MoneyUtils.formatPlainDecimal(minor)),
          'credit': (e['credit'] as num?)?.toInt() == 1,
          'date': (e['date']?.toString() ?? '').trim(),
          'bookClientId': bookClientById[bid],
          'categoryClientId': cid != null ? catClientById[cid] : null,
        };
      }).toList(),
      'investments': prepared.investments.map((inv) {
        final int minor = MoneyUtils.rowMinorUnits(inv);
        return {
          'clientId': (inv['client_id']?.toString() ?? '').trim(),
          'description': (inv['description']?.toString() ?? '').trim(),
          'amount': double.parse(MoneyUtils.formatPlainDecimal(minor)),
        };
      }).toList(),
    };
  }

  ({
    List<GuestTransitionComponent> safeComponents,
    bool hasHeldOrBlockedItems,
  }) _computeSafeTransitionPlan({
    required GuestMigrationPreparedAttempt prepared,
    required ValidatedMigrationClassification classification,
  }) {
    final catsById = {
      for (final c in prepared.categories) (c['id'] as num).toInt(): c,
    };
    final booksById = {
      for (final b in prepared.books) (b['id'] as num).toInt(): b,
    };
    final expsById = {
      for (final e in prepared.expenses) (e['id'] as num).toInt(): e,
    };

    bool isKeySafe(MigrationEntityType type, String clientId) {
      final res = classification.resultsByKey[MigrationEntityKey(type, clientId)];
      return res != null && res.isInitiallySafe;
    }

    int? resolvedServerId(MigrationEntityType type, String clientId) =>
        classification.resultsByKey[MigrationEntityKey(type, clientId)]?.serverId;

    // Pass 1 & 2: Two-pass dependency closure
    final blockedBookIds = <int>{};
    final blockedCustomCatIds = <int>{};
    final blockedExpenseIds = <int>{};
    final blockedInvestmentIds = <int>{};

    for (final c in prepared.categories) {
      final id = (c['id'] as num).toInt();
      final cid = (c['client_id']?.toString() ?? '').trim();
      final isDef = (c['is_default'] as num?)?.toInt() == 1;
      if (!isKeySafe(MigrationEntityType.category, cid) && !isDef) {
        blockedCustomCatIds.add(id);
      }
    }
    for (final b in prepared.books) {
      final id = (b['id'] as num).toInt();
      final cid = (b['client_id']?.toString() ?? '').trim();
      if (!isKeySafe(MigrationEntityType.book, cid)) {
        blockedBookIds.add(id);
      }
    }
    for (final e in prepared.expenses) {
      final id = (e['id'] as num).toInt();
      final cid = (e['client_id']?.toString() ?? '').trim();
      if (!isKeySafe(MigrationEntityType.expense, cid)) {
        blockedExpenseIds.add(id);
      }
    }
    for (final inv in prepared.investments) {
      final id = (inv['id'] as num).toInt();
      final cid = (inv['client_id']?.toString() ?? '').trim();
      if (!isKeySafe(MigrationEntityType.investment, cid)) {
        blockedInvestmentIds.add(id);
      }
    }

    // Fixed-point closure across (Expense <-> Book) & (Expense <-> CustomCategory)
    bool changed = true;
    while (changed) {
      changed = false;
      for (final e in prepared.expenses) {
        final eid = (e['id'] as num).toInt();
        final bid = (e['book_id'] as num).toInt();
        final int? cid = (e['category_id'] as num?)?.toInt();
        final cat = cid != null ? catsById[cid] : null;
        final bool isDefaultCat = cat != null && (cat['is_default'] as num?)?.toInt() == 1;
        final String catCid = (cat?['client_id']?.toString() ?? '').trim();

        // Downward: parent blocked OR canonical default failed response check -> block expense
        final bool defaultBlocked =
            isDefaultCat && !isKeySafe(MigrationEntityType.category, catCid);
        final bool customBlocked = !isDefaultCat && cid != null && blockedCustomCatIds.contains(cid);
        if ((blockedBookIds.contains(bid) || defaultBlocked || customBlocked) &&
            blockedExpenseIds.add(eid)) {
          changed = true;
        }

        // Upward: blocked expense holds parent book + custom category (NEVER moves parent while child stays)
        if (blockedExpenseIds.contains(eid)) {
          if (blockedBookIds.add(bid)) changed = true;
          if (!isDefaultCat && cid != null && blockedCustomCatIds.add(cid)) {
            changed = true;
          }
        }
      }
    }

    final safeBookIds =
        booksById.keys.where((id) => !blockedBookIds.contains(id)).toList();
    final safeCustomCatIds = catsById.entries
        .where((e) =>
            (e.value['is_default'] as num?)?.toInt() != 1 &&
            !blockedCustomCatIds.contains(e.key))
        .map((e) => e.key)
        .toList();
    final safeExpenseIds =
        expsById.keys.where((id) => !blockedExpenseIds.contains(id)).toList();
    final safeInvestmentIds = prepared.investments
        .map((i) => (i['id'] as num).toInt())
        .where((id) => !blockedInvestmentIds.contains(id))
        .toList();

    // Build Union-Find connected components over safe entities:
    // Books <-> SafeExpenses <-> SafeCustomCategories
    final parentMap = <String, String>{};
    String find(String x) {
      parentMap.putIfAbsent(x, () => x);
      if (parentMap[x] != x) {
        parentMap[x] = find(parentMap[x]!);
      }
      return parentMap[x]!;
    }

    void union(String a, String b) {
      final ra = find(a);
      final rb = find(b);
      if (ra != rb) parentMap[rb] = ra;
    }

    for (final bid in safeBookIds) {
      find('B:$bid');
    }
    for (final cid in safeCustomCatIds) {
      find('C:$cid');
    }
    for (final eid in safeExpenseIds) {
      final e = expsById[eid]!;
      final ek = 'E:$eid';
      find(ek);
      union(ek, 'B:${(e['book_id'] as num).toInt()}');
      final int? cid = (e['category_id'] as num?)?.toInt();
      if (cid != null && safeCustomCatIds.contains(cid)) {
        union(ek, 'C:$cid');
      }
    }

    final groupedNodes = <String, List<String>>{};
    for (final node in parentMap.keys.toList()) {
      final root = find(node);
      groupedNodes.putIfAbsent(root, () => []).add(node);
    }

    final components = <GuestTransitionComponent>[];
    int idx = 1;
    for (final group in groupedNodes.values) {
      final compCustomCats = <GuestComponentCategorySpec>[];
      final compBooks = <GuestComponentBookSpec>[];
      final compExpenses = <GuestComponentExpenseSpec>[];
      final compDefaultCatIds = <int>{};

      for (final node in group) {
        if (node.startsWith('C:')) {
          final id = int.parse(node.substring(2));
          final row = catsById[id]!;
          final cid = (row['client_id']?.toString() ?? '').trim();
          final sid = resolvedServerId(MigrationEntityType.category, cid)!;
          compCustomCats.add(GuestComponentCategorySpec(
            localId: id,
            clientId: cid,
            serverId: sid,
            isCanonicalDefault: false,
            isLinkedExisting: false,
            normalizedName: (row['name']?.toString() ?? '').trim().toLowerCase(),
          ));
        } else if (node.startsWith('B:')) {
          final id = int.parse(node.substring(2));
          final row = booksById[id]!;
          final cid = (row['client_id']?.toString() ?? '').trim();
          final sid = resolvedServerId(MigrationEntityType.book, cid)!;
          compBooks.add(GuestComponentBookSpec(
            localId: id,
            clientId: cid,
            serverId: sid,
          ));
        } else if (node.startsWith('E:')) {
          final id = int.parse(node.substring(2));
          final row = expsById[id]!;
          final cid = (row['client_id']?.toString() ?? '').trim();
          final sid = resolvedServerId(MigrationEntityType.expense, cid)!;
          final int bid = (row['book_id'] as num).toInt();
          final int? catId = (row['category_id'] as num?)?.toInt();
          if (catId != null && !safeCustomCatIds.contains(catId)) {
            compDefaultCatIds.add(catId);
          }
          compExpenses.add(GuestComponentExpenseSpec(
            localId: id,
            clientId: cid,
            serverId: sid,
            guestBookId: bid,
            guestCategoryId: catId,
          ));
        }
      }

      final compDefaults = <GuestComponentCategorySpec>[];
      for (final defId in compDefaultCatIds) {
        final row = catsById[defId]!;
        final cid = (row['client_id']?.toString() ?? '').trim();
        final res =
            classification.resultsByKey[MigrationEntityKey(MigrationEntityType.category, cid)]!;
        compDefaults.add(GuestComponentCategorySpec(
          localId: defId,
          clientId: cid,
          serverId: res.serverId!,
          isCanonicalDefault: true,
          isLinkedExisting:
              res.disposition == ClassifiedDisposition.safeLinkedExisting,
          normalizedName: (row['name']?.toString() ?? '').trim().toLowerCase(),
        ));
      }

      components.add(GuestTransitionComponent(
        componentId: 'comp-${idx++}',
        canonicalDefaults: compDefaults,
        customCategories: compCustomCats,
        books: compBooks,
        expenses: compExpenses,
      ));
    }

    for (final invId in safeInvestmentIds) {
      final row = prepared.investments
          .firstWhere((r) => (r['id'] as num).toInt() == invId);
      final cid = (row['client_id']?.toString() ?? '').trim();
      final sid = resolvedServerId(MigrationEntityType.investment, cid)!;
      components.add(GuestTransitionComponent(
        componentId: 'inv-${idx++}',
        investments: [
          GuestComponentInvestmentSpec(localId: invId, clientId: cid, serverId: sid),
        ],
      ));
    }

    final bool hasHeld = blockedBookIds.isNotEmpty ||
        blockedCustomCatIds.isNotEmpty ||
        blockedExpenseIds.isNotEmpty ||
        blockedInvestmentIds.isNotEmpty ||
        prepared.categories.any((c) {
          final isDef = (c['is_default'] as num?)?.toInt() == 1;
          final cid = (c['client_id']?.toString() ?? '').trim();
          return isDef && !isKeySafe(MigrationEntityType.category, cid);
        });

    return (safeComponents: components, hasHeldOrBlockedItems: hasHeld);
  }
}
