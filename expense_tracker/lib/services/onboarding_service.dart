import 'dart:convert';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted lifecycle status of first-time onboarding for an account/session scope.
enum OnboardingStatus {
  notStarted,
  bookCreated,
  completed,
  dismissed,
}

/// Interactive stages of the Tracklet SaveBuddy first-time onboarding journey.
enum OnboardingStage {
  welcome,
  explainBook,
  createBook,
  explainRecords,
  addExpense,
  completed,
}

/// Immutable per-scope onboarding progress snapshot stored in [SharedPreferences].
class OnboardingState {
  final OnboardingStatus status;
  final int? createdBookId;
  final String? createdBookName;
  final int? createdExpenseId;
  final String? updatedAt;

  const OnboardingState({
    this.status = OnboardingStatus.notStarted,
    this.createdBookId,
    this.createdBookName,
    this.createdExpenseId,
    this.updatedAt,
  });

  bool get isFinished =>
      status == OnboardingStatus.completed ||
      status == OnboardingStatus.dismissed;

  OnboardingState copyWith({
    OnboardingStatus? status,
    int? createdBookId,
    String? createdBookName,
    int? createdExpenseId,
    String? updatedAt,
  }) {
    return OnboardingState(
      status: status ?? this.status,
      createdBookId: createdBookId ?? this.createdBookId,
      createdBookName: createdBookName ?? this.createdBookName,
      createdExpenseId: createdExpenseId ?? this.createdExpenseId,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'status': status.name,
        if (createdBookId != null) 'createdBookId': createdBookId,
        if (createdBookName != null) 'createdBookName': createdBookName,
        if (createdExpenseId != null) 'createdExpenseId': createdExpenseId,
        if (updatedAt != null) 'updatedAt': updatedAt,
      };

  factory OnboardingState.fromJson(Map<String, dynamic> json) {
    final statusName = json['status']?.toString();
    final parsedStatus = OnboardingStatus.values.firstWhere(
      (s) => s.name == statusName,
      orElse: () => OnboardingStatus.notStarted,
    );
    return OnboardingState(
      status: parsedStatus,
      createdBookId: (json['createdBookId'] as num?)?.toInt(),
      createdBookName: json['createdBookName']?.toString(),
      createdExpenseId: (json['createdExpenseId'] as num?)?.toInt(),
      updatedAt: json['updatedAt']?.toString(),
    );
  }
}

/// Result returned when checking whether the active session should enter onboarding.
class OnboardingEligibilityResult {
  final bool shouldShow;
  final OnboardingStage initialStage;
  final String ownerScope;
  final Map<String, dynamic>? existingBook;

  const OnboardingEligibilityResult({
    required this.shouldShow,
    required this.initialStage,
    required this.ownerScope,
    this.existingBook,
  });

  const OnboardingEligibilityResult.notEligible({this.ownerScope = ''})
      : shouldShow = false,
        initialStage = OnboardingStage.welcome,
        existingBook = null;
}

/// Manages per-session/account onboarding eligibility and progress persistence.
///
/// Onboarding state is stored separately from financial records in
/// [SharedPreferences], keyed by `owner_scope` (`guest` or `user:<id>`), so
/// switching accounts or restoring sessions never leaks or overwrites state.
class OnboardingService {
  OnboardingService._internal({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  static final OnboardingService instance = OnboardingService._internal();

  factory OnboardingService.withDatabase(DatabaseHelper dbHelper) {
    return OnboardingService._internal(dbHelper: dbHelper);
  }

  final DatabaseHelper _dbHelper;

  static const String keyPrefix = 'onboarding_state_v1_';

  static String preferenceKeyForScope(String ownerScope) =>
      '$keyPrefix${ownerScope.trim()}';

  /// Resolves the active session owner scope eligible for onboarding, or `null`
  /// when the session is uninitialized (e.g. Welcome screen or legacy widget tests).
  String? resolveActiveScope({bool isGuestOverride = false}) {
    final session = AuthSessionService.instance;
    if (session.isAuthenticated) {
      return session.activeOwnerScope;
    }
    if (session.isGuest || isGuestOverride) {
      return AuthSessionService.guestOwnerScope;
    }
    return null;
  }

  Future<OnboardingState> loadState(
    String ownerScope, {
    SharedPreferences? prefs,
  }) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final raw = sp.getString(preferenceKeyForScope(ownerScope));
    if (raw == null || raw.trim().isEmpty) {
      return const OnboardingState();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return OnboardingState.fromJson(decoded);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('OnboardingService.loadState warning: $e');
      }
    }
    return const OnboardingState();
  }

  Future<void> saveState(
    String ownerScope,
    OnboardingState state, {
    SharedPreferences? prefs,
  }) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final stamped = state.copyWith(
      updatedAt: state.updatedAt ?? DateTime.now().toIso8601String(),
    );
    await sp.setString(
      preferenceKeyForScope(ownerScope),
      jsonEncode(stamped.toJson()),
    );
  }

  /// Marks that the first book was created during onboarding so a mid-journey
  /// app restart resumes at explaining/adding the first expense without recreating a book.
  Future<void> markBookCreated({
    required String ownerScope,
    required int bookId,
    required String bookName,
    SharedPreferences? prefs,
  }) async {
    await saveState(
      ownerScope,
      OnboardingState(
        status: OnboardingStatus.bookCreated,
        createdBookId: bookId,
        createdBookName: bookName,
        updatedAt: DateTime.now().toIso8601String(),
      ),
      prefs: prefs,
    );
  }

  /// Marks onboarding complete once the first expense has been persisted.
  Future<void> markCompleted({
    required String ownerScope,
    int? bookId,
    String? bookName,
    int? expenseId,
    SharedPreferences? prefs,
  }) async {
    final existing = await loadState(ownerScope, prefs: prefs);
    await saveState(
      ownerScope,
      OnboardingState(
        status: OnboardingStatus.completed,
        createdBookId: bookId ?? existing.createdBookId,
        createdBookName: bookName ?? existing.createdBookName,
        createdExpenseId: expenseId ?? existing.createdExpenseId,
        updatedAt: DateTime.now().toIso8601String(),
      ),
      prefs: prefs,
    );
  }

  /// Marks onboarding dismissed when the user chooses "I'll explore on my own".
  Future<void> markDismissed({
    required String ownerScope,
    SharedPreferences? prefs,
  }) async {
    final existing = await loadState(ownerScope, prefs: prefs);
    await saveState(
      ownerScope,
      OnboardingState(
        status: OnboardingStatus.dismissed,
        createdBookId: existing.createdBookId,
        createdBookName: existing.createdBookName,
        createdExpenseId: existing.createdExpenseId,
        updatedAt: DateTime.now().toIso8601String(),
      ),
      prefs: prefs,
    );
  }

  /// Evaluates whether the active (or specified) session scope should launch
  /// the guided onboarding journey and which stage to restore at.
  Future<OnboardingEligibilityResult> evaluateEligibility({
    String? ownerScopeOverride,
    bool isGuestOverride = false,
    SharedPreferences? prefs,
  }) async {
    final String? scope =
        ownerScopeOverride ?? resolveActiveScope(isGuestOverride: isGuestOverride);
    if (scope == null ||
        scope.trim().isEmpty ||
        scope == AuthSessionService.unscopedDefaultScope ||
        scope == AuthSessionService.legacyUnresolvedScope) {
      return const OnboardingEligibilityResult.notEligible();
    }

    final sp = prefs ?? await SharedPreferences.getInstance();
    final state = await loadState(scope, prefs: sp);

    if (state.isFinished) {
      return OnboardingEligibilityResult.notEligible(ownerScope: scope);
    }

    // Resume mid-journey if the user already created their first book during onboarding.
    if (state.status == OnboardingStatus.bookCreated &&
        state.createdBookId != null) {
      final book = await _dbHelper.getLocalBookById(
        state.createdBookId!,
        ownerScope: scope,
      );
      if (book != null) {
        final expenses = await _dbHelper.getLocalExpensesByBook(
          state.createdBookId!,
          ownerScope: scope,
        );
        if (expenses.isNotEmpty) {
          await markCompleted(
            ownerScope: scope,
            bookId: state.createdBookId,
            bookName: book['name']?.toString() ?? state.createdBookName,
            expenseId: (expenses.first['id'] as num?)?.toInt(),
            prefs: sp,
          );
          return OnboardingEligibilityResult.notEligible(ownerScope: scope);
        }
        return OnboardingEligibilityResult(
          shouldShow: true,
          initialStage: OnboardingStage.explainRecords,
          ownerScope: scope,
          existingBook: book,
        );
      }
      // If the created book was manually deleted before continuing, fall through
      // to check remaining books in this scope.
    }

    final activeBooks =
        await _dbHelper.getLocalBooks(archived: 0, ownerScope: scope);
    final archivedBooks =
        await _dbHelper.getLocalBooks(archived: 1, ownerScope: scope);
    if (activeBooks.isNotEmpty || archivedBooks.isNotEmpty) {
      // Existing user with books: record completion so future sessions or later
      // book deletions do not unexpectedly trigger first-time onboarding.
      await markCompleted(ownerScope: scope, prefs: sp);
      return OnboardingEligibilityResult.notEligible(ownerScope: scope);
    }

    if (state.status == OnboardingStatus.bookCreated) {
      await saveState(scope, const OnboardingState(), prefs: sp);
    }

    return OnboardingEligibilityResult(
      shouldShow: true,
      initialStage: OnboardingStage.welcome,
      ownerScope: scope,
    );
  }
}
