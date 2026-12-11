enum MigrationEntityType {
  category('CATEGORY', 'categories'),
  book('BOOK', 'books'),
  expense('EXPENSE', 'expenses'),
  investment('INVESTMENT', 'investments');

  final String wireName;
  final String tableName;
  const MigrationEntityType(this.wireName, this.tableName);

  static MigrationEntityType? fromWire(String? raw) {
    final normalized = (raw ?? '').trim().toUpperCase();
    for (final val in MigrationEntityType.values) {
      if (val.wireName == normalized) return val;
    }
    return null;
  }
}

class MigrationEntityKey {
  final MigrationEntityType entityType;
  final String clientId;

  const MigrationEntityKey(this.entityType, this.clientId);

  String get storageKey => '${entityType.wireName}::$clientId';

  static MigrationEntityKey? fromStorageKey(String raw) {
    final idx = raw.indexOf('::');
    if (idx <= 0) return null;
    final type = MigrationEntityType.fromWire(raw.substring(0, idx));
    final cid = raw.substring(idx + 2).trim();
    if (type == null || cid.isEmpty) return null;
    return MigrationEntityKey(type, cid);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MigrationEntityKey &&
          entityType == other.entityType &&
          clientId == other.clientId;

  @override
  int get hashCode => Object.hash(entityType, clientId);

  @override
  String toString() => storageKey;
}

enum IdentityOrigin {
  originalGuest('ORIGINAL_GUEST'),
  regeneratedConflictCopy('REGENERATED_CONFLICT_COPY');

  final String wireName;
  const IdentityOrigin(this.wireName);

  static IdentityOrigin fromWire(String? raw) {
    for (final v in IdentityOrigin.values) {
      if (v.wireName == raw) return v;
    }
    return IdentityOrigin.originalGuest;
  }
}

enum SubmissionState {
  notSent('NOT_SENT'),
  sentInFlight('SENT_IN_FLIGHT'),
  serverConfirmedCreated('SERVER_CONFIRMED_CREATED'),
  serverConfirmedAlreadyExists('SERVER_CONFIRMED_ALREADY_EXISTS'),
  serverConfirmedLinked('SERVER_CONFIRMED_LINKED'),
  conflicted('CONFLICTED'),
  missingOrAnomaly('MISSING_OR_ANOMALY'),
  transitionedLocal('TRANSITIONED_LOCAL');

  final String wireName;
  const SubmissionState(this.wireName);

  static SubmissionState fromWire(String? raw) {
    for (final v in SubmissionState.values) {
      if (v.wireName == raw) return v;
    }
    return SubmissionState.notSent;
  }

  bool get isSubmittedOrAmbiguous =>
      this == SubmissionState.sentInFlight ||
      this == SubmissionState.serverConfirmedCreated ||
      this == SubmissionState.serverConfirmedAlreadyExists ||
      this == SubmissionState.conflicted ||
      this == SubmissionState.missingOrAnomaly;
}

enum MigrationStateValue {
  idle('idle'),
  inFlightHttp('in_flight_http'),
  needsRetry('needs_retry'),
  localTransitionFailed('local_transition_failed'),
  partialConflicts('partial_conflicts'),
  completed('completed');

  final String wireName;
  const MigrationStateValue(this.wireName);

  static MigrationStateValue fromWire(String? raw) {
    for (final v in MigrationStateValue.values) {
      if (v.wireName == raw) return v;
    }
    return MigrationStateValue.idle;
  }

  bool get isPending =>
      this == MigrationStateValue.inFlightHttp ||
      this == MigrationStateValue.needsRetry ||
      this == MigrationStateValue.localTransitionFailed ||
      this == MigrationStateValue.partialConflicts;
}

enum MigrationOutcomeValue {
  none('none'),
  migrated('migrated'),
  partiallyMigrated('partially_migrated'),
  discarded('discarded');

  final String wireName;
  const MigrationOutcomeValue(this.wireName);

  static MigrationOutcomeValue fromWire(String? raw) {
    for (final v in MigrationOutcomeValue.values) {
      if (v.wireName == raw) return v;
    }
    return MigrationOutcomeValue.none;
  }
}

class GuestMigrationSummary {
  final int booksCount;
  final int categoriesCount;
  final int customCategoriesCount;
  final int expensesCount;
  final int investmentsCount;
  final int totalIncomeMinor;
  final int totalExpensesMinor;
  final int netBalanceMinor;
  final int totalInvestmentsMinor;

  const GuestMigrationSummary({
    required this.booksCount,
    required this.categoriesCount,
    required this.customCategoriesCount,
    required this.expensesCount,
    required this.investmentsCount,
    required this.totalIncomeMinor,
    required this.totalExpensesMinor,
    required this.netBalanceMinor,
    required this.totalInvestmentsMinor,
  });

  double get totalIncome => totalIncomeMinor / 100.0;
  double get totalExpenses => totalExpensesMinor / 100.0;
  double get netBalance => netBalanceMinor / 100.0;
  double get totalInvestments => totalInvestmentsMinor / 100.0;

  /// Auto-seeded default categories alone do not count as user-created guest
  /// records that should prompt migration on first login.
  bool get hasMigratableData =>
      booksCount > 0 ||
      customCategoriesCount > 0 ||
      expensesCount > 0 ||
      investmentsCount > 0;
}

class GuestMigrationPreview {
  final GuestMigrationSummary summary;
  final List<Map<String, dynamic>> books;
  final List<Map<String, dynamic>> categories;
  final List<Map<String, dynamic>> expenses;
  final List<Map<String, dynamic>> investments;

  const GuestMigrationPreview({
    required this.summary,
    required this.books,
    required this.categories,
    required this.expenses,
    required this.investments,
  });
}

class GuestMigrationIntegrityException extends StateError {
  final String relation;
  final List<Map<String, dynamic>> violations;

  GuestMigrationIntegrityException({
    required this.relation,
    required String message,
    this.violations = const [],
  }) : super(message);
}

class GuestMigrationLocalConflictException extends StateError {
  final MigrationEntityType entityType;
  final String clientId;
  final int? serverId;

  GuestMigrationLocalConflictException({
    required this.entityType,
    required this.clientId,
    required String message,
    this.serverId,
  }) : super(message);
}

class GuestMigrationAmbiguousTargetException extends StateError {
  final MigrationEntityType entityType;
  final String clientId;
  final int? localId;

  GuestMigrationAmbiguousTargetException({
    required this.entityType,
    required this.clientId,
    this.localId,
    required String message,
  }) : super(message);
}

class MigrationProtocolException implements Exception {
  final String message;
  const MigrationProtocolException(this.message);
  @override
  String toString() => message;
}

class MigrationManifestEntry {
  final MigrationEntityType entityType;
  final int? localId;
  final String originalClientId;
  final String currentClientId;
  final IdentityOrigin identityOrigin;
  final SubmissionState submissionState;
  final int? resolvedServerId;
  final String? conflictReason;
  final String? replacesClientId;
  final String? expectedName;
  final bool isCanonicalDefault;

  const MigrationManifestEntry({
    required this.entityType,
    required this.localId,
    required this.originalClientId,
    required this.currentClientId,
    required this.identityOrigin,
    required this.submissionState,
    this.resolvedServerId,
    this.conflictReason,
    this.replacesClientId,
    this.expectedName,
    this.isCanonicalDefault = false,
  });

  MigrationEntityKey get key => MigrationEntityKey(entityType, currentClientId);

  MigrationManifestEntry copyWith({
    int? localId,
    String? originalClientId,
    String? currentClientId,
    IdentityOrigin? identityOrigin,
    SubmissionState? submissionState,
    int? resolvedServerId,
    bool clearResolvedServerId = false,
    String? conflictReason,
    bool clearConflictReason = false,
    String? replacesClientId,
    String? expectedName,
    bool? isCanonicalDefault,
  }) {
    return MigrationManifestEntry(
      entityType: entityType,
      localId: localId ?? this.localId,
      originalClientId: originalClientId ?? this.originalClientId,
      currentClientId: currentClientId ?? this.currentClientId,
      identityOrigin: identityOrigin ?? this.identityOrigin,
      submissionState: submissionState ?? this.submissionState,
      resolvedServerId:
          clearResolvedServerId ? null : (resolvedServerId ?? this.resolvedServerId),
      conflictReason:
          clearConflictReason ? null : (conflictReason ?? this.conflictReason),
      replacesClientId: replacesClientId ?? this.replacesClientId,
      expectedName: expectedName ?? this.expectedName,
      isCanonicalDefault: isCanonicalDefault ?? this.isCanonicalDefault,
    );
  }

  Map<String, dynamic> toJson() => {
        'entityType': entityType.wireName,
        'localId': localId,
        'originalClientId': originalClientId,
        'currentClientId': currentClientId,
        'identityOrigin': identityOrigin.wireName,
        'submissionState': submissionState.wireName,
        'resolvedServerId': resolvedServerId,
        'conflictReason': conflictReason,
        'replacesClientId': replacesClientId,
        'expectedName': expectedName,
        'isCanonicalDefault': isCanonicalDefault,
      };

  static MigrationManifestEntry? fromJson(Map<String, dynamic> map) {
    final type = MigrationEntityType.fromWire(map['entityType']?.toString());
    final orig = (map['originalClientId']?.toString() ?? '').trim();
    final curr = (map['currentClientId']?.toString() ?? '').trim();
    if (type == null || orig.isEmpty || curr.isEmpty) return null;
    return MigrationManifestEntry(
      entityType: type,
      localId: (map['localId'] as num?)?.toInt(),
      originalClientId: orig,
      currentClientId: curr,
      identityOrigin: IdentityOrigin.fromWire(map['identityOrigin']?.toString()),
      submissionState: SubmissionState.fromWire(map['submissionState']?.toString()),
      resolvedServerId: (map['resolvedServerId'] as num?)?.toInt(),
      conflictReason: map['conflictReason']?.toString(),
      replacesClientId: map['replacesClientId']?.toString(),
      expectedName: map['expectedName']?.toString(),
      isCanonicalDefault: map['isCanonicalDefault'] == true,
    );
  }
}

class SupersededLineageRecord {
  final String originalSubmittedClientId;
  final List<String> historicalSubmittedClientIds;
  final List<String> reasons;
  final String updatedAt;

  const SupersededLineageRecord({
    required this.originalSubmittedClientId,
    required this.historicalSubmittedClientIds,
    required this.reasons,
    required this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
        'originalSubmittedClientId': originalSubmittedClientId,
        'historicalSubmittedClientIds': historicalSubmittedClientIds,
        'reasons': reasons,
        'updatedAt': updatedAt,
      };

  static SupersededLineageRecord? fromJson(Map<String, dynamic> map) {
    final orig = (map['originalSubmittedClientId']?.toString() ?? '').trim();
    if (orig.isEmpty) return null;
    final historyRaw = map['historicalSubmittedClientIds'];
    final reasonsRaw = map['reasons'];
    final history = <String>[];
    if (historyRaw is List) {
      for (final h in historyRaw) {
        final s = h.toString().trim();
        if (s.isNotEmpty && !history.contains(s)) history.add(s);
      }
    }
    final reasons = <String>[];
    if (reasonsRaw is List) {
      for (final r in reasonsRaw) {
        final s = r.toString().trim();
        if (s.isNotEmpty && !reasons.contains(s)) reasons.add(s);
      }
    }
    return SupersededLineageRecord(
      originalSubmittedClientId: orig,
      historicalSubmittedClientIds: history,
      reasons: reasons,
      updatedAt: map['updatedAt']?.toString() ?? '',
    );
  }
}

class LastResponseItemRecord {
  final int serverId;
  final String status;

  const LastResponseItemRecord({
    required this.serverId,
    required this.status,
  });

  Map<String, dynamic> toJson() => {
        'serverId': serverId,
        'status': status,
      };

  static LastResponseItemRecord? fromJson(Map<String, dynamic> map) {
    final sid = (map['serverId'] as num?)?.toInt();
    final st = (map['status']?.toString() ?? '').trim();
    if (sid == null || sid <= 0 || st.isEmpty) return null;
    return LastResponseItemRecord(serverId: sid, status: st);
  }
}

class MigrationLastResponse {
  final int attemptSeq;
  final String receivedAt;
  final Map<MigrationEntityKey, LastResponseItemRecord> itemsByKey;

  const MigrationLastResponse({
    required this.attemptSeq,
    required this.receivedAt,
    required this.itemsByKey,
  });

  Map<String, dynamic> toJson() => {
        'attemptSeq': attemptSeq,
        'receivedAt': receivedAt,
        'itemsByKey': {
          for (final e in itemsByKey.entries) e.key.storageKey: e.value.toJson(),
        },
      };

  static MigrationLastResponse? fromJson(Map<String, dynamic>? map) {
    if (map == null) return null;
    final items = <MigrationEntityKey, LastResponseItemRecord>{};
    final rawItems = map['itemsByKey'];
    if (rawItems is Map) {
      for (final entry in rawItems.entries) {
        final key = MigrationEntityKey.fromStorageKey(entry.key.toString());
        if (key != null && entry.value is Map) {
          final parsed = LastResponseItemRecord.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
          if (parsed != null) items[key] = parsed;
        }
      }
    }
    return MigrationLastResponse(
      attemptSeq: (map['attemptSeq'] as num?)?.toInt() ?? 0,
      receivedAt: map['receivedAt']?.toString() ?? '',
      itemsByKey: items,
    );
  }
}

class MigrationManifest {
  final int version;
  final int targetUserId;
  final String targetEmail;
  int attemptSeq;
  final Map<MigrationEntityKey, MigrationManifestEntry> entries;
  final Map<MigrationEntityKey, SupersededLineageRecord> supersededLineage;
  MigrationLastResponse? lastResponse;

  MigrationManifest({
    this.version = 1,
    required this.targetUserId,
    required this.targetEmail,
    this.attemptSeq = 0,
    Map<MigrationEntityKey, MigrationManifestEntry>? entries,
    Map<MigrationEntityKey, SupersededLineageRecord>? supersededLineage,
    this.lastResponse,
  })  : entries = entries ?? {},
        supersededLineage = supersededLineage ?? {};

  Map<String, dynamic> toJson() => {
        'version': version,
        'targetUserId': targetUserId,
        'targetEmail': targetEmail,
        'attemptSeq': attemptSeq,
        'entries': {
          for (final e in entries.entries) e.key.storageKey: e.value.toJson(),
        },
        'supersededLineage': {
          for (final e in supersededLineage.entries)
            e.key.storageKey: e.value.toJson(),
        },
        'lastResponse': lastResponse?.toJson(),
      };

  static MigrationManifest? fromJson(Map<String, dynamic>? map) {
    if (map == null) return null;
    final uid = (map['targetUserId'] as num?)?.toInt();
    if (uid == null || uid <= 0) return null;
    final email = (map['targetEmail']?.toString() ?? '').trim();

    final parsedEntries = <MigrationEntityKey, MigrationManifestEntry>{};
    final rawEntries = map['entries'];
    if (rawEntries is Map) {
      for (final e in rawEntries.entries) {
        final k = MigrationEntityKey.fromStorageKey(e.key.toString());
        if (k != null && e.value is Map) {
          final parsed = MigrationManifestEntry.fromJson(
            Map<String, dynamic>.from(e.value as Map),
          );
          if (parsed != null) parsedEntries[k] = parsed;
        }
      }
    }

    final parsedLineage = <MigrationEntityKey, SupersededLineageRecord>{};
    final rawLineage = map['supersededLineage'];
    if (rawLineage is Map) {
      for (final e in rawLineage.entries) {
        final k = MigrationEntityKey.fromStorageKey(e.key.toString());
        if (k != null && e.value is Map) {
          final parsed = SupersededLineageRecord.fromJson(
            Map<String, dynamic>.from(e.value as Map),
          );
          if (parsed != null) parsedLineage[k] = parsed;
        }
      }
    }

    final rawLast = map['lastResponse'];
    return MigrationManifest(
      version: (map['version'] as num?)?.toInt() ?? 1,
      targetUserId: uid,
      targetEmail: email,
      attemptSeq: (map['attemptSeq'] as num?)?.toInt() ?? 0,
      entries: parsedEntries,
      supersededLineage: parsedLineage,
      lastResponse: rawLast is Map
          ? MigrationLastResponse.fromJson(Map<String, dynamic>.from(rawLast))
          : null,
    );
  }
}

class MigrationCheckpoint {
  final MigrationStateValue state;
  final MigrationOutcomeValue outcome;
  final int? targetUserId;
  final String? targetEmail;
  final bool hadCommittedRecords;
  final MigrationManifest? manifest;
  final String? updatedAt;

  const MigrationCheckpoint({
    required this.state,
    required this.outcome,
    this.targetUserId,
    this.targetEmail,
    this.hadCommittedRecords = false,
    this.manifest,
    this.updatedAt,
  });

  bool get isPending => state.isPending;

  bool isBoundToUser(int userId) =>
      targetUserId != null && targetUserId! > 0 && targetUserId == userId;

  bool isCrossAccountConflictFor(int userId) =>
      isPending &&
      targetUserId != null &&
      targetUserId! > 0 &&
      targetUserId != userId;
}

class ConflictTargetRef {
  final MigrationEntityType entityType;
  final int? localId;
  final String clientId;

  const ConflictTargetRef({
    required this.entityType,
    this.localId,
    required this.clientId,
  });
}

class ConflictResolutionResult {
  final bool alreadyResolved;
  final int? localId;
  final String? resolvedClientId;

  const ConflictResolutionResult({
    required this.alreadyResolved,
    this.localId,
    this.resolvedClientId,
  });
}

class MigrationComponentFailure {
  final String componentId;
  final Object error;

  const MigrationComponentFailure({
    required this.componentId,
    required this.error,
  });
}

class ApplyGuestMigrationComponentsResult {
  final int committedComponentsCount;
  final int transitionedCategoriesCount;
  final int transitionedBooksCount;
  final int transitionedExpensesCount;
  final int transitionedInvestmentsCount;
  final List<MigrationComponentFailure> failures;

  const ApplyGuestMigrationComponentsResult({
    required this.committedComponentsCount,
    required this.transitionedCategoriesCount,
    required this.transitionedBooksCount,
    required this.transitionedExpensesCount,
    required this.transitionedInvestmentsCount,
    required this.failures,
  });

  bool get hasFailures => failures.isNotEmpty;
}
