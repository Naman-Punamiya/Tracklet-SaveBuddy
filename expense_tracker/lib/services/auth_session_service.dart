import 'dart:convert';

import 'package:expense_tracker/services/auth_storage_service.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Represents the active application session state.
enum SessionMode {
  uninitialized,
  guest,
  authenticated,
}

/// Snapshot of authentication identity used during SQLite schema migrations
/// to deterministically classify existing local rows without guessing.
class MigrationIdentityContext {
  final int? authenticatedUserId;
  final String? authenticatedEmail;
  final String? lastLoggedInEmail;

  const MigrationIdentityContext({
    this.authenticatedUserId,
    this.authenticatedEmail,
    this.lastLoggedInEmail,
  });

  bool get hasVerifiedAuthenticatedUser =>
      authenticatedUserId != null &&
      authenticatedUserId! > 0 &&
      authenticatedEmail != null &&
      authenticatedEmail!.trim().isNotEmpty;

  String? get resolvedUserScope =>
      hasVerifiedAuthenticatedUser ? 'user:$authenticatedUserId' : null;
}

/// Single source of truth for authentication & guest session state.
///
/// Preserves compatibility with existing [SharedPreferences] keys (`isLoggedIn`,
/// `email`, `userId`, `last_logged_in_email`) and [AuthStorageService].
class AuthSessionService {
  AuthSessionService._internal();

  static final AuthSessionService instance = AuthSessionService._internal();

  static const String keySessionMode = 'session_mode';
  static const String guestOwnerScope = 'guest';
  static const String legacyUnresolvedScope = 'legacy_unresolved';
  static const String unscopedDefaultScope = 'unscoped';

  static String userOwnerScope(int userId) => 'user:$userId';

  SessionMode _mode = SessionMode.uninitialized;
  int _userId = 0;
  String _email = '';
  bool _legacyRecoveryPostponed = false;
  bool _guestMigrationPostponed = false;

  SessionMode get mode => _mode;
  int get userId => _userId;
  String get email => _email;
  bool get legacyRecoveryPostponed => _legacyRecoveryPostponed;
  bool get guestMigrationPostponed => _guestMigrationPostponed;

  void postponeLegacyRecoveryForSession() {
    _legacyRecoveryPostponed = true;
  }

  void postponeGuestMigrationForSession() {
    _guestMigrationPostponed = true;
  }

  bool get isGuest => _mode == SessionMode.guest;
  bool get isUninitialized => _mode == SessionMode.uninitialized;

  /// True only when an authenticated session has a valid `userId`, `email`,
  /// and non-empty Basic Auth token in [AuthStorageService].
  bool get isAuthenticated =>
      _mode == SessionMode.authenticated &&
      _userId > 0 &&
      _email.isNotEmpty &&
      AuthStorageService.instance.currentAuthToken.isNotEmpty;

  /// Returns the Basic Auth header when authenticated, or an empty string
  /// otherwise (never builds an empty `"Basic Og=="` credential header).
  String get basicAuthHeader =>
      isAuthenticated ? AuthStorageService.instance.currentAuthToken : '';

  /// Resolves a cloud Basic Auth header for UI pages and repositories.
  ///
  /// Always returns `''` in Guest Mode or when credentials are absent (never
  /// fabricates `"Basic Og=="`). Accepts non-empty widget fallback credentials
  /// for legacy widget tests that pass credentials without calling [init].
  String resolveBasicAuthHeader({
    String email = '',
    String password = '',
  }) {
    if (isGuest) return '';
    final stored = AuthStorageService.instance.currentAuthToken;
    if (stored.isNotEmpty) return stored;
    final trimmedEmail = email.trim();
    if (trimmedEmail.isNotEmpty && password.isNotEmpty) {
      return 'Basic ${base64Encode(utf8.encode('$trimmedEmail:$password'))}';
    }
    return '';
  }

  /// Active SQLite `owner_scope` for the current session.
  String get activeOwnerScope {
    if (isAuthenticated) {
      return userOwnerScope(_userId);
    }
    if (_mode == SessionMode.guest) {
      return guestOwnerScope;
    }
    return unscopedDefaultScope;
  }

  /// Initializes session state from [SharedPreferences] and [AuthStorageService].
  Future<void> init({
    SharedPreferences? prefs,
    AuthStorageService? authStorage,
  }) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final storage = authStorage ?? AuthStorageService.instance;

    bool isLoggedIn = sp.getBool('isLoggedIn') ?? false;
    final String storedEmail = (sp.getString('email') ?? '').trim();
    final int? storedUserId = sp.getInt('userId');
    final String storedMode = (sp.getString(keySessionMode) ?? '').trim();

    String token = storage.currentAuthToken;
    if (isLoggedIn && token.isEmpty) {
      token = await storage.getAuthToken();
    }

    if (isLoggedIn &&
        storedUserId != null &&
        storedUserId > 0 &&
        storedEmail.isNotEmpty &&
        token.isNotEmpty) {
      _mode = SessionMode.authenticated;
      _userId = storedUserId;
      _email = storedEmail;
      _legacyRecoveryPostponed = false;
      _guestMigrationPostponed = false;
      if (storedMode != 'authenticated') {
        await sp.setString(keySessionMode, 'authenticated');
      }
      return;
    }

    // Never leave partial/broken login flags pretending to be authenticated.
    if (isLoggedIn) {
      await sp.remove('isLoggedIn');
      await sp.remove('userId');
      await sp.remove('email');
    }

    if (storedMode == 'guest') {
      _mode = SessionMode.guest;
      _userId = 0;
      _email = '';
      _legacyRecoveryPostponed = false;
      _guestMigrationPostponed = false;
      return;
    }

    _mode = SessionMode.uninitialized;
    _userId = 0;
    _email = '';
    _legacyRecoveryPostponed = false;
    _guestMigrationPostponed = false;
  }

  /// Transitions the app into Guest Mode without requiring credentials.
  Future<void> startGuestSession({SharedPreferences? prefs}) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    await sp.remove('isLoggedIn');
    await sp.remove('userId');
    await sp.remove('email');
    await sp.setString(keySessionMode, 'guest');
    _mode = SessionMode.guest;
    _userId = 0;
    _email = '';
    _legacyRecoveryPostponed = false;
    _guestMigrationPostponed = false;
  }

  /// Persists and activates a verified authenticated session.
  Future<void> setAuthenticatedSession({
    required int userId,
    required String email,
    required String password,
    SharedPreferences? prefs,
    AuthStorageService? authStorage,
  }) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final storage = authStorage ?? AuthStorageService.instance;
    final trimmedEmail = email.trim();

    await storage.saveCredentials(email: trimmedEmail, password: password);
    await sp.remove('password');
    await sp.setString('last_logged_in_email', trimmedEmail.toLowerCase());
    await sp.setBool('isLoggedIn', true);
    await sp.setString('email', trimmedEmail);
    if (userId > 0) {
      await sp.setInt('userId', userId);
    }
    await sp.setString(keySessionMode, 'authenticated');
    _legacyRecoveryPostponed = false;
    _guestMigrationPostponed = false;

    if (userId > 0 &&
        trimmedEmail.isNotEmpty &&
        storage.currentAuthToken.isNotEmpty) {
      _mode = SessionMode.authenticated;
      _userId = userId;
      _email = trimmedEmail;
    } else {
      _mode = SessionMode.uninitialized;
      _userId = 0;
      _email = '';
    }
  }

  /// Clears active credentials and session state.
  ///
  /// Preserves `last_logged_in_email` by default for same-account recovery.
  Future<void> clearSession({
    bool preserveLastEmail = true,
    SharedPreferences? prefs,
    AuthStorageService? authStorage,
  }) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final storage = authStorage ?? AuthStorageService.instance;

    if (preserveLastEmail) {
      final currentEmail =
          sp.getString('email') ?? (_email.isNotEmpty ? _email : null);
      if (currentEmail != null && currentEmail.trim().isNotEmpty) {
        await sp.setString(
            'last_logged_in_email', currentEmail.trim().toLowerCase());
      }
    } else {
      await sp.remove('last_logged_in_email');
    }

    await storage.clearAll();
    await sp.remove('isLoggedIn');
    await sp.remove('email');
    await sp.remove('password');
    await sp.remove('userId');
    await sp.remove('user_display_name');
    await sp.remove(keySessionMode);

    _mode = SessionMode.uninitialized;
    _userId = 0;
    _email = '';
    _legacyRecoveryPostponed = false;
    _guestMigrationPostponed = false;
  }

  /// Resolves verified identity metadata from [SharedPreferences] and
  /// [AuthStorageService] for non-destructive SQLite schema upgrades.
  Future<MigrationIdentityContext> resolveMigrationIdentityContext({
    SharedPreferences? prefs,
    AuthStorageService? authStorage,
  }) async {
    try {
      final sp = prefs ?? await SharedPreferences.getInstance();
      final storage = authStorage ?? AuthStorageService.instance;

      final bool isLoggedIn = sp.getBool('isLoggedIn') ?? false;
      final String email = (sp.getString('email') ?? '').trim();
      final int? userId = sp.getInt('userId');
      final String? lastEmailRaw = sp.getString('last_logged_in_email');
      final String? lastEmail =
          (lastEmailRaw != null && lastEmailRaw.trim().isNotEmpty)
              ? lastEmailRaw.trim().toLowerCase()
              : null;

      String token = storage.currentAuthToken;
      if (isLoggedIn && token.isEmpty) {
        token = await storage.getAuthToken();
      }

      if (isLoggedIn &&
          userId != null &&
          userId > 0 &&
          email.isNotEmpty &&
          token.isNotEmpty) {
        return MigrationIdentityContext(
          authenticatedUserId: userId,
          authenticatedEmail: email.toLowerCase(),
          lastLoggedInEmail: lastEmail ?? email.toLowerCase(),
        );
      }

      return MigrationIdentityContext(
        lastLoggedInEmail: lastEmail,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('AuthSessionService.resolveMigrationIdentityContext warning: $e');
      }
      return const MigrationIdentityContext();
    }
  }

  @visibleForTesting
  void resetForTesting() {
    _mode = SessionMode.uninitialized;
    _userId = 0;
    _email = '';
    _legacyRecoveryPostponed = false;
    _guestMigrationPostponed = false;
  }
}
