import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:expense_tracker/constant.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:expense_tracker/services/money_utils.dart';

bool _isValidBasicAuthHeader(String basicAuth) {
  final trimmed = basicAuth.trim();
  if (!trimmed.startsWith('Basic ')) return false;
  final encoded = trimmed.substring(6).trim();
  return encoded.isNotEmpty && encoded != 'Og==';
}

bool _canSyncToCloud(String basicAuth, {String? ownerScope}) {
  if (SyncEngine.isMigrationHoldActive || SyncEngine.isDrainingStalledOperations) {
    return false;
  }
  final session = AuthSessionService.instance;
  if (session.isGuest) return false;
  final scope = ownerScope?.trim();
  if (scope == AuthSessionService.guestOwnerScope ||
      scope == AuthSessionService.legacyUnresolvedScope) {
    return false;
  }
  if (!_isValidBasicAuthHeader(basicAuth)) return false;
  if (session.isAuthenticated) return true;
  return DatabaseHelper.allowsUninitializedTestingFallback;
}

class MigrationLockActiveException implements Exception {
  final String message;
  const MigrationLockActiveException([
    this.message = 'Guest data migration is currently in progress. Please wait a moment and try again.',
  ]);
  @override
  String toString() => message;
}

class MigrationSyncBusyException implements Exception {
  final String message;
  final List<ActiveOperationSnapshot> stalledOperations;
  const MigrationSyncBusyException(
    this.message, {
    this.stalledOperations = const [],
  });
  @override
  String toString() => message;
}

class ActiveOperationSnapshot {
  final int operationId;
  final String operationType;
  final String ownerScope;
  final DateTime startedAt;
  final String stage;
  final bool isStalled;

  const ActiveOperationSnapshot({
    required this.operationId,
    required this.operationType,
    required this.ownerScope,
    required this.startedAt,
    required this.stage,
    required this.isStalled,
  });

  Duration elapsedSince(DateTime now) => now.difference(startedAt);
}

class _ActiveOperationInfo {
  final int operationId;
  final String operationType;
  final String ownerScope;
  final DateTime startedAt;
  final Completer<void> completer;
  String stage;
  bool isStalled = false;

  _ActiveOperationInfo({
    required this.operationId,
    required this.operationType,
    required this.ownerScope,
    required this.startedAt,
    required this.completer,
    required this.stage,
  });

  ActiveOperationSnapshot toSnapshot() => ActiveOperationSnapshot(
        operationId: operationId,
        operationType: operationType,
        ownerScope: ownerScope,
        startedAt: startedAt,
        stage: stage,
        isStalled: isStalled,
      );
}

class DataOpPermit {
  final _ActiveOperationInfo _info;
  final int epoch;
  bool _released = false;

  DataOpPermit._(this._info, this.epoch);

  int get operationId => _info.operationId;
  String get stage => _info.stage;
  bool get isReleased => _released;

  void setStage(String nextStage) {
    if (!_released) {
      _info.stage = nextStage;
    }
  }

  bool get isStillCurrent =>
      !_released &&
      !SyncEngine._migrationHoldActive &&
      !SyncEngine._drainingStalledOperations &&
      epoch == SyncEngine._migrationEpoch;

  bool canProceedWithCloudOrPostHttpWrite(String basicAuth, {String? ownerScope}) {
    return isStillCurrent && _canSyncToCloud(basicAuth, ownerScope: ownerScope);
  }

  void release() {
    if (_released) return;
    _released = true;
    SyncEngine._releaseDataOperation(this);
  }
}

Future<T> _runGuardedWrite<T>(
  String operationType,
  String? ownerScope,
  Future<T> Function(DataOpPermit permit) action,
) {
  return SyncEngine.runGuardedDataOperation(
    operationType: operationType,
    ownerScope: ownerScope,
    action: action,
  );
}

String? _resolveActiveSyncScope() {
  final session = AuthSessionService.instance;
  if (session.isAuthenticated) return session.activeOwnerScope;
  if (session.isGuest) return AuthSessionService.guestOwnerScope;
  if (DatabaseHelper.allowsUninitializedTestingFallback) {
    return AuthSessionService.unscopedDefaultScope;
  }
  return null;
}

/// Recoverable synchronization conflict surfaced when a server record's ID
/// collides with another local owner scope (e.g. `legacy_unresolved`).
class SyncConflict {
  final String tableName;
  final int serverId;
  final String existingOwnerScope;
  final String attemptedOwnerScope;
  final String message;

  const SyncConflict({
    required this.tableName,
    required this.serverId,
    required this.existingOwnerScope,
    required this.attemptedOwnerScope,
    required this.message,
  });

  factory SyncConflict.fromException(ServerIdScopeConflictException e) {
    return SyncConflict(
      tableName: e.tableName,
      serverId: e.serverId,
      existingOwnerScope: e.existingOwnerScope,
      attemptedOwnerScope: e.attemptedOwnerScope,
      message: e.message,
    );
  }
}

class _CapturedSyncSession {
  final String ownerScope;
  final String basicAuth;
  final bool startedAuthenticated;
  final int capturedEpoch;

  const _CapturedSyncSession({
    required this.ownerScope,
    required this.basicAuth,
    required this.startedAuthenticated,
    required this.capturedEpoch,
  });

  bool get isStillActive {
    if (SyncEngine.isMigrationHoldActive ||
        SyncEngine.isDrainingStalledOperations ||
        capturedEpoch != SyncEngine._migrationEpoch) {
      return false;
    }
    if (ownerScope == AuthSessionService.guestOwnerScope ||
        ownerScope == AuthSessionService.legacyUnresolvedScope) {
      return false;
    }
    final session = AuthSessionService.instance;
    if (session.isGuest) return false;
    if (startedAuthenticated) {
      return session.isAuthenticated && session.activeOwnerScope == ownerScope;
    }
    return DatabaseHelper.allowsUninitializedTestingFallback &&
        session.isUninitialized;
  }
}

void _handleScopeConflict(
  ServerIdScopeConflictException e, {
  void Function(SyncConflict)? onConflict,
}) {
  final conflict = SyncConflict.fromException(e);
  debugPrint('Sync scope conflict preserved safely: ${conflict.message}');
  if (onConflict != null) {
    onConflict(conflict);
  } else {
    SyncEngine.recordConflict(conflict);
  }
}

enum DataChangeEvent {
  expenseAdded,
  expenseUpdated,
  expenseDeleted,
  bookAdded,
  bookUpdated,
  bookArchived,
  bookRestored,
  bookDeleted,
  investmentAdded,
  investmentUpdated,
  investmentDeleted,
  syncCompleted,
  categoryAdded,
  categoryUpdated,
  categoryDeleted,
}

class DatabaseChangeEvent {
  final DataChangeEvent type;
  final String? bookId;
  final String? expenseId;
  final String? categoryId;

  const DatabaseChangeEvent({
    required this.type,
    this.bookId,
    this.expenseId,
    this.categoryId,
  });
}

class AppDataEvents {
  static final StreamController<DatabaseChangeEvent> _controller =
      StreamController<DatabaseChangeEvent>.broadcast();

  static Stream<DatabaseChangeEvent> get stream => _controller.stream;

  static void notify(DatabaseChangeEvent event) {
    if (!_controller.isClosed) {
      _controller.add(event);
    }
  }
}

class BookRepository {
  final DatabaseHelper dbHelper = DatabaseHelper.instance;
  final http.Client client;

  BookRepository({http.Client? client}) : client = client ?? http.Client();

  Future<List<Map<String, dynamic>>> getBooks({required int archived}) async {
    return await dbHelper.getLocalBooks(archived: archived);
  }

  Future<List<Map<String, dynamic>>> searchBooks(String query, int archived) async {
    return await dbHelper.searchLocalBooks(query, archived);
  }

  Future<void> addBook(String name, String subtitle, String basicAuth) async {
    await addBookReturningId(name, subtitle, basicAuth);
  }

  Future<int> addBookReturningId(
      String name, String subtitle, String basicAuth) async {
    final nowStr = DateTime.now().toIso8601String();
    final capturedScope = _resolveActiveSyncScope();
    final clientId = DatabaseHelper.generateUuidV4();

    return await _runGuardedWrite('BookRepository.addBook', capturedScope, (permit) async {
      permit.setStage('local_sqlite_write');
      // 1. Save SQLite local
      final Map<String, dynamic> row = {
        'client_id': clientId,
        'name': name,
        'subtitle': subtitle,
        'archived': 0,
        'created_at': nowStr,
        'updated_at': nowStr,
        'synced': 0,
      };

      final localId = await dbHelper.insertLocalBook(row, ownerScope: capturedScope);
      AppDataEvents.notify(DatabaseChangeEvent(
        type: DataChangeEvent.bookAdded,
        bookId: localId.toString(),
      ));

      permit.setStage('connectivity_check');
      // 2. Call API if authenticated and online (never in Guest Mode)
      if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
        return localId;
      }
      if (await ConnectivityService.isOnline()) {
        if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
          return localId;
        }
        try {
          permit.setStage('http_request');
          final url = Uri.parse("${bookUrl}create");
          final res = await client.post(
            url,
            headers: {'Authorization': basicAuth, 'Content-Type': 'application/json'},
            body: jsonEncode({
              'clientId': clientId,
              'name': name,
              'subtitle': subtitle,
            }),
          ).timeout(const Duration(seconds: 15));
          if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
            return localId;
          }
          permit.setStage('post_http_sqlite_write');
          if (res.statusCode == 200 || res.statusCode == 201) {
            final data = safeJsonDecode(res.body);
            if (data is Map<String, dynamic>) {
              final serverId = (data['id'] as num?)?.toInt();
              if (serverId != null) {
                try {
                  await dbHelper.updateSyncStatus(
                    'books',
                    localId,
                    serverId,
                    updatedAt: data['updatedAt'] ?? data['updated_at'] ?? nowStr,
                    ownerScope: capturedScope,
                  );
                } on ServerIdScopeConflictException catch (conflict) {
                  _handleScopeConflict(conflict);
                }
              }
            }
          } else {
            await dbHelper.updateLocalBook(localId, {'synced': 2}, ownerScope: capturedScope);
          }
        } catch (e) {
          debugPrint("API Book create failed (offline mode): $e");
          if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
            permit.setStage('post_http_sqlite_write');
            await dbHelper.updateLocalBook(localId, {'synced': 2}, ownerScope: capturedScope);
          }
        }
      }
      return localId;
    });
  }

  Future<void> updateBook(String id, String name, String subtitle, String basicAuth) async {
    final nowStr = DateTime.now().toIso8601String();
    final localId = int.parse(id);
    final activeScope = _resolveActiveSyncScope();

    await _runGuardedWrite('BookRepository.updateBook', activeScope, (permit) async {
      permit.setStage('local_sqlite_read');
      // Fetch local book to verify ownership and server id
      final localBook = await dbHelper.getLocalBookById(localId);
      if (localBook == null) return;
      final serverId = localBook['server_id'];
      final bookScope = localBook['owner_scope']?.toString();

      permit.setStage('local_sqlite_write');
      // 1. Update SQLite local
      final Map<String, dynamic> row = {
        'name': name,
        'subtitle': subtitle,
        'updated_at': nowStr,
        'synced': 0,
      };
      await dbHelper.updateLocalBook(localId, row, ownerScope: bookScope);
      AppDataEvents.notify(DatabaseChangeEvent(
        type: DataChangeEvent.bookUpdated,
        bookId: id,
      ));

      permit.setStage('connectivity_check');
      // 2. Call API if authenticated and online
      if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope) ||
          serverId == null) {
        return;
      }
      if (await ConnectivityService.isOnline()) {
        if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope)) {
          return;
        }
        try {
          permit.setStage('http_request');
          final url = Uri.parse("${bookUrl}edit/$serverId");
          final res = await client.put(
            url,
            headers: {'Authorization': basicAuth, 'Content-Type': 'application/json'},
            body: jsonEncode({'name': name, 'subtitle': subtitle}),
          ).timeout(const Duration(seconds: 15));
          if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope)) {
            return;
          }
          if (res.statusCode == 200 || res.statusCode == 201) {
            final data = safeJsonDecode(res.body);
            if (data is Map<String, dynamic>) {
              permit.setStage('post_http_sqlite_write');
              await dbHelper.updateSyncStatus(
                'books',
                localId,
                serverId,
                updatedAt: data['updatedAt'] ?? data['updated_at'] ?? nowStr,
                ownerScope: bookScope,
              );
            }
          }
        } catch (e) {
          debugPrint("API Book edit failed: $e");
        }
      }
    });
  }

  Future<void> archiveBook(String id, String basicAuth) async {
    final nowStr = DateTime.now().toIso8601String();
    final localId = int.parse(id);
    final activeScope = _resolveActiveSyncScope();

    await _runGuardedWrite('BookRepository.archiveBook', activeScope, (permit) async {
      permit.setStage('local_sqlite_read');
      final localBook = await dbHelper.getLocalBookById(localId);
      if (localBook == null) return;
      final serverId = localBook['server_id'];
      final bookScope = localBook['owner_scope']?.toString();

      permit.setStage('local_sqlite_write');
      // 1. SQLite local
      await dbHelper.updateLocalBook(localId, {
        'archived': 1,
        'updated_at': nowStr,
        'synced': 0,
      }, ownerScope: bookScope);
      AppDataEvents.notify(DatabaseChangeEvent(
        type: DataChangeEvent.bookArchived,
        bookId: id,
      ));

      permit.setStage('connectivity_check');
      // 2. Call API
      if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope) ||
          serverId == null) {
        return;
      }
      if (await ConnectivityService.isOnline()) {
        if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope)) {
          return;
        }
        try {
          permit.setStage('http_request');
          final url = Uri.parse("${bookUrl}archive/$serverId");
          final res = await client.patch(url, headers: {'Authorization': basicAuth}).timeout(const Duration(seconds: 15));
          if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope)) {
            return;
          }
          if (res.statusCode == 200) {
            permit.setStage('post_http_sqlite_write');
            await dbHelper.updateSyncStatus('books', localId, serverId, updatedAt: nowStr, ownerScope: bookScope);
          }
        } catch (e) {
          debugPrint("API Book archive failed: $e");
        }
      }
    });
  }

  Future<void> restoreBook(String id, String basicAuth) async {
    final nowStr = DateTime.now().toIso8601String();
    final localId = int.parse(id);
    final activeScope = _resolveActiveSyncScope();

    await _runGuardedWrite('BookRepository.restoreBook', activeScope, (permit) async {
      permit.setStage('local_sqlite_read');
      final localBook = await dbHelper.getLocalBookById(localId);
      if (localBook == null) return;
      final serverId = localBook['server_id'];
      final bookScope = localBook['owner_scope']?.toString();

      permit.setStage('local_sqlite_write');
      // 1. SQLite local
      await dbHelper.updateLocalBook(localId, {
        'archived': 0,
        'updated_at': nowStr,
        'synced': 0,
      }, ownerScope: bookScope);
      AppDataEvents.notify(DatabaseChangeEvent(
        type: DataChangeEvent.bookRestored,
        bookId: id,
      ));

      permit.setStage('connectivity_check');
      // 2. Call API
      if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope) ||
          serverId == null) {
        return;
      }
      if (await ConnectivityService.isOnline()) {
        if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope)) {
          return;
        }
        try {
          permit.setStage('http_request');
          final url = Uri.parse("${bookUrl}restore/$serverId");
          final res = await client.patch(url, headers: {'Authorization': basicAuth}).timeout(const Duration(seconds: 15));
          if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope)) {
            return;
          }
          if (res.statusCode == 200) {
            permit.setStage('post_http_sqlite_write');
            await dbHelper.updateSyncStatus('books', localId, serverId, updatedAt: nowStr, ownerScope: bookScope);
          }
        } catch (e) {
          debugPrint("API Book restore failed: $e");
        }
      }
    });
  }

  Future<bool> deleteBook(String id, String basicAuth) async {
    final localId = int.parse(id);
    final activeScope = _resolveActiveSyncScope();

    return await _runGuardedWrite('BookRepository.deleteBook', activeScope, (permit) async {
      permit.setStage('local_sqlite_read');
      final localBook = await dbHelper.getLocalBookById(localId);
      if (localBook == null) return true;
      final serverId = localBook['server_id'];
      final bookScope = localBook['owner_scope']?.toString();
      final bookClientId = localBook['client_id']?.toString();
      final bool canSync =
          permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope);

      bool cloudDeleted = false;

      permit.setStage('local_sqlite_write');
      // 1. If it had server ID and belongs to a cloud-syncable scope, persist pending delete BEFORE deleting local book
      if (serverId != null && canSync) {
        await dbHelper.logPendingDelete(
          'books',
          serverId,
          ownerScope: bookScope,
          clientId: bookClientId,
        );

        // 2. SQLite local delete (removes local book and its child expenses)
        await dbHelper.deleteLocalBook(localId, ownerScope: bookScope);

        permit.setStage('connectivity_check');
        // 3. Attempt cloud deletion if online
        if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope) &&
            await ConnectivityService.isOnline()) {
          if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope)) {
            try {
              permit.setStage('http_request');
              final url = Uri.parse("${bookUrl}delete/$serverId");
              final res = await client.delete(url, headers: {'Authorization': basicAuth}).timeout(const Duration(seconds: 15));
              if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: bookScope)) {
                return cloudDeleted;
              }
              if (res.statusCode == 200 || res.statusCode == 204 || res.statusCode == 404) {
                cloudDeleted = true;
                permit.setStage('post_http_sqlite_write');
                final pending = await dbHelper.getPendingDeletes(ownerScope: bookScope);
                final row = pending.where((p) => p['table_name'] == 'books' && p['server_id'] == serverId).firstOrNull;
                if (row != null) {
                  await dbHelper.removePendingSync(row['id'], ownerScope: bookScope);
                }
              }
            } catch (e) {
              debugPrint("API Book delete failed: $e");
            }
          }
        }
      } else {
        // Local-only / Guest Mode: no backend record exists, delete local book without enqueueing pending_sync
        await dbHelper.deleteLocalBook(localId, ownerScope: bookScope);
        cloudDeleted = true;
      }

      AppDataEvents.notify(DatabaseChangeEvent(
        type: DataChangeEvent.bookDeleted,
        bookId: id,
      ));

      return cloudDeleted;
    });
  }

  Future<int> getPendingDeletionsCount() async {
    final pending = await dbHelper.getPendingDeletes();
    return pending.where((p) => p['table_name'] == 'books').length;
  }

  Future<void> syncBooks(
    String basicAuth, {
    String? ownerScope,
    bool Function()? shouldAbort,
    void Function(SyncConflict)? onConflict,
  }) async {
    final activeScope = ownerScope ?? _resolveActiveSyncScope();
    await SyncEngine.runGuardedDataOperation<void>(
      operationType: 'BookRepository.syncBooks',
      ownerScope: activeScope,
      action: (permit) async {
        bool isAborted() =>
            (shouldAbort?.call() ?? false) || !permit.isStillCurrent;
        if (!_canSyncToCloud(basicAuth, ownerScope: activeScope)) return;
        if (isAborted()) return;

        // A. Flush pending deletes
        permit.setStage('sync_books_pending_deletes');
        final pending = await dbHelper.getPendingDeletes(ownerScope: activeScope);
        for (final p in pending) {
          if (isAborted()) return;
          if (p['table_name'] != 'books') continue;
          final serverId = p['server_id'];
          try {
            final url = Uri.parse("${bookUrl}delete/$serverId");
            final res = await client
                .delete(url, headers: {'Authorization': basicAuth})
                .timeout(const Duration(seconds: 15));
            if (isAborted()) return;
            if (res.statusCode == 200 || res.statusCode == 204 || res.statusCode == 404) {
              await dbHelper.removePendingSync(p['id'], ownerScope: activeScope);
            }
          } catch (_) {}
        }

        if (isAborted()) return;

        // B. Get elements from Server
        permit.setStage('sync_books_read_all');
        List<dynamic> serverBooks = [];
        try {
          final activeRes = await client
              .get(Uri.parse("${bookUrl}readAll"), headers: {'Authorization': basicAuth})
              .timeout(const Duration(seconds: 15));
          if (isAborted()) return;
          if (activeRes.statusCode == 200) {
            final decoded = safeJsonDecode(activeRes.body);
            if (decoded is List) {
              serverBooks.addAll(decoded);
            }
          }
          if (isAborted()) return;
          final archRes = await client
              .get(Uri.parse("${bookUrl}readAllArchived"), headers: {'Authorization': basicAuth})
              .timeout(const Duration(seconds: 15));
          if (isAborted()) return;
          if (archRes.statusCode == 200) {
            final decoded = safeJsonDecode(archRes.body);
            if (decoded is List) {
              serverBooks.addAll(decoded);
            }
          }
        } catch (e) {
          debugPrint("Failed to load server books during sync: $e");
          return;
        }

        if (isAborted()) return;

        // C. Get elements from SQLite within activeScope
        final localBooksActive = await dbHelper.getLocalBooks(archived: 0, ownerScope: activeScope);
        final localBooksArch = await dbHelper.getLocalBooks(archived: 1, ownerScope: activeScope);
        final localBooks = [...localBooksActive, ...localBooksArch];
        final seenServerIds = <int>{};

        // D. Process server books
        for (final sb in serverBooks) {
          if (isAborted()) return;
          if (sb is! Map<String, dynamic>) continue;
          final int? serverId = (sb['id'] as num?)?.toInt();
          if (serverId == null || !seenServerIds.add(serverId)) continue;

          final serverClientId = (sb['clientId'] ?? sb['client_id'])?.toString().trim();
          final name = sb['name']?.toString() ?? "";
          final subtitle = sb['subtitle']?.toString() ?? "";
          final isArchived = (sb['archived'] == true) ? 1 : 0;
          final serverUpdatedAt = sb['updatedAt'] ?? sb['updated_at'] ?? DateTime.now().toIso8601String();

          // Identify strictly by server_id first, then by stable client_id (never name/subtitle).
          int matchIndex = localBooks.indexWhere((lb) => lb['server_id'] == serverId);
          bool matchedByClientId = false;
          if (matchIndex == -1 && serverClientId != null && serverClientId.isNotEmpty) {
            matchIndex = localBooks.indexWhere(
              (lb) => (lb['client_id']?.toString().trim() ?? '') == serverClientId,
            );
            matchedByClientId = matchIndex != -1;
          }

          if (matchIndex != -1) {
            final lb = localBooks[matchIndex];
            if (matchedByClientId && lb['server_id'] == null) {
              if (isAborted()) return;
              try {
                await dbHelper.updateSyncStatus(
                  'books',
                  lb['id'] as int,
                  serverId,
                  updatedAt: serverUpdatedAt,
                  ownerScope: activeScope,
                );
              } on ServerIdScopeConflictException catch (conflict) {
                _handleScopeConflict(conflict, onConflict: onConflict);
                continue;
              }
            }
            if (lb['synced'] == 1) {
              if (isAborted()) return;
              await dbHelper.updateLocalBook(lb['id'] as int, {
                'name': name,
                'subtitle': subtitle,
                'archived': isArchived,
                'updated_at': serverUpdatedAt,
                'synced': 1,
              }, ownerScope: activeScope);
            } else if (lb['synced'] == 0) {
              if (isAborted()) return;
              try {
                final res = await client
                    .put(
                      Uri.parse("${bookUrl}edit/$serverId"),
                      headers: {'Authorization': basicAuth, 'Content-Type': 'application/json'},
                      body: jsonEncode({'name': lb['name'], 'subtitle': lb['subtitle']}),
                    )
                    .timeout(const Duration(seconds: 15));
                if (isAborted()) return;
                if (res.statusCode == 200 || res.statusCode == 201) {
                  try {
                    await dbHelper.updateSyncStatus('books', lb['id'] as int, serverId, ownerScope: activeScope);
                  } on ServerIdScopeConflictException catch (conflict) {
                    _handleScopeConflict(conflict, onConflict: onConflict);
                  }
                }
              } catch (_) {}
            }
          } else {
            final isDeletedLocally = pending.any((p) => p['table_name'] == 'books' && p['server_id'] == serverId);
            if (!isDeletedLocally) {
              if (isAborted()) return;
              try {
                final Map<String, dynamic> insertRow = {
                  'server_id': serverId,
                  'name': name,
                  'subtitle': subtitle,
                  'archived': isArchived,
                  'created_at': sb['createdAt'] ?? sb['created_at'] ?? DateTime.now().toIso8601String(),
                  'updated_at': serverUpdatedAt,
                  'synced': 1,
                };
                if (serverClientId != null && serverClientId.isNotEmpty) {
                  insertRow['client_id'] = serverClientId;
                }
                await dbHelper.insertLocalBook(insertRow, ownerScope: activeScope);
              } on ServerIdScopeConflictException catch (conflict) {
                _handleScopeConflict(conflict, onConflict: onConflict);
              }
            }
          }
        }

        if (isAborted()) return;

        // E. Upload local-only books (created offline)
        permit.setStage('sync_books_upload');
        final unsynced = await dbHelper.getUnsyncedRecords('books', ownerScope: activeScope);
        for (final book in unsynced) {
          if (isAborted()) return;
          if (book['server_id'] != null) continue;
          final bookRowScope = book['owner_scope']?.toString();
          if (bookRowScope == AuthSessionService.guestOwnerScope ||
              bookRowScope == AuthSessionService.legacyUnresolvedScope) {
            continue;
          }
          String clientId = (book['client_id']?.toString() ?? '').trim();
          if (clientId.isEmpty) {
            clientId = DatabaseHelper.generateUuidV4();
            await dbHelper.updateLocalBook(
              book['id'] as int,
              {'client_id': clientId},
              ownerScope: activeScope,
            );
          }
          try {
            final res = await client
                .post(
                  Uri.parse("${bookUrl}create"),
                  headers: {'Authorization': basicAuth, 'Content-Type': 'application/json'},
                  body: jsonEncode({
                    'clientId': clientId,
                    'name': book['name'],
                    'subtitle': book['subtitle'],
                  }),
                )
                .timeout(const Duration(seconds: 15));
            if (isAborted()) return;
            if (res.statusCode == 200 || res.statusCode == 201) {
              final data = safeJsonDecode(res.body);
              if (data is Map<String, dynamic>) {
                final serverId = (data['id'] as num?)?.toInt();
                if (serverId != null) {
                  try {
                    await dbHelper.updateSyncStatus(
                      'books',
                      book['id'] as int,
                      serverId,
                      updatedAt: data['updatedAt'] ?? data['updated_at'] ?? book['updated_at'],
                      ownerScope: activeScope,
                    );
                  } on ServerIdScopeConflictException catch (conflict) {
                    _handleScopeConflict(conflict, onConflict: onConflict);
                  }
                }
              }
            } else {
              await dbHelper.updateLocalBook(book['id'] as int, {'synced': 2}, ownerScope: activeScope);
            }
          } catch (_) {
            if (isAborted()) return;
            await dbHelper.updateLocalBook(book['id'] as int, {'synced': 2}, ownerScope: activeScope);
          }
        }
      },
    );
  }
}

class CategoryRepository {
  final DatabaseHelper dbHelper = DatabaseHelper.instance;
  final http.Client client;

  CategoryRepository({http.Client? client}) : client = client ?? http.Client();

  Future<List<Map<String, dynamic>>> getCategories() async {
    return await dbHelper.getLocalCategories();
  }

  Future<List<Map<String, dynamic>>> searchCategories(String query) async {
    return await dbHelper.searchLocalCategories(query);
  }

  Future<void> addCategory(String name, String icon, String basicAuth) async {
    final nowStr = DateTime.now().toIso8601String();
    final capturedScope = _resolveActiveSyncScope();
    final bool isDefault =
        DatabaseHelper.recognizedDefaultCategoryNamesLower.contains(name.trim().toLowerCase());
    final String clientId = isDefault
        ? DatabaseHelper.canonicalDefaultCategoryClientId(name)
        : DatabaseHelper.generateUuidV4();

    await _runGuardedWrite('CategoryRepository.addCategory', capturedScope, (permit) async {
      permit.setStage('local_sqlite_write');
      final Map<String, dynamic> row = {
        'client_id': clientId,
        'is_default': isDefault ? 1 : 0,
        'name': name,
        'icon': icon,
        'color': '#000000',
        'created_at': nowStr,
        'updated_at': nowStr,
        'synced': 0,
      };

      final localId = await dbHelper.insertLocalCategory(row, ownerScope: capturedScope);

      AppDataEvents.notify(DatabaseChangeEvent(
        type: DataChangeEvent.categoryAdded,
        categoryId: localId.toString(),
      ));

      permit.setStage('connectivity_check');
      if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
        return;
      }
      if (await ConnectivityService.isOnline()) {
        if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
          return;
        }
        try {
          permit.setStage('http_request');
          final url = Uri.parse("${categoryUrl}create");
          final res = await client.post(
            url,
            headers: {
              'Authorization': basicAuth,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'clientId': clientId,
              'name': name,
              'icon': icon,
              'color': '#000000',
            }),
          ).timeout(const Duration(seconds: 15));
          if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
            return;
          }
          permit.setStage('post_http_sqlite_write');
          if (res.statusCode == 200 || res.statusCode == 201) {
            final data = safeJsonDecode(res.body);
            if (data is Map<String, dynamic>) {
              final serverId = (data['id'] as num?)?.toInt();
              if (serverId != null) {
                try {
                  await dbHelper.updateSyncStatus(
                    'categories',
                    localId,
                    serverId,
                    updatedAt: data['updatedAt'] ?? data['updated_at'] ?? nowStr,
                    ownerScope: capturedScope,
                  );
                } on ServerIdScopeConflictException catch (conflict) {
                  _handleScopeConflict(conflict);
                }
              }
            }
          } else {
            await dbHelper.updateLocalCategory(localId, {'synced': 2}, ownerScope: capturedScope);
          }
        } catch (e) {
          debugPrint("API Category create failed: $e");
          if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
            permit.setStage('post_http_sqlite_write');
            await dbHelper.updateLocalCategory(localId, {'synced': 2}, ownerScope: capturedScope);
          }
        }
      }
    });
  }

  Future<void> updateCategory(String id, String name, String icon, String basicAuth) async {
    final nowStr = DateTime.now().toIso8601String();
    final activeScope = _resolveActiveSyncScope();

    await _runGuardedWrite('CategoryRepository.updateCategory', activeScope, (permit) async {
      permit.setStage('local_sqlite_read');
      int? localId = int.tryParse(id);
      Map<String, dynamic>? localCategory;

      if (localId != null) {
        localCategory = await dbHelper.getLocalCategoryById(localId);
        if (localCategory == null) {
          localCategory = await dbHelper.getLocalCategoryByServerId(localId);
          if (localCategory != null) {
            localId = localCategory['id'] as int;
          }
        }
      }

      if (localCategory == null) {
        localCategory = await dbHelper.getLocalCategoryByName(id);
        if (localCategory != null) {
          localId = localCategory['id'] as int;
        }
      }

      if (localId == null) {
        debugPrint("updateCategory: could not resolve category '$id'");
        return;
      }

      final serverId = localCategory?['server_id'];
      final catScope = localCategory?['owner_scope']?.toString();

      permit.setStage('local_sqlite_write');
      final Map<String, dynamic> row = {
        'name': name,
        'icon': icon,
        'updated_at': nowStr,
        'synced': 0,
      };
      await dbHelper.updateLocalCategory(localId, row, ownerScope: catScope);

      AppDataEvents.notify(DatabaseChangeEvent(
        type: DataChangeEvent.categoryUpdated,
        categoryId: localId.toString(),
      ));

      permit.setStage('connectivity_check');
      if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: catScope) ||
          serverId == null) {
        return;
      }
      if (await ConnectivityService.isOnline()) {
        if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: catScope)) {
          return;
        }
        try {
          permit.setStage('http_request');
          final url = Uri.parse("${categoryUrl}edit/$serverId");
          final res = await client.put(
            url,
            headers: {'Authorization': basicAuth, 'Content-Type': 'application/json'},
            body: jsonEncode({'name': name, 'icon': icon, 'color': '#000000'}),
          ).timeout(const Duration(seconds: 15));
          if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: catScope)) {
            return;
          }
          if (res.statusCode == 200 || res.statusCode == 201) {
            final data = safeJsonDecode(res.body);
            if (data is Map<String, dynamic>) {
              permit.setStage('post_http_sqlite_write');
              await dbHelper.updateSyncStatus(
                'categories',
                localId,
                serverId,
                updatedAt: data['updatedAt'] ?? data['updated_at'] ?? nowStr,
                ownerScope: catScope,
              );
            }
          }
        } catch (e) {
          debugPrint("API Category edit failed: $e");
        }
      }
    });
  }

  Future<void> deleteCategory(String id, String basicAuth) async {
    final activeScope = _resolveActiveSyncScope();

    await _runGuardedWrite('CategoryRepository.deleteCategory', activeScope, (permit) async {
      permit.setStage('local_sqlite_read');
      int? localId = int.tryParse(id);
      Map<String, dynamic>? localCategory;

      if (localId != null) {
        localCategory = await dbHelper.getLocalCategoryById(localId);
        if (localCategory == null) {
          localCategory = await dbHelper.getLocalCategoryByServerId(localId);
          if (localCategory != null) {
            localId = localCategory['id'] as int;
          }
        }
      }

      if (localCategory == null) {
        localCategory = await dbHelper.getLocalCategoryByName(id);
        if (localCategory != null) {
          localId = localCategory['id'] as int;
        }
      }

      if (localId == null) {
        debugPrint("deleteCategory: could not resolve category '$id'");
        return;
      }

      final serverId = localCategory?['server_id'];
      final catScope = localCategory?['owner_scope']?.toString();
      final catClientId = localCategory?['client_id']?.toString();
      final bool canSync =
          permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: catScope);

      permit.setStage('local_sqlite_write');
      await dbHelper.deleteLocalCategory(localId, ownerScope: catScope);

      if (serverId != null && canSync) {
        await dbHelper.logPendingDelete(
          'categories',
          serverId,
          ownerScope: catScope,
          clientId: catClientId,
        );

        permit.setStage('connectivity_check');
        if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: catScope) &&
            await ConnectivityService.isOnline()) {
          if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: catScope)) {
            try {
              permit.setStage('http_request');
              final url = Uri.parse("${categoryUrl}delete/$serverId");
              final res = await client.delete(url, headers: {'Authorization': basicAuth}).timeout(const Duration(seconds: 15));
              if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: catScope)) {
                return;
              }
              if (res.statusCode == 200 || res.statusCode == 204 || res.statusCode == 404) {
                permit.setStage('post_http_sqlite_write');
                final pending = await dbHelper.getPendingDeletes(ownerScope: catScope);
                final row = pending.where((p) => p['table_name'] == 'categories' && p['server_id'] == serverId).firstOrNull;
                if (row != null) {
                  await dbHelper.removePendingSync(row['id'], ownerScope: catScope);
                }
              }
            } catch (e) {
              debugPrint("API Category delete failed: $e");
            }
          }
        }
      }

      AppDataEvents.notify(DatabaseChangeEvent(
        type: DataChangeEvent.categoryDeleted,
        categoryId: localId.toString(),
      ));
    });
  }

  Future<void> syncCategories(
    String basicAuth, {
    String? ownerScope,
    bool Function()? shouldAbort,
    void Function(SyncConflict)? onConflict,
  }) async {
    final activeScope = ownerScope ?? _resolveActiveSyncScope();
    await SyncEngine.runGuardedDataOperation<void>(
      operationType: 'CategoryRepository.syncCategories',
      ownerScope: activeScope,
      action: (permit) async {
        bool isAborted() =>
            (shouldAbort?.call() ?? false) || !permit.isStillCurrent;
        if (!_canSyncToCloud(basicAuth, ownerScope: activeScope)) return;
        if (isAborted()) return;

        permit.setStage('sync_categories_pending_deletes');
        final pending = await dbHelper.getPendingDeletes(ownerScope: activeScope);
        for (final p in pending) {
          if (isAborted()) return;
          if (p['table_name'] != 'categories') continue;
          final serverId = p['server_id'];
          try {
            final url = Uri.parse("${categoryUrl}delete/$serverId");
            final res = await client
                .delete(url, headers: {'Authorization': basicAuth})
                .timeout(const Duration(seconds: 15));
            if (isAborted()) return;
            if (res.statusCode == 200 || res.statusCode == 204 || res.statusCode == 404) {
              await dbHelper.removePendingSync(p['id'], ownerScope: activeScope);
            }
          } catch (_) {}
        }

        if (isAborted()) return;

        permit.setStage('sync_categories_read_all');
        List<dynamic> serverCategories = [];
        try {
          final res = await client
              .get(Uri.parse("${categoryUrl}readAll"), headers: {'Authorization': basicAuth})
              .timeout(const Duration(seconds: 15));
          if (isAborted()) return;
          if (res.statusCode == 200) {
            final decoded = safeJsonDecode(res.body);
            if (decoded is List) {
              serverCategories = decoded;
            }
          }
        } catch (e) {
          debugPrint("Failed to sync server categories: $e");
          return;
        }

        if (isAborted()) return;

        final localCategories = await dbHelper.getLocalCategories(ownerScope: activeScope);
        final seenServerIds = <int>{};

        for (final sc in serverCategories) {
          if (isAborted()) return;
          if (sc is! Map<String, dynamic>) continue;
          final int? serverId = (sc['id'] as num?)?.toInt();
          if (serverId == null || !seenServerIds.add(serverId)) continue;

          final serverClientId = (sc['clientId'] ?? sc['client_id'])?.toString().trim();
          final name = sc['name']?.toString() ?? "";
          final icon = sc['icon']?.toString() ?? "More";
          final color = sc['color']?.toString() ?? "#000000";
          final serverUpdatedAt = sc['updatedAt'] ?? sc['updated_at'] ?? DateTime.now().toIso8601String();

          int matchIndex = localCategories.indexWhere((lc) => lc['server_id'] == serverId);
          bool linkedUnlinkedRow = false;

          if (matchIndex == -1 && serverClientId != null && serverClientId.isNotEmpty) {
            matchIndex = localCategories.indexWhere(
              (lc) => (lc['client_id']?.toString().trim() ?? '') == serverClientId,
            );
            linkedUnlinkedRow = matchIndex != -1;
          }

          // Preserve linking strictly for pre-Phase-2 system-seeded canonical default
          // categories when serverClientId is absent; NEVER match custom categories by name.
          if (matchIndex == -1 &&
              (serverClientId == null || serverClientId.isEmpty) &&
              DatabaseHelper.recognizedDefaultCategoryNamesLower.contains(name.trim().toLowerCase())) {
            final canonicalCid = DatabaseHelper.canonicalDefaultCategoryClientId(name);
            matchIndex = localCategories.indexWhere(
              (lc) =>
                  lc['server_id'] == null &&
                  (lc['is_default'] as num?)?.toInt() == 1 &&
                  (lc['client_id']?.toString().trim() ?? '') == canonicalCid,
            );
            linkedUnlinkedRow = matchIndex != -1;
          }

          if (matchIndex != -1) {
            final lc = localCategories[matchIndex];
            if (linkedUnlinkedRow && lc['server_id'] == null) {
              if (isAborted()) return;
              try {
                await dbHelper.updateSyncStatus(
                  'categories',
                  lc['id'] as int,
                  serverId,
                  updatedAt: serverUpdatedAt,
                  ownerScope: activeScope,
                );
              } on ServerIdScopeConflictException catch (conflict) {
                _handleScopeConflict(conflict, onConflict: onConflict);
                continue;
              }
            }
            if (lc['synced'] == 1) {
              if (isAborted()) return;
              await dbHelper.updateLocalCategory(lc['id'] as int, {
                'name': name,
                'icon': icon,
                'color': color,
                'updated_at': serverUpdatedAt,
                'synced': 1,
              }, ownerScope: activeScope);
            } else if (lc['synced'] == 0) {
              if (isAborted()) return;
              try {
                final res = await client
                    .put(
                      Uri.parse("${categoryUrl}edit/$serverId"),
                      headers: {'Authorization': basicAuth, 'Content-Type': 'application/json'},
                      body: jsonEncode({'name': lc['name'], 'icon': lc['icon'], 'color': lc['color']}),
                    )
                    .timeout(const Duration(seconds: 15));
                if (isAborted()) return;
                if (res.statusCode == 200 || res.statusCode == 201) {
                  try {
                    await dbHelper.updateSyncStatus('categories', lc['id'] as int, serverId, ownerScope: activeScope);
                  } on ServerIdScopeConflictException catch (conflict) {
                    _handleScopeConflict(conflict, onConflict: onConflict);
                  }
                }
              } catch (_) {}
            }
          } else {
            final isDeletedLocally = pending.any((p) => p['table_name'] == 'categories' && p['server_id'] == serverId);
            if (!isDeletedLocally) {
              if (isAborted()) return;
              try {
                final Map<String, dynamic> insertRow = {
                  'server_id': serverId,
                  'name': name,
                  'icon': icon,
                  'color': color,
                  'created_at': sc['createdAt'] ?? sc['created_at'] ?? DateTime.now().toIso8601String(),
                  'updated_at': serverUpdatedAt,
                  'synced': 1,
                };
                if (serverClientId != null && serverClientId.isNotEmpty) {
                  insertRow['client_id'] = serverClientId;
                }
                await dbHelper.insertLocalCategory(insertRow, ownerScope: activeScope);
              } on ServerIdScopeConflictException catch (conflict) {
                _handleScopeConflict(conflict, onConflict: onConflict);
              }
            }
          }
        }

        if (isAborted()) return;

        // Upload unsynced user-created categories (where server_id is NULL)
        permit.setStage('sync_categories_upload');
        final unsynced = await dbHelper.getUnsyncedRecords('categories', ownerScope: activeScope);
        for (final category in unsynced) {
          if (isAborted()) return;
          if (category['server_id'] != null) continue;
          final rowScope = category['owner_scope']?.toString();
          if (rowScope == AuthSessionService.guestOwnerScope ||
              rowScope == AuthSessionService.legacyUnresolvedScope) {
            continue;
          }
          String clientId = (category['client_id']?.toString() ?? '').trim();
          if (clientId.isEmpty) {
            clientId = DatabaseHelper.generateUuidV4();
            await dbHelper.updateLocalCategory(
              category['id'] as int,
              {'client_id': clientId},
              ownerScope: activeScope,
            );
          }
          try {
            final res = await client
                .post(
                  Uri.parse("${categoryUrl}create"),
                  headers: {
                    'Authorization': basicAuth,
                    'Content-Type': 'application/json',
                  },
                  body: jsonEncode({
                    'clientId': clientId,
                    'name': category['name'],
                    'icon': category['icon'],
                    'color': category['color'],
                  }),
                )
                .timeout(const Duration(seconds: 15));
            if (isAborted()) return;
            if (res.statusCode == 200 || res.statusCode == 201) {
              final data = safeJsonDecode(res.body);
              if (data is Map<String, dynamic>) {
                final serverId = (data['id'] as num?)?.toInt();
                if (serverId != null) {
                  try {
                    await dbHelper.updateSyncStatus(
                      'categories',
                      category['id'] as int,
                      serverId,
                      updatedAt: data['updatedAt'] ?? data['updated_at'] ?? category['updated_at'],
                      ownerScope: activeScope,
                    );
                  } on ServerIdScopeConflictException catch (conflict) {
                    _handleScopeConflict(conflict, onConflict: onConflict);
                  }
                }
              }
            } else {
              await dbHelper.updateLocalCategory(category['id'] as int, {'synced': 2}, ownerScope: activeScope);
            }
          } catch (_) {
            if (isAborted()) return;
            await dbHelper.updateLocalCategory(category['id'] as int, {'synced': 2}, ownerScope: activeScope);
          }
        }
      },
    );
  }
}

dynamic safeJsonDecode(String body) {
  if (body.trim().isEmpty) return null;
  try {
    return jsonDecode(body);
  } catch (e) {
    debugPrint("Failed to parse JSON response body (non-JSON or HTML returned): $e");
    return null;
  }
}

bool isTransactionCredit(dynamic creditValue) {
  if (creditValue == null) return false;
  if (creditValue is bool) return creditValue;
  if (creditValue is num) return creditValue != 0;
  final str = creditValue.toString().trim().toLowerCase();
  return str == 'true' || str == '1' || str == 'credit' || str == 'income';
}

class ExpenseRepository {
  final DatabaseHelper dbHelper = DatabaseHelper.instance;
  final http.Client client;

  ExpenseRepository({http.Client? client}) : client = client ?? http.Client();

  Future<List<Map<String, dynamic>>> getExpenses(String bookId) async {
    final localBookId = int.parse(bookId);
    return await dbHelper.getLocalExpensesByBook(localBookId);
  }

  Future<double> getBookBalance(String bookId) async {
    try {
      final localBookId = int.tryParse(bookId);
      if (localBookId == null) return 0.0;
      return await dbHelper.getBookBalance(localBookId);
    } catch (_) {
      return 0.0;
    }
  }

  Future<double> getTotalBalance() async {
    try {
      return await dbHelper.getTotalBalance();
    } catch (_) {
      return 0.0;
    }
  }

  Future<List<Map<String, dynamic>>> searchExpenses(String bookId, String query) async {
    final localBookId = int.parse(bookId);
    return await dbHelper.searchLocalExpenses(localBookId, query);
  }

  Future<void> addExpense(
    String description,
    String amount,
    String bookId,
    bool isCredit,
    String? categoryId,
    String? categoryName,
    String basicAuth, {
    DateTime? date,
  }) async {
    await addExpenseReturningId(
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
    final nowStr = DateTime.now().toIso8601String();
    final dateStr = (date ?? DateTime.now()).toIso8601String();
    final localBookId = int.parse(bookId);
    final localCategoryId = categoryId != null ? int.parse(categoryId) : null;
    final int amountMinor = MoneyUtils.toMinorUnits(amount);
    final double parsedAmount = MoneyUtils.fromMinorUnits(amountMinor);
    final capturedScope = _resolveActiveSyncScope();
    final clientId = DatabaseHelper.generateUuidV4();

    return await _runGuardedWrite('ExpenseRepository.addExpense', capturedScope, (permit) async {
      permit.setStage('local_sqlite_write');
      // 1. Save SQLite local
      final Map<String, dynamic> row = {
        'client_id': clientId,
        'description': description,
        'amount': parsedAmount,
        'amount_minor': amountMinor,
        'credit': isCredit ? 1 : 0,
        'date': dateStr,
        'book_id': localBookId,
        'category_id': localCategoryId,
        'created_at': nowStr,
        'updated_at': nowStr,
        'synced': 0,
      };
      final localId = await dbHelper.insertLocalExpense(row, ownerScope: capturedScope);
      AppDataEvents.notify(DatabaseChangeEvent(
        type: DataChangeEvent.expenseAdded,
        bookId: bookId,
        expenseId: localId.toString(),
      ));

      permit.setStage('connectivity_check');
      // 2. Call API if authenticated and online (never in Guest Mode)
      if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
        return localId;
      }
      if (await ConnectivityService.isOnline()) {
        if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
          return localId;
        }
        try {
          permit.setStage('http_request');
          // We need server IDs for book and category to upload
          final serverBookId = await _findServerBookId(localBookId, ownerScope: capturedScope);
          final serverCategoryId = localCategoryId != null
              ? await _findServerCategoryId(localCategoryId, ownerScope: capturedScope)
              : null;

          if (serverBookId != null) {
            final url = Uri.parse("${expenseUrl}create");
            final Map<String, dynamic> body = {
              'clientId': clientId,
              'description': description,
              'amount': parsedAmount,
              'credit': isCredit,
              'date': dateStr,
              'book': {'id': serverBookId},
            };
            if (serverCategoryId != null) {
              body['category'] = {'id': serverCategoryId};
            }
            final res = await client.post(
              url,
              headers: {
                'Authorization': basicAuth,
                'Content-Type': 'application/json',
              },
              body: jsonEncode(body),
            ).timeout(const Duration(seconds: 15));
            if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
              return localId;
            }
            permit.setStage('post_http_sqlite_write');
            if (res.statusCode == 200 || res.statusCode == 201) {
              final data = safeJsonDecode(res.body);
              if (data is Map<String, dynamic>) {
                final serverId = (data['id'] as num?)?.toInt();
                if (serverId != null) {
                  try {
                    await dbHelper.updateSyncStatus(
                      'expenses',
                      localId,
                      serverId,
                      updatedAt: data['updatedAt'] ?? data['updated_at'] ?? nowStr,
                      ownerScope: capturedScope,
                    );
                  } on ServerIdScopeConflictException catch (conflict) {
                    _handleScopeConflict(conflict);
                  }
                }
              }
            } else {
              await dbHelper.updateLocalExpense(localId, {'synced': 2}, ownerScope: capturedScope);
            }
          }
        } catch (e) {
          debugPrint("API Expense create failed: $e");
          if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
            permit.setStage('post_http_sqlite_write');
            await dbHelper.updateLocalExpense(localId, {'synced': 2}, ownerScope: capturedScope);
          }
        }
      }
      return localId;
    });
  }

  Future<void> updateExpense(
    String id,
    String description,
    String amount,
    bool isCredit,
    String? categoryId,
    String basicAuth,
  ) async {
    final nowStr = DateTime.now().toIso8601String();
    final localId = int.parse(id);
    final localCategoryId = categoryId != null ? int.parse(categoryId) : null;
    final int amountMinor = MoneyUtils.toMinorUnits(amount);
    final double parsedAmount = MoneyUtils.fromMinorUnits(amountMinor);
    final activeScope = _resolveActiveSyncScope();

    await _runGuardedWrite('ExpenseRepository.updateExpense', activeScope, (permit) async {
      permit.setStage('local_sqlite_read');
      final localExpense = await dbHelper.getLocalExpenseById(localId);
      if (localExpense == null) return;
      final serverId = localExpense['server_id'];
      final bookId = localExpense['book_id']?.toString();
      final expenseScope = localExpense['owner_scope']?.toString();

      permit.setStage('local_sqlite_write');
      // 1. Update SQLite local
      final Map<String, dynamic> row = {
        'description': description,
        'amount': parsedAmount,
        'amount_minor': amountMinor,
        'credit': isCredit ? 1 : 0,
        'category_id': localCategoryId,
        'updated_at': nowStr,
        'synced': 0,
      };
      await dbHelper.updateLocalExpense(localId, row, ownerScope: expenseScope);
      AppDataEvents.notify(DatabaseChangeEvent(
        type: DataChangeEvent.expenseUpdated,
        bookId: bookId,
        expenseId: id,
      ));

      permit.setStage('connectivity_check');
      // 2. Call API if authenticated and online
      if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: expenseScope) ||
          serverId == null) {
        return;
      }
      if (await ConnectivityService.isOnline()) {
        if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: expenseScope)) {
          return;
        }
        try {
          permit.setStage('http_request');
          final serverCategoryId = localCategoryId != null
              ? await _findServerCategoryId(localCategoryId, ownerScope: expenseScope)
              : null;

          final url = Uri.parse("${expenseUrl}edit/$serverId");
          final Map<String, dynamic> body = {
            'description': description,
            'amount': parsedAmount,
            'credit': isCredit,
            'date': localExpense['date'] ?? nowStr,
          };
          if (serverCategoryId != null) {
            body['category'] = {'id': serverCategoryId};
          }

          final res = await client.put(
            url,
            headers: {'Authorization': basicAuth, 'Content-Type': 'application/json'},
            body: jsonEncode(body),
          ).timeout(const Duration(seconds: 15));
          if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: expenseScope)) {
            return;
          }
          permit.setStage('post_http_sqlite_write');
          if (res.statusCode == 200 || res.statusCode == 201) {
            final data = safeJsonDecode(res.body);
            if (data is Map<String, dynamic>) {
              await dbHelper.updateSyncStatus(
                'expenses',
                localId,
                serverId,
                updatedAt: data['updatedAt'] ?? data['updated_at'] ?? nowStr,
                ownerScope: expenseScope,
              );
            }
          } else {
            await dbHelper.updateLocalExpense(localId, {'synced': 2}, ownerScope: expenseScope);
          }
        } catch (e) {
          debugPrint("API Expense edit failed: $e");
          if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: expenseScope)) {
            permit.setStage('post_http_sqlite_write');
            await dbHelper.updateLocalExpense(localId, {'synced': 2}, ownerScope: expenseScope);
          }
        }
      }
    });
  }

  Future<void> deleteExpense(String id, String basicAuth) async {
    final localId = int.parse(id);
    final activeScope = _resolveActiveSyncScope();

    await _runGuardedWrite('ExpenseRepository.deleteExpense', activeScope, (permit) async {
      permit.setStage('local_sqlite_read');
      final localExpense = await dbHelper.getLocalExpenseById(localId);
      if (localExpense == null) return;
      final serverId = localExpense['server_id'];
      final bookId = localExpense['book_id']?.toString();
      final expenseScope = localExpense['owner_scope']?.toString();
      final expenseClientId = localExpense['client_id']?.toString();
      final bool canSync =
          permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: expenseScope);

      permit.setStage('local_sqlite_write');
      // 1. SQLite local
      await dbHelper.deleteLocalExpense(localId, ownerScope: expenseScope);
      AppDataEvents.notify(DatabaseChangeEvent(
        type: DataChangeEvent.expenseDeleted,
        bookId: bookId,
        expenseId: id,
      ));

      // 2. Queue pending delete ONLY for authenticated cloud-syncable records
      if (serverId != null && canSync) {
        await dbHelper.logPendingDelete(
          'expenses',
          serverId,
          ownerScope: expenseScope,
          clientId: expenseClientId,
        );

        permit.setStage('connectivity_check');
        // 3. Call API
        if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: expenseScope) &&
            await ConnectivityService.isOnline()) {
          if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: expenseScope)) {
            try {
              permit.setStage('http_request');
              final url = Uri.parse("${expenseUrl}delete/$serverId");
              final res = await client.delete(url, headers: {'Authorization': basicAuth}).timeout(const Duration(seconds: 15));
              if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: expenseScope)) {
                return;
              }
              if (res.statusCode == 200 || res.statusCode == 204 || res.statusCode == 404) {
                permit.setStage('post_http_sqlite_write');
                final pending = await dbHelper.getPendingDeletes(ownerScope: expenseScope);
                final row = pending.where((p) => p['table_name'] == 'expenses' && p['server_id'] == serverId).firstOrNull;
                if (row != null) {
                  await dbHelper.removePendingSync(row['id'], ownerScope: expenseScope);
                }
              }
            } catch (e) {
              debugPrint("API Expense delete failed: $e");
            }
          }
        }
      }
    });
  }

  Future<void> syncExpenses(
    String basicAuth, {
    String? ownerScope,
    bool Function()? shouldAbort,
    void Function(SyncConflict)? onConflict,
  }) async {
    final activeScope = ownerScope ?? _resolveActiveSyncScope();
    await SyncEngine.runGuardedDataOperation<void>(
      operationType: 'ExpenseRepository.syncExpenses',
      ownerScope: activeScope,
      action: (permit) async {
        bool isAborted() =>
            (shouldAbort?.call() ?? false) || !permit.isStillCurrent;
        if (!_canSyncToCloud(basicAuth, ownerScope: activeScope)) return;
        if (isAborted()) return;

        // A. Flush pending deletes
        permit.setStage('sync_expenses_pending_deletes');
        final pending = await dbHelper.getPendingDeletes(ownerScope: activeScope);
        for (final p in pending) {
          if (isAborted()) return;
          if (p['table_name'] != 'expenses') continue;
          final serverId = p['server_id'];
          try {
            final url = Uri.parse("${expenseUrl}delete/$serverId");
            final res = await client
                .delete(url, headers: {'Authorization': basicAuth})
                .timeout(const Duration(seconds: 15));
            if (isAborted()) return;
            if (res.statusCode == 200 || res.statusCode == 204 || res.statusCode == 404) {
              await dbHelper.removePendingSync(p['id'], ownerScope: activeScope);
            }
          } catch (_) {}
        }

        if (isAborted()) return;

        // B. Fetch server expenses using /expenses/readAll first
        permit.setStage('sync_expenses_read_all');
        List<dynamic> serverExpenses = [];
        bool fetchedBulk = false;
        try {
          final res = await client
              .get(Uri.parse("${expenseUrl}readAll"), headers: {'Authorization': basicAuth})
              .timeout(const Duration(seconds: 15));
          if (isAborted()) return;
          if (res.statusCode == 200) {
            final decoded = safeJsonDecode(res.body);
            if (decoded is List) {
              serverExpenses = decoded;
              fetchedBulk = true;
            }
          }
        } catch (e) {
          debugPrint("Failed bulk readAll expenses, falling back to per-book: $e");
        }

        if (isAborted()) return;

        // Fallback to per-book read if bulk endpoint failed or returned non-200
        if (!fetchedBulk) {
          final activeBooks = await dbHelper.getLocalBooks(archived: 0, ownerScope: activeScope);
          final archivedBooks = await dbHelper.getLocalBooks(archived: 1, ownerScope: activeScope);
          final allBooks = [...activeBooks, ...archivedBooks];

          for (final book in allBooks) {
            if (isAborted()) return;
            final serverBookId = book['server_id'];
            if (serverBookId == null) continue;

            try {
              final url = Uri.parse("${expenseUrl}book/$serverBookId");
              final res = await client
                  .get(url, headers: {'Authorization': basicAuth})
                  .timeout(const Duration(seconds: 15));
              if (isAborted()) return;
              if (res.statusCode == 200) {
                final decoded = safeJsonDecode(res.body);
                if (decoded is List) {
                  serverExpenses.addAll(decoded);
                }
              }
            } catch (_) {}
          }
        }

        if (isAborted()) return;

        final seenServerIds = <int>{};

        // Process server expenses
        for (final se in serverExpenses) {
          if (isAborted()) return;
          if (se is! Map<String, dynamic>) continue;
          final int? serverId = (se['id'] as num?)?.toInt();
          if (serverId == null || !seenServerIds.add(serverId)) continue;

          final serverClientId = (se['clientId'] ?? se['client_id'])?.toString().trim();
          final description = se['description']?.toString() ?? "";
          final int amountMinor = MoneyUtils.toMinorUnits(se['amount']);
          final double amount = MoneyUtils.fromMinorUnits(amountMinor);
          final isCredit = isTransactionCredit(se['credit'] ?? se['isCredit']);
          final date = se['date']?.toString() ?? DateTime.now().toIso8601String();

          // Resolve book mapping strictly within activeScope
          final serverBookId = se['book']?['id'] is num ? (se['book']['id'] as num).toInt() : null;
          int? localBookId;
          if (serverBookId != null) {
            localBookId = await _findLocalBookIdByServerId(serverBookId, ownerScope: activeScope);
          }

          // If book cannot be mapped locally, skip to preserve foreign key integrity
          if (localBookId == null) continue;

          // Resolve category mapping strictly within activeScope
          final serverCatId = se['category']?['id'] is num ? (se['category']['id'] as num).toInt() : null;
          int? localCatId;
          if (serverCatId != null) {
            localCatId = await _findLocalCategoryIdByServerId(serverCatId, ownerScope: activeScope);
          }

          // Identify strictly by server_id first, then stable client_id (never name/amount/date).
          Map<String, dynamic>? existingExpense =
              await dbHelper.getLocalExpenseByServerId(serverId, ownerScope: activeScope);
          bool linkedByClientId = false;
          if (existingExpense == null && serverClientId != null && serverClientId.isNotEmpty) {
            existingExpense =
                await dbHelper.getLocalExpenseByClientId(serverClientId, ownerScope: activeScope);
            linkedByClientId = existingExpense != null;
          }

          if (existingExpense != null) {
            final int localExpenseId = existingExpense['id'] as int;
            if (linkedByClientId && existingExpense['server_id'] == null) {
              if (isAborted()) return;
              try {
                await dbHelper.updateSyncStatus(
                  'expenses',
                  localExpenseId,
                  serverId,
                  updatedAt: date,
                  ownerScope: activeScope,
                );
              } on ServerIdScopeConflictException catch (conflict) {
                _handleScopeConflict(conflict, onConflict: onConflict);
                continue;
              }
            }
            if (existingExpense['synced'] == 1) {
              if (isAborted()) return;
              await dbHelper.updateLocalExpense(localExpenseId, {
                'description': description,
                'amount': amount,
                'amount_minor': amountMinor,
                'credit': isCredit ? 1 : 0,
                'date': date,
                'book_id': localBookId,
                'category_id': localCatId,
                'updated_at': date,
                'synced': 1,
              }, ownerScope: activeScope);
            } else if (existingExpense['synced'] == 0 || existingExpense['synced'] == 2) {
              if (isAborted()) return;
              try {
                final url = Uri.parse("${expenseUrl}edit/$serverId");
                final Map<String, dynamic> body = {
                  'description': existingExpense['description'],
                  'amount': existingExpense['amount'],
                  'credit': existingExpense['credit'] == 1,
                  'date': existingExpense['date'],
                };
                if (serverCatId != null) {
                  body['category'] = {'id': serverCatId};
                }
                final res = await client
                    .put(
                      url,
                      headers: {'Authorization': basicAuth, 'Content-Type': 'application/json'},
                      body: jsonEncode(body),
                    )
                    .timeout(const Duration(seconds: 15));
                if (isAborted()) return;
                if (res.statusCode == 200 || res.statusCode == 201) {
                  try {
                    await dbHelper.updateSyncStatus('expenses', localExpenseId, serverId, ownerScope: activeScope);
                  } on ServerIdScopeConflictException catch (conflict) {
                    _handleScopeConflict(conflict, onConflict: onConflict);
                  }
                }
              } catch (_) {}
            }
          } else {
            final isDeletedLocally = pending.any((p) => p['table_name'] == 'expenses' && p['server_id'] == serverId);
            if (!isDeletedLocally) {
              if (isAborted()) return;
              try {
                final Map<String, dynamic> insertRow = {
                  'server_id': serverId,
                  'description': description,
                  'amount': amount,
                  'amount_minor': amountMinor,
                  'credit': isCredit ? 1 : 0,
                  'date': date,
                  'book_id': localBookId,
                  'category_id': localCatId,
                  'created_at': se['createdAt'] ?? se['created_at'] ?? date,
                  'updated_at': date,
                  'synced': 1,
                };
                if (serverClientId != null && serverClientId.isNotEmpty) {
                  insertRow['client_id'] = serverClientId;
                }
                await dbHelper.insertLocalExpense(insertRow, ownerScope: activeScope);
              } on ServerIdScopeConflictException catch (conflict) {
                _handleScopeConflict(conflict, onConflict: onConflict);
              }
            }
          }
        }

        if (isAborted()) return;

        // C. Upload local-only expenses (where server_id is NULL)
        permit.setStage('sync_expenses_upload');
        final unsynced = await dbHelper.getUnsyncedRecords('expenses', ownerScope: activeScope);
        for (final exp in unsynced) {
          if (isAborted()) return;
          if (exp['server_id'] != null) continue;
          final rowScope = exp['owner_scope']?.toString();
          if (rowScope == AuthSessionService.guestOwnerScope ||
              rowScope == AuthSessionService.legacyUnresolvedScope) {
            continue;
          }
          String clientId = (exp['client_id']?.toString() ?? '').trim();
          if (clientId.isEmpty) {
            clientId = DatabaseHelper.generateUuidV4();
            await dbHelper.updateLocalExpense(
              exp['id'] as int,
              {'client_id': clientId},
              ownerScope: activeScope,
            );
          }
          try {
            final serverBookId = await _findServerBookId(exp['book_id'], ownerScope: activeScope);
            if (serverBookId == null) continue; // Wait until book syncs

            final serverCatId = exp['category_id'] != null
                ? await _findServerCategoryId(exp['category_id'], ownerScope: activeScope)
                : null;

            final Map<String, dynamic> body = {
              'clientId': clientId,
              'description': exp['description'],
              'amount': exp['amount'],
              'credit': exp['credit'] == 1,
              'date': exp['date'],
              'book': {'id': serverBookId},
            };
            if (serverCatId != null) {
              body['category'] = {'id': serverCatId};
            }

            final res = await client
                .post(
                  Uri.parse("${expenseUrl}create"),
                  headers: {
                    'Authorization': basicAuth,
                    'Content-Type': 'application/json',
                  },
                  body: jsonEncode(body),
                )
                .timeout(const Duration(seconds: 15));
            if (isAborted()) return;
            if (res.statusCode == 200 || res.statusCode == 201) {
              final data = safeJsonDecode(res.body);
              if (data is Map<String, dynamic>) {
                final serverId = (data['id'] as num?)?.toInt();
                if (serverId != null) {
                  try {
                    await dbHelper.updateSyncStatus(
                      'expenses',
                      exp['id'] as int,
                      serverId,
                      updatedAt: data['updatedAt'] ?? data['updated_at'] ?? exp['updated_at'],
                      ownerScope: activeScope,
                    );
                  } on ServerIdScopeConflictException catch (conflict) {
                    _handleScopeConflict(conflict, onConflict: onConflict);
                  }
                }
              }
            } else {
              await dbHelper.updateLocalExpense(exp['id'] as int, {'synced': 2}, ownerScope: activeScope);
            }
          } catch (_) {
            if (isAborted()) return;
            await dbHelper.updateLocalExpense(exp['id'] as int, {'synced': 2}, ownerScope: activeScope);
          }
        }
      },
    );
  }

  // Helper ID lookup methods
  Future<int?> _findServerBookId(int localBookId, {String? ownerScope}) async {
    final book = await dbHelper.getLocalBookById(localBookId, ownerScope: ownerScope);
    return book?['server_id'];
  }

  Future<int?> _findLocalBookIdByServerId(int serverBookId, {String? ownerScope}) async {
    final book = await dbHelper.getLocalBookByServerId(serverBookId, ownerScope: ownerScope);
    return book?['id'];
  }

  Future<int?> _findServerCategoryId(int localCategoryId, {String? ownerScope}) async {
    final cat = await dbHelper.getLocalCategoryById(localCategoryId, ownerScope: ownerScope);
    return cat?['server_id'];
  }

  Future<int?> _findLocalCategoryIdByServerId(int serverCatId, {String? ownerScope}) async {
    final cat = await dbHelper.getLocalCategoryByServerId(serverCatId, ownerScope: ownerScope);
    return cat?['id'];
  }
}

class InvestmentRepository {
  final DatabaseHelper dbHelper = DatabaseHelper.instance;
  final http.Client client;

  InvestmentRepository({http.Client? client}) : client = client ?? http.Client();

  Future<List<Map<String, dynamic>>> getInvestments() async {
    return await dbHelper.getLocalInvestments();
  }

  Future<List<Map<String, dynamic>>> searchInvestments(String query) async {
    return await dbHelper.searchLocalInvestments(query);
  }

  Future<void> addInvestment(String description, double amount, String basicAuth) async {
    final nowStr = DateTime.now().toIso8601String();
    final int amountMinor = MoneyUtils.toMinorUnits(amount);
    final double normalizedAmount = MoneyUtils.fromMinorUnits(amountMinor);
    final capturedScope = _resolveActiveSyncScope();
    final clientId = DatabaseHelper.generateUuidV4();

    await _runGuardedWrite('InvestmentRepository.addInvestment', capturedScope, (permit) async {
      permit.setStage('local_sqlite_write');
      // 1. SQLite local
      final Map<String, dynamic> row = {
        'client_id': clientId,
        'description': description,
        'amount': normalizedAmount,
        'amount_minor': amountMinor,
        'created_at': nowStr,
        'updated_at': nowStr,
        'synced': 0,
      };
      final localId = await dbHelper.insertLocalInvestment(row, ownerScope: capturedScope);
      AppDataEvents.notify(const DatabaseChangeEvent(type: DataChangeEvent.investmentAdded));

      permit.setStage('connectivity_check');
      // 2. Call API if authenticated and online (never in Guest Mode)
      if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
        return;
      }
      if (await ConnectivityService.isOnline()) {
        if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
          return;
        }
        try {
          permit.setStage('http_request');
          final url = Uri.parse("${investmentUrl}create");
          final res = await client.post(
            url,
            headers: {
              'Authorization': basicAuth,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'clientId': clientId,
              'description': description,
              'amount': normalizedAmount,
            }),
          ).timeout(const Duration(seconds: 15));
          if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
            return;
          }
          permit.setStage('post_http_sqlite_write');
          if (res.statusCode == 200 || res.statusCode == 201) {
            final data = safeJsonDecode(res.body);
            if (data is Map<String, dynamic>) {
              final serverId = (data['id'] as num?)?.toInt();
              if (serverId != null) {
                try {
                  await dbHelper.updateSyncStatus(
                    'investments',
                    localId,
                    serverId,
                    updatedAt: data['updatedAt'] ?? data['updated_at'] ?? nowStr,
                    ownerScope: capturedScope,
                  );
                } on ServerIdScopeConflictException catch (conflict) {
                  _handleScopeConflict(conflict);
                }
              }
            }
          } else {
            await dbHelper.updateLocalInvestment(localId, {'synced': 2}, ownerScope: capturedScope);
          }
        } catch (e) {
          debugPrint("API Investment create failed: $e");
          if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: capturedScope)) {
            permit.setStage('post_http_sqlite_write');
            await dbHelper.updateLocalInvestment(localId, {'synced': 2}, ownerScope: capturedScope);
          }
        }
      }
    });
  }

  Future<void> updateInvestment(String id, String description, double amount, String basicAuth) async {
    final nowStr = DateTime.now().toIso8601String();
    final localId = int.parse(id);
    final activeScope = _resolveActiveSyncScope();

    await _runGuardedWrite('InvestmentRepository.updateInvestment', activeScope, (permit) async {
      permit.setStage('local_sqlite_read');
      final localInvest = await dbHelper.getLocalInvestmentById(localId);
      if (localInvest == null) return;
      final serverId = localInvest['server_id'];
      final invScope = localInvest['owner_scope']?.toString();
      final int amountMinor = MoneyUtils.toMinorUnits(amount);
      final double normalizedAmount = MoneyUtils.fromMinorUnits(amountMinor);

      permit.setStage('local_sqlite_write');
      // 1. SQLite local
      final Map<String, dynamic> row = {
        'description': description,
        'amount': normalizedAmount,
        'amount_minor': amountMinor,
        'updated_at': nowStr,
        'synced': 0,
      };
      await dbHelper.updateLocalInvestment(localId, row, ownerScope: invScope);
      AppDataEvents.notify(const DatabaseChangeEvent(type: DataChangeEvent.investmentUpdated));

      permit.setStage('connectivity_check');
      // 2. Call API if authenticated and online
      if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: invScope) ||
          serverId == null) {
        return;
      }
      if (await ConnectivityService.isOnline()) {
        if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: invScope)) {
          return;
        }
        try {
          permit.setStage('http_request');
          final url = Uri.parse("${investmentUrl}edit/$serverId");
          final res = await client.put(
            url,
            headers: {'Authorization': basicAuth, 'Content-Type': 'application/json'},
            body: jsonEncode({'description': description, 'amount': normalizedAmount}),
          ).timeout(const Duration(seconds: 15));
          if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: invScope)) {
            return;
          }
          if (res.statusCode == 200 || res.statusCode == 201) {
            final data = safeJsonDecode(res.body);
            if (data is Map<String, dynamic>) {
              permit.setStage('post_http_sqlite_write');
              await dbHelper.updateSyncStatus(
                'investments',
                localId,
                serverId,
                updatedAt: data['updatedAt'] ?? data['updated_at'] ?? nowStr,
                ownerScope: invScope,
              );
            }
          }
        } catch (e) {
          debugPrint("API Investment edit failed: $e");
        }
      }
    });
  }

  Future<void> deleteInvestment(String id, String basicAuth) async {
    final localId = int.parse(id);
    final activeScope = _resolveActiveSyncScope();

    await _runGuardedWrite('InvestmentRepository.deleteInvestment', activeScope, (permit) async {
      permit.setStage('local_sqlite_read');
      final localInvest = await dbHelper.getLocalInvestmentById(localId);
      if (localInvest == null) return;
      final serverId = localInvest['server_id'];
      final invScope = localInvest['owner_scope']?.toString();
      final invClientId = localInvest['client_id']?.toString();
      final bool canSync =
          permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: invScope);

      permit.setStage('local_sqlite_write');
      // 1. SQLite local
      await dbHelper.deleteLocalInvestment(localId, ownerScope: invScope);
      AppDataEvents.notify(const DatabaseChangeEvent(type: DataChangeEvent.investmentDeleted));

      // 2. Queue pending ONLY for authenticated cloud-syncable records
      if (serverId != null && canSync) {
        await dbHelper.logPendingDelete(
          'investments',
          serverId,
          ownerScope: invScope,
          clientId: invClientId,
        );

        permit.setStage('connectivity_check');
        // 3. Call API if online
        if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: invScope) &&
            await ConnectivityService.isOnline()) {
          if (permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: invScope)) {
            try {
              permit.setStage('http_request');
              final url = Uri.parse("${investmentUrl}delete/$serverId");
              final res = await client.delete(url, headers: {'Authorization': basicAuth}).timeout(const Duration(seconds: 15));
              if (!permit.canProceedWithCloudOrPostHttpWrite(basicAuth, ownerScope: invScope)) {
                return;
              }
              if (res.statusCode == 200 || res.statusCode == 204 || res.statusCode == 404) {
                permit.setStage('post_http_sqlite_write');
                final pending = await dbHelper.getPendingDeletes(ownerScope: invScope);
                final row = pending.where((p) => p['table_name'] == 'investments' && p['server_id'] == serverId).firstOrNull;
                if (row != null) {
                  await dbHelper.removePendingSync(row['id'], ownerScope: invScope);
                }
              }
            } catch (e) {
              debugPrint("API Investment delete failed: $e");
            }
          }
        }
      }
    });
  }

  Future<void> syncInvestments(
    String basicAuth, {
    String? ownerScope,
    bool Function()? shouldAbort,
    void Function(SyncConflict)? onConflict,
  }) async {
    final activeScope = ownerScope ?? _resolveActiveSyncScope();
    await SyncEngine.runGuardedDataOperation<void>(
      operationType: 'InvestmentRepository.syncInvestments',
      ownerScope: activeScope,
      action: (permit) async {
        bool isAborted() =>
            (shouldAbort?.call() ?? false) || !permit.isStillCurrent;
        if (!_canSyncToCloud(basicAuth, ownerScope: activeScope)) return;
        if (isAborted()) return;

        // A. Flush pending deletes
        permit.setStage('sync_investments_pending_deletes');
        final pending = await dbHelper.getPendingDeletes(ownerScope: activeScope);
        for (final p in pending) {
          if (isAborted()) return;
          if (p['table_name'] != 'investments') continue;
          final serverId = p['server_id'];
          try {
            final url = Uri.parse("${investmentUrl}delete/$serverId");
            final res = await client
                .delete(url, headers: {'Authorization': basicAuth})
                .timeout(const Duration(seconds: 15));
            if (isAborted()) return;
            if (res.statusCode == 200 || res.statusCode == 204 || res.statusCode == 404) {
              await dbHelper.removePendingSync(p['id'], ownerScope: activeScope);
            }
          } catch (_) {}
        }

        if (isAborted()) return;

        // B. Get from Server
        permit.setStage('sync_investments_read_all');
        List<dynamic> serverInvestments = [];
        try {
          final res = await client
              .get(Uri.parse("${investmentUrl}readAll"), headers: {'Authorization': basicAuth})
              .timeout(const Duration(seconds: 15));
          if (isAborted()) return;
          if (res.statusCode == 200) {
            final decoded = safeJsonDecode(res.body);
            if (decoded is List) {
              serverInvestments = decoded;
            }
          }
        } catch (e) {
          debugPrint("Failed to sync server investments: $e");
          return;
        }

        if (isAborted()) return;

        // C. Get from SQLite within activeScope
        final localInvestments = await dbHelper.getLocalInvestments(ownerScope: activeScope);
        final seenServerIds = <int>{};

        // D. Process server investments
        for (final si in serverInvestments) {
          if (isAborted()) return;
          if (si is! Map<String, dynamic>) continue;
          final int? serverId = (si['id'] as num?)?.toInt();
          if (serverId == null || !seenServerIds.add(serverId)) continue;

          final serverClientId = (si['clientId'] ?? si['client_id'])?.toString().trim();
          final description = si['description']?.toString() ?? "";
          final int amountMinor = MoneyUtils.toMinorUnits(si['amount']);
          final double amount = MoneyUtils.fromMinorUnits(amountMinor);
          final serverUpdatedAt = si['updatedAt'] ?? si['updated_at'] ?? DateTime.now().toIso8601String();

          int matchIndex = localInvestments.indexWhere((li) => li['server_id'] == serverId);
          bool matchedByClientId = false;
          if (matchIndex == -1 && serverClientId != null && serverClientId.isNotEmpty) {
            matchIndex = localInvestments.indexWhere(
              (li) => (li['client_id']?.toString().trim() ?? '') == serverClientId,
            );
            matchedByClientId = matchIndex != -1;
          }

          if (matchIndex != -1) {
            final li = localInvestments[matchIndex];
            if (matchedByClientId && li['server_id'] == null) {
              if (isAborted()) return;
              try {
                await dbHelper.updateSyncStatus(
                  'investments',
                  li['id'] as int,
                  serverId,
                  updatedAt: serverUpdatedAt,
                  ownerScope: activeScope,
                );
              } on ServerIdScopeConflictException catch (conflict) {
                _handleScopeConflict(conflict, onConflict: onConflict);
                continue;
              }
            }
            if (li['synced'] == 1) {
              if (isAborted()) return;
              await dbHelper.updateLocalInvestment(li['id'] as int, {
                'description': description,
                'amount': amount,
                'amount_minor': amountMinor,
                'updated_at': serverUpdatedAt,
                'synced': 1,
              }, ownerScope: activeScope);
            } else if (li['synced'] == 0) {
              if (isAborted()) return;
              try {
                final res = await client
                    .put(
                      Uri.parse("${investmentUrl}edit/$serverId"),
                      headers: {'Authorization': basicAuth, 'Content-Type': 'application/json'},
                      body: jsonEncode({'description': li['description'], 'amount': li['amount']}),
                    )
                    .timeout(const Duration(seconds: 15));
                if (isAborted()) return;
                if (res.statusCode == 200 || res.statusCode == 201) {
                  try {
                    await dbHelper.updateSyncStatus('investments', li['id'] as int, serverId, ownerScope: activeScope);
                  } on ServerIdScopeConflictException catch (conflict) {
                    _handleScopeConflict(conflict, onConflict: onConflict);
                  }
                }
              } catch (_) {}
            }
          } else {
            final isDeletedLocally = pending.any((p) => p['table_name'] == 'investments' && p['server_id'] == serverId);
            if (!isDeletedLocally) {
              if (isAborted()) return;
              try {
                final Map<String, dynamic> insertRow = {
                  'server_id': serverId,
                  'description': description,
                  'amount': amount,
                  'amount_minor': amountMinor,
                  'created_at': si['createdAt'] ?? si['created_at'] ?? DateTime.now().toIso8601String(),
                  'updated_at': serverUpdatedAt,
                  'synced': 1,
                };
                if (serverClientId != null && serverClientId.isNotEmpty) {
                  insertRow['client_id'] = serverClientId;
                }
                await dbHelper.insertLocalInvestment(insertRow, ownerScope: activeScope);
              } on ServerIdScopeConflictException catch (conflict) {
                _handleScopeConflict(conflict, onConflict: onConflict);
              }
            }
          }
        }

        if (isAborted()) return;

        // E. Upload local-only
        permit.setStage('sync_investments_upload');
        final unsynced = await dbHelper.getUnsyncedRecords('investments', ownerScope: activeScope);
        for (final inv in unsynced) {
          if (isAborted()) return;
          if (inv['server_id'] != null) continue;
          final rowScope = inv['owner_scope']?.toString();
          if (rowScope == AuthSessionService.guestOwnerScope ||
              rowScope == AuthSessionService.legacyUnresolvedScope) {
            continue;
          }
          String clientId = (inv['client_id']?.toString() ?? '').trim();
          if (clientId.isEmpty) {
            clientId = DatabaseHelper.generateUuidV4();
            await dbHelper.updateLocalInvestment(
              inv['id'] as int,
              {'client_id': clientId},
              ownerScope: activeScope,
            );
          }
          try {
            final res = await client
                .post(
                  Uri.parse("${investmentUrl}create"),
                  headers: {'Authorization': basicAuth, 'Content-Type': 'application/json'},
                  body: jsonEncode({
                    'clientId': clientId,
                    'description': inv['description'],
                    'amount': inv['amount'],
                  }),
                )
                .timeout(const Duration(seconds: 15));
            if (isAborted()) return;
            if (res.statusCode == 200 || res.statusCode == 201) {
              final data = safeJsonDecode(res.body);
              if (data is Map<String, dynamic>) {
                final serverId = (data['id'] as num?)?.toInt();
                if (serverId != null) {
                  try {
                    await dbHelper.updateSyncStatus(
                      'investments',
                      inv['id'] as int,
                      serverId,
                      updatedAt: data['updatedAt'] ?? data['updated_at'] ?? inv['updated_at'],
                      ownerScope: activeScope,
                    );
                  } on ServerIdScopeConflictException catch (conflict) {
                    _handleScopeConflict(conflict, onConflict: onConflict);
                  }
                }
              }
            } else {
              await dbHelper.updateLocalInvestment(inv['id'] as int, {'synced': 2}, ownerScope: activeScope);
            }
          } catch (_) {
            if (isAborted()) return;
            await dbHelper.updateLocalInvestment(inv['id'] as int, {'synced': 2}, ownerScope: activeScope);
          }
        }
      },
    );
  }
}

class SyncEngine {
  static final BookRepository _bookRepo = BookRepository();
  static final CategoryRepository _categoryRepo = CategoryRepository();
  static final ExpenseRepository _expenseRepo = ExpenseRepository();
  static final InvestmentRepository _investmentRepo = InvestmentRepository();

  static final Map<String, Completer<void>> _inFlightByKey = {};
  static bool get isSyncing => _inFlightByKey.isNotEmpty;
  static final ValueNotifier<bool> syncingNotifier = ValueNotifier<bool>(false);

  static final Map<DataOpPermit, _ActiveOperationInfo> _activeOperations = {};
  static int _nextOperationId = 1;
  static bool _migrationHoldActive = false;
  static String? _migrationHoldOwnerScope;
  static bool _drainingStalledOperations = false;
  static int _migrationEpoch = 0;

  static bool get isMigrationHoldActive => _migrationHoldActive;
  static bool get isDrainingStalledOperations => _drainingStalledOperations;
  static String? get migrationHoldOwnerScope => _migrationHoldOwnerScope;
  static int get activeOperationsCount => _activeOperations.length;

  static final ValueNotifier<bool> migrationLockNotifier = ValueNotifier<bool>(false);

  static void _syncLockNotifier() {
    migrationLockNotifier.value = _migrationHoldActive || _drainingStalledOperations;
  }

  static List<ActiveOperationSnapshot> getStalledOperationsSnapshot() {
    return _activeOperations.values
        .map((info) => info.toSnapshot())
        .toList(growable: false);
  }

  static const Object _dataOpPermitZoneKey = #_syncEngineActiveDataOpPermit;

  static DataOpPermit? get currentZoneDataOpPermit {
    final existing = Zone.current[_dataOpPermitZoneKey];
    if (existing is DataOpPermit && !existing.isReleased) {
      return existing;
    }
    return null;
  }

  /// Acquires a [DataOpPermit] synchronously before SQLite work, reusing an
  /// active outer permit on the same async call chain to prevent nested
  /// permit deadlocks or double-release.
  static Future<T> runGuardedDataOperation<T>({
    required String operationType,
    String? ownerScope,
    required Future<T> Function(DataOpPermit permit) action,
  }) async {
    final existing = currentZoneDataOpPermit;
    if (existing != null) {
      return await action(existing);
    }
    final permit = tryEnterDataOperation(
      operationType: operationType,
      ownerScope: ownerScope,
    );
    if (permit == null) {
      throw const MigrationLockActiveException();
    }
    try {
      return await runZoned(
        () => action(permit),
        zoneValues: {_dataOpPermitZoneKey: permit},
      );
    } finally {
      permit.release();
    }
  }

  static DataOpPermit? tryEnterDataOperation({
    required String operationType,
    String? ownerScope,
  }) {
    if (_migrationHoldActive || _drainingStalledOperations) {
      return null;
    }
    final completer = Completer<void>();
    final info = _ActiveOperationInfo(
      operationId: _nextOperationId++,
      operationType: operationType,
      ownerScope: ownerScope ?? AuthSessionService.instance.activeOwnerScope,
      startedAt: DateTime.now().toUtc(),
      completer: completer,
      stage: 'registered',
    );
    final permit = DataOpPermit._(info, _migrationEpoch);
    _activeOperations[permit] = info;
    return permit;
  }

  static void _releaseDataOperation(DataOpPermit permit) {
    final removed = _activeOperations.remove(permit);
    if (removed == null) return;
    if (!removed.completer.isCompleted) {
      removed.completer.complete();
    }
    if (_drainingStalledOperations && _activeOperations.isEmpty) {
      _drainingStalledOperations = false;
      _migrationHoldActive = false;
      _migrationHoldOwnerScope = null;
    }
    _syncLockNotifier();
  }

  /// Acquires the exclusive in-memory migration barrier and drains all
  /// currently registered cloud and repository operations before migration
  /// reads `'guest'` data or modifies SQLite.
  static Future<void> acquireMigrationLock(
    String ownerScope, {
    Duration drainTimeout = const Duration(seconds: 20),
  }) async {
    if (_migrationHoldActive || _drainingStalledOperations) {
      throw MigrationSyncBusyException(
        'Cannot start migration while previous operations are still draining.',
        stalledOperations: getStalledOperationsSnapshot(),
      );
    }

    _migrationHoldActive = true;
    _migrationHoldOwnerScope = ownerScope;
    _migrationEpoch++;
    _syncLockNotifier();

    final pendingFutures = _activeOperations.values
        .map((info) => info.completer.future)
        .toList(growable: false);
    if (pendingFutures.isEmpty) {
      return;
    }

    try {
      await Future.wait(pendingFutures).timeout(drainTimeout);
    } on TimeoutException {
      _migrationEpoch++;
      for (final info in _activeOperations.values) {
        info.isStalled = true;
      }
      _drainingStalledOperations = _activeOperations.isNotEmpty;
      if (_drainingStalledOperations) {
        _syncLockNotifier();
        throw MigrationSyncBusyException(
          'Timed out waiting for active operations to finish.',
          stalledOperations: getStalledOperationsSnapshot(),
        );
      }
    } catch (_) {
      if (_activeOperations.isNotEmpty) {
        _drainingStalledOperations = true;
        for (final info in _activeOperations.values) {
          info.isStalled = true;
        }
        _syncLockNotifier();
      }
      rethrow;
    }

    if (_activeOperations.isNotEmpty) {
      _drainingStalledOperations = true;
      for (final info in _activeOperations.values) {
        info.isStalled = true;
      }
      _syncLockNotifier();
      throw MigrationSyncBusyException(
        'Operations remained active after drain.',
        stalledOperations: getStalledOperationsSnapshot(),
      );
    }
  }

  /// Releases the in-memory migration barrier only if no stalled operations
  /// remain registered in [_activeOperations].
  static void releaseMigrationLock() {
    if (_drainingStalledOperations && _activeOperations.isNotEmpty) {
      return;
    }
    _migrationHoldActive = false;
    _migrationHoldOwnerScope = null;
    _drainingStalledOperations = false;
    _syncLockNotifier();
  }

  static final List<SyncConflict> _lastSyncConflicts = [];
  static List<SyncConflict> get lastSyncConflicts =>
      List<SyncConflict>.unmodifiable(_lastSyncConflicts);
  static final ValueNotifier<List<SyncConflict>> syncConflictsNotifier =
      ValueNotifier<List<SyncConflict>>(const []);

  static void recordConflict(SyncConflict conflict) {
    _lastSyncConflicts.add(conflict);
    syncConflictsNotifier.value = List<SyncConflict>.unmodifiable(_lastSyncConflicts);
    if (conflict.existingOwnerScope == AuthSessionService.legacyUnresolvedScope) {
      DatabaseHelper.instance
          .setAppMeta(DatabaseHelper.metaLegacyRecoveryNeeded, '1')
          .catchError((_) {});
    }
  }

  static void clearConflicts() {
    _lastSyncConflicts.clear();
    syncConflictsNotifier.value = const [];
  }

  static void clearLegacyConflicts() {
    _lastSyncConflicts.removeWhere(
      (c) => c.existingOwnerScope == AuthSessionService.legacyUnresolvedScope,
    );
    syncConflictsNotifier.value = List<SyncConflict>.unmodifiable(_lastSyncConflicts);
  }

  static bool _initialSyncStarted = false;
  static bool get initialSyncStarted => _initialSyncStarted;

  static void markInitialSyncStarted() {
    _initialSyncStarted = true;
  }

  static void resetInitialSync() {
    _initialSyncStarted = false;
  }

  @visibleForTesting
  static Future<void> Function(String basicAuth, {http.Client? client})? syncAllHandler;

  @visibleForTesting
  static Future<void> Function()? runSyncTestHook;

  @visibleForTesting
  static void resetForTesting() {
    _inFlightByKey.clear();
    syncingNotifier.value = false;
    _activeOperations.clear();
    _migrationHoldActive = false;
    _migrationHoldOwnerScope = null;
    _drainingStalledOperations = false;
    _migrationEpoch = 0;
    migrationLockNotifier.value = false;
    _lastSyncConflicts.clear();
    syncConflictsNotifier.value = const [];
    syncAllHandler = null;
    runSyncTestHook = null;
    _initialSyncStarted = false;
  }

  static Future<void> syncAll(String basicAuth, {http.Client? client}) {
    // 1. Synchronous session resolution & guard checks BEFORE acquiring any permit
    final session = AuthSessionService.instance;
    final bool startedAuth = session.isAuthenticated;
    final String? capturedScope = startedAuth
        ? session.activeOwnerScope
        : (DatabaseHelper.allowsUninitializedTestingFallback
            ? AuthSessionService.unscopedDefaultScope
            : null);

    if (capturedScope == null ||
        !_canSyncToCloud(basicAuth, ownerScope: capturedScope)) {
      return Future.value();
    }

    // 2. Synchronous migration fence check
    if (_migrationHoldActive || _drainingStalledOperations) {
      return Future.value();
    }

    // 3. Deduplicate BEFORE acquiring a DataOpPermit so duplicate keys never leak permits
    final String runKey = '$capturedScope::$basicAuth';
    final existing = _inFlightByKey[runKey];
    if (existing != null) {
      return existing.future;
    }

    // 4. Acquire unified DataOpPermit atomically
    final permit = tryEnterDataOperation(
      operationType: 'SyncEngine.syncAll',
      ownerScope: capturedScope,
    );
    if (permit == null) {
      return Future.value();
    }

    final completer = Completer<void>();
    _inFlightByKey[runKey] = completer;
    syncingNotifier.value = _inFlightByKey.isNotEmpty;

    final sessionCtx = _CapturedSyncSession(
      ownerScope: capturedScope,
      basicAuth: basicAuth,
      startedAuthenticated: startedAuth,
      capturedEpoch: permit.epoch,
    );

    bool cleaned = false;
    void finalizeSyncRun() {
      if (cleaned) return;
      cleaned = true;
      if (identical(_inFlightByKey[runKey], completer)) {
        _inFlightByKey.remove(runKey);
      }
      syncingNotifier.value = _inFlightByKey.isNotEmpty;
      permit.release();
    }

    final Future<void> executionFuture = runZoned(
      () => syncAllHandler != null
          ? Future.sync(() => syncAllHandler!(basicAuth, client: client))
          : Future.sync(() => _runSync(sessionCtx, permit, client: client)),
      zoneValues: {_dataOpPermitZoneKey: permit},
    );

    executionFuture.then(
      (_) {
        finalizeSyncRun();
        if (!completer.isCompleted) {
          completer.complete();
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        finalizeSyncRun();
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
    );

    return completer.future;
  }

  static Future<void> _runSync(
    _CapturedSyncSession sessionCtx,
    DataOpPermit permit, {
    http.Client? client,
  }) async {
    bool shouldAbort() => !sessionCtx.isStillActive || !permit.isStillCurrent;
    final List<SyncConflict> runConflicts = [];
    void collectConflict(SyncConflict c) {
      runConflicts.add(c);
      recordConflict(c);
    }

    if (runSyncTestHook != null) {
      await runSyncTestHook!();
    }

    if (shouldAbort() ||
        !_canSyncToCloud(sessionCtx.basicAuth, ownerScope: sessionCtx.ownerScope)) {
      return;
    }
    permit.setStage('connectivity_check');
    if (!await ConnectivityService.isOnline()) {
      debugPrint("SyncEngine: Device is offline, skipping sync.");
      return;
    }
    if (shouldAbort()) return;

    _lastSyncConflicts.removeWhere(
      (c) => c.attemptedOwnerScope == sessionCtx.ownerScope,
    );
    syncConflictsNotifier.value =
        List<SyncConflict>.unmodifiable(_lastSyncConflicts);

    debugPrint("Starting synchronizer session for ${sessionCtx.ownerScope}...");
    permit.setStage('sync_loop');
    final categoryRepo = client != null ? CategoryRepository(client: client) : _categoryRepo;
    final bookRepo = client != null ? BookRepository(client: client) : _bookRepo;
    final expenseRepo = client != null ? ExpenseRepository(client: client) : _expenseRepo;
    final investmentRepo = client != null ? InvestmentRepository(client: client) : _investmentRepo;

    // Execution order keeps foreign key integrity: Categories -> Books -> Expenses -> Investments
    try {
      if (!shouldAbort()) {
        await categoryRepo.syncCategories(
          sessionCtx.basicAuth,
          ownerScope: sessionCtx.ownerScope,
          shouldAbort: shouldAbort,
          onConflict: collectConflict,
        );
      }
    } catch (e) {
      debugPrint("Category sync error (isolated): $e");
    }

    try {
      if (!shouldAbort()) {
        await bookRepo.syncBooks(
          sessionCtx.basicAuth,
          ownerScope: sessionCtx.ownerScope,
          shouldAbort: shouldAbort,
          onConflict: collectConflict,
        );
      }
    } catch (e) {
      debugPrint("Book sync error (isolated): $e");
    }

    try {
      if (!shouldAbort()) {
        await expenseRepo.syncExpenses(
          sessionCtx.basicAuth,
          ownerScope: sessionCtx.ownerScope,
          shouldAbort: shouldAbort,
          onConflict: collectConflict,
        );
      }
    } catch (e) {
      debugPrint("Expense sync error (isolated): $e");
    }

    try {
      if (!shouldAbort()) {
        await investmentRepo.syncInvestments(
          sessionCtx.basicAuth,
          ownerScope: sessionCtx.ownerScope,
          shouldAbort: shouldAbort,
          onConflict: collectConflict,
        );
      }
    } catch (e) {
      debugPrint("Investment sync error (isolated): $e");
    }

    if (sessionCtx.isStillActive) {
      AppDataEvents.notify(const DatabaseChangeEvent(type: DataChangeEvent.syncCompleted));
    }

    debugPrint(
      shouldAbort()
          ? "Synchronizer session aborted safely due to session change."
          : "Synchronizer session finished (${runConflicts.length} conflicts).",
    );
  }
}

class UserRepository {
  final http.Client client;

  UserRepository({http.Client? client}) : client = client ?? http.Client();

  Future<bool> updatePassword({
    required String email,
    required String currentPassword,
    required String newPassword,
    required String basicAuth,
  }) async {
    if (!await ConnectivityService.isOnline()) {
      debugPrint("API updatePassword aborted: device is offline");
      return false;
    }

    try {
      final url = Uri.parse("${userUrl}update-password");
      final response = await client
          .put(
            url,
            headers: {
              'Authorization': basicAuth,
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({
              'email': email,
              'currentPassword': currentPassword,
              'newPassword': newPassword,
              'password': newPassword,
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 200 || response.statusCode == 201) {
        return true;
      }

      final fallbackUrl = Uri.parse("${userUrl}change-password");
      final res2 = await client
          .post(
            fallbackUrl,
            headers: {
              'Authorization': basicAuth,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'email': email,
              'currentPassword': currentPassword,
              'newPassword': newPassword,
              'password': newPassword,
            }),
          )
          .timeout(const Duration(seconds: 10));

      return res2.statusCode == 200 || res2.statusCode == 201;
    } catch (e) {
      debugPrint("API updatePassword exception: $e");
      return false;
    }
  }

  /// Permanently deletes the user account and associated cloud data.
  /// Satisfies Google Play Account Deletion Policy requirement.
  Future<bool> deleteAccount({
    required String email,
    required String basicAuth,
  }) async {
    if (!await ConnectivityService.isOnline()) {
      debugPrint("API deleteAccount aborted: device is offline");
      return false;
    }

    try {
      final url = Uri.parse("${userUrl}delete-account");
      final response = await client
          .delete(
            url,
            headers: {
              'Authorization': basicAuth,
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'email': email}),
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 200 || response.statusCode == 204) {
        return true;
      }

      final fallbackUrl = Uri.parse("${userUrl}delete");
      final res2 = await client
          .delete(
            fallbackUrl,
            headers: {
              'Authorization': basicAuth,
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'email': email}),
          )
          .timeout(const Duration(seconds: 10));

      return res2.statusCode == 200 || res2.statusCode == 204;
    } catch (e) {
      debugPrint("API deleteAccount exception: $e");
      return false;
    }
  }

  /// Requests a password reset email. Always returns a generic success message
  /// when the request is accepted to avoid account enumeration.
  Future<({bool success, String message})> forgotPassword({
    required String email,
  }) async {
    const genericMessage =
        "If an account exists with this email address, you will receive password reset instructions shortly.";
    if (!await ConnectivityService.isOnline()) {
      return (success: false, message: "No internet connection. Please try again.");
    }
    try {
      final response = await client
          .post(
            Uri.parse("${userUrl}forgot-password"),
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'email': email}),
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        final data = safeJsonDecode(response.body);
        final msg = data is Map<String, dynamic> ? (data['message']?.toString() ?? genericMessage) : genericMessage;
        return (success: true, message: msg);
      }
      return (success: false, message: "Unable to request password reset. Please try again.");
    } catch (e) {
      debugPrint("API forgotPassword exception: $e");
      return (success: false, message: "Network error. Please try again.");
    }
  }

  /// Resets password using a one-time reset token.
  Future<({bool success, String message})> resetPassword({
    required String token,
    required String newPassword,
  }) async {
    if (!await ConnectivityService.isOnline()) {
      return (success: false, message: "No internet connection. Please try again.");
    }
    try {
      final response = await client
          .post(
            Uri.parse("${userUrl}reset-password"),
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'token': token, 'newPassword': newPassword}),
          )
          .timeout(const Duration(seconds: 15));

      final data = safeJsonDecode(response.body);
      final msg = data is Map<String, dynamic> ? data['message']?.toString() : null;

      if (response.statusCode == 200) {
        return (success: true, message: msg ?? "Password has been reset successfully. You can now log in.");
      }

      final lower = (msg ?? '').toLowerCase();
      if (response.statusCode == 400 || response.statusCode == 404) {
        if (lower.contains('expired')) {
          return (success: false, message: "This reset link has expired. Please request a new one.");
        }
        if (lower.contains('used')) {
          return (success: false, message: "This reset link has already been used. Please request a new one.");
        }
        if (lower.contains('invalid')) {
          return (success: false, message: "This reset link is invalid. Please request a new one.");
        }
        if (lower.contains('password')) {
          return (success: false, message: msg ?? "Please choose a stronger password.");
        }
        return (success: false, message: msg ?? "This reset link is invalid or has expired. Please request a new one.");
      }

      return (success: false, message: "Unable to reset password. Please try again.");
    } catch (e) {
      debugPrint("API resetPassword exception: $e");
      return (success: false, message: "Network error. Please try again.");
    }
  }
}
