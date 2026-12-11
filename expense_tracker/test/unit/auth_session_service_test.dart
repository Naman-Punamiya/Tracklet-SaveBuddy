import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/auth_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../helpers/test_helpers.dart';

void main() {
  setUp(() async {
    setupTestSharedPreferences();
    AuthSessionService.instance.resetForTesting();
    await AuthStorageService.instance.clearAll();
  });

  group('AuthSessionService', () {
    test('defaults to uninitialized and never returns Basic Og==', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.init(prefs: prefs);

      expect(AuthSessionService.instance.mode, SessionMode.uninitialized);
      expect(AuthSessionService.instance.isAuthenticated, isFalse);
      expect(AuthSessionService.instance.isGuest, isFalse);
      expect(AuthSessionService.instance.basicAuthHeader, '');
    });

    test('startGuestSession sets guest scope without credentials', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      expect(AuthSessionService.instance.mode, SessionMode.guest);
      expect(AuthSessionService.instance.isGuest, isTrue);
      expect(AuthSessionService.instance.isAuthenticated, isFalse);
      expect(AuthSessionService.instance.activeOwnerScope, 'guest');
      expect(AuthSessionService.instance.basicAuthHeader, '');
      expect(prefs.getString(AuthSessionService.keySessionMode), 'guest');
    });

    test('setAuthenticatedSession persists token, scope, and restores on init', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 42,
        email: 'user@example.com',
        password: 'secret123',
        prefs: prefs,
      );

      expect(AuthSessionService.instance.isAuthenticated, isTrue);
      expect(AuthSessionService.instance.activeOwnerScope, 'user:42');
      expect(AuthSessionService.instance.basicAuthHeader, startsWith('Basic '));

      // Re-initialize from disk/storage
      AuthSessionService.instance.resetForTesting();
      await AuthSessionService.instance.init(prefs: prefs);
      expect(AuthSessionService.instance.isAuthenticated, isTrue);
      expect(AuthSessionService.instance.userId, 42);
      expect(AuthSessionService.instance.email, 'user@example.com');
    });

    test('init rejects partial/broken login state without secure token', () async {
      setupTestSharedPreferences(initialValues: {
        'isLoggedIn': true,
        'email': 'broken@example.com',
        'userId': 9,
      });
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.init(prefs: prefs);

      expect(AuthSessionService.instance.isAuthenticated, isFalse);
      expect(AuthSessionService.instance.mode, SessionMode.uninitialized);
      expect(prefs.getBool('isLoggedIn'), isNull);
    });

    test('clearSession preserves last_logged_in_email when requested', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 7,
        email: 'Alice@Example.com',
        password: 'password123',
        prefs: prefs,
      );

      await AuthSessionService.instance.clearSession(
        preserveLastEmail: true,
        prefs: prefs,
      );

      expect(AuthSessionService.instance.mode, SessionMode.uninitialized);
      expect(AuthSessionService.instance.basicAuthHeader, '');
      expect(prefs.getString('last_logged_in_email'), 'alice@example.com');
      expect(prefs.getBool('isLoggedIn'), isNull);
    });

    test('resolveMigrationIdentityContext detects authenticated vs logged-out legacy email', () async {
      setupTestSharedPreferences(initialValues: {
        'last_logged_in_email': '  Legacy@Example.com ',
      });
      final prefs = await SharedPreferences.getInstance();
      final loggedOutCtx = await AuthSessionService.instance
          .resolveMigrationIdentityContext(prefs: prefs);

      expect(loggedOutCtx.hasVerifiedAuthenticatedUser, isFalse);
      expect(loggedOutCtx.resolvedUserScope, isNull);
      expect(loggedOutCtx.lastLoggedInEmail, 'legacy@example.com');

      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 88,
        email: 'active@example.com',
        password: 'pw',
        prefs: prefs,
      );
      final activeCtx = await AuthSessionService.instance
          .resolveMigrationIdentityContext(prefs: prefs);

      expect(activeCtx.hasVerifiedAuthenticatedUser, isTrue);
      expect(activeCtx.authenticatedUserId, 88);
      expect(activeCtx.resolvedUserScope, 'user:88');
    });
  });
}
