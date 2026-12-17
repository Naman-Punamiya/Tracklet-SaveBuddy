import 'dart:convert';
import 'dart:io';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/main.dart';
import 'package:expense_tracker/pages/Auth/login_page.dart';
import 'package:expense_tracker/pages/Auth/register_page.dart';
import 'package:expense_tracker/pages/Auth/welcome_page.dart';
import 'package:expense_tracker/pages/HomePage/setting_page.dart';
import 'package:expense_tracker/pages/home_page.dart';
import 'package:expense_tracker/pages/splash_screen.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/auth_storage_service.dart';
import 'package:expense_tracker/services/connectivity_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_helpers.dart';

class _TrackingHttpClient extends http.BaseClient {
  final List<({String method, String path, String body})> calls = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bytes = await request.finalize().toBytes();
    final body = utf8.decode(bytes);
    calls.add((method: request.method, path: request.url.path, body: body));

    if (request.url.path.endsWith('/login')) {
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'id': 77, 'email': 'alice@example.com'}))),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    if (request.url.path.endsWith('/register')) {
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'id': 88, 'email': 'newuser@example.com'}))),
        201,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode('[]')),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

Future<void> _pumpAsync(WidgetTester tester, {int count = 8, int ms = 40}) async {
  for (int i = 0; i < count; i++) {
    await tester.runAsync(() => Future.delayed(Duration(milliseconds: ms)));
    await tester.pump(Duration(milliseconds: ms));
  }
}

void main() {
  setupTestDatabase();

  setUp(() async {
    setupTestSharedPreferences();
    await resetTestDatabase();
    SyncEngine.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.wifi;
  });

  tearDown(() async {
    SyncEngine.resetForTesting();
    ConnectivityService.mockStatus = ConnectivityStatus.offline;
  });

  group('Phase 4A Welcome Screen, Session Startup Routing & Guest Settings', () {
    testWidgets('1. Uninitialized first launch and invalid/corrupted session route to WelcomePage', (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.init(prefs: prefs);
      expect(AuthSessionService.instance.mode, SessionMode.uninitialized);

      await tester.pumpWidget(
        const MyApp(isLoggedIn: false, isGuest: false, email: '', userId: null),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(WelcomePage), findsOneWidget);
      expect(find.text('Continue as Guest'), findsOneWidget);
      expect(find.text('Login'), findsOneWidget);
      expect(find.text('Create Account'), findsOneWidget);

      // Corrupted startup props (isLoggedIn true with userId: 0 / empty email and uninitialized service) also route to WelcomePage
      await tester.pumpWidget(
        const MyApp(isLoggedIn: true, isGuest: false, email: '', userId: 0),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(WelcomePage), findsOneWidget);
    });

    testWidgets('2, 3 & 4. Continue as Guest opens HomePage without fake userId, persists across restart, and triggers zero API/sync calls', (WidgetTester tester) async {
      final tempDir = Directory.systemTemp.createTempSync('phase4a_guest_');
      final prevDbPath = DatabaseHelper.testDatabasePath;
      DatabaseHelper.testDatabasePath = '${tempDir.path}/phase4a_guest.db';
      addTearDown(() async {
        await DatabaseHelper.closeDatabase();
        DatabaseHelper.testDatabasePath = prevDbPath;
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final trackingClient = _TrackingHttpClient();
      int syncHandlerCalls = 0;
      SyncEngine.syncAllHandler = (auth, {client}) async {
        syncHandlerCalls++;
      };

      await tester.pumpWidget(
        MaterialApp(
          home: WelcomePage(authClient: trackingClient),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Continue as Guest'));
      await _pumpAsync(tester, count: 10);

      expect(find.byType(HomePage), findsOneWidget);
      final homeWidget = tester.widget<HomePage>(find.byType(HomePage));
      expect(homeWidget.isGuest, isTrue);
      expect(homeWidget.userId, isNull);
      expect(AuthSessionService.instance.isGuest, isTrue);
      expect(AuthSessionService.instance.isAuthenticated, isFalse);
      expect(AuthSessionService.instance.activeOwnerScope, 'guest');
      expect(AuthSessionService.instance.basicAuthHeader, '');
      expect(syncHandlerCalls, 0);
      expect(trackingClient.calls, isEmpty);

      // Dismiss onboarding overlay for guest with 0 books to reach BookPage
      final skipBtn = find.text('Skip');
      await tester.ensureVisible(skipBtn);
      await tester.tap(skipBtn);
      await _pumpAsync(tester, count: 10);

      // Create a guest book while online -> saved locally under guest, zero HTTP calls
      expect(find.text('New book'), findsNothing);
      await tester.tap(find.text('Create Book'));
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), 'Offline Guest Journal');
      await tester.tap(find.text('Add'));
      await _pumpAsync(tester, count: 10);

      expect(find.text('Offline Guest Journal'), findsOneWidget);
      expect(find.text('New book'), findsOneWidget);
      expect(trackingClient.calls, isEmpty);
      expect(syncHandlerCalls, 0);

      // Unmount and simulate cold restart via AuthSessionService.init() + SplashScreen
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await _pumpAsync(tester, count: 4);

      final prefs = await SharedPreferences.getInstance();
      await tester.runAsync(() async {
        await DatabaseHelper.closeDatabase();
        AuthSessionService.instance.resetForTesting();
        await AuthSessionService.instance.init(prefs: prefs);
      });
      expect(AuthSessionService.instance.isGuest, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            isLoggedIn: AuthSessionService.instance.isAuthenticated,
            isGuest: AuthSessionService.instance.isGuest,
            email: AuthSessionService.instance.email,
            userId: null,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      for (int i = 0; i < 30 && find.text('Offline Guest Journal').evaluate().isEmpty; i++) {
        await _pumpAsync(tester, count: 1, ms: 40);
      }

      expect(find.byType(HomePage), findsOneWidget);
      expect(find.text('Offline Guest Journal'), findsOneWidget);
      expect(trackingClient.calls, isEmpty);
      expect(syncHandlerCalls, 0);
    });

    testWidgets('5. Login navigation from WelcomePage preserves guest data without auto-importing', (WidgetTester tester) async {
      final now = DateTime.now().toIso8601String();
      await tester.runAsync(() async {
        await DatabaseHelper.instance.insertLocalBook({
          'name': 'Saved Guest Book',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 0,
        }, ownerScope: 'guest');
      });

      final client = _TrackingHttpClient();
      SyncEngine.syncAllHandler = (auth, {client}) async {};

      await tester.pumpWidget(
        MaterialApp(
          home: WelcomePage(authClient: client),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Login'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(0), 'alice@example.com');
      await tester.enterText(find.byType(TextField).at(1), 'secret123');
      await tester.ensureVisible(find.widgetWithText(ElevatedButton, 'Login'));
      await tester.tap(find.widgetWithText(ElevatedButton, 'Login'));
      await _pumpAsync(tester, count: 20);

      expect(find.byType(HomePage), findsOneWidget);
      expect(AuthSessionService.instance.isAuthenticated, isTrue);
      expect(AuthSessionService.instance.activeOwnerScope, 'user:77');
      expect(find.text('Saved Guest Book'), findsNothing);

      // Guest record remains intact under guest scope
      await tester.runAsync(() async {
        final guestBooks = await DatabaseHelper.instance.getLocalBooks(archived: 0, ownerScope: 'guest');
        expect(guestBooks, hasLength(1));
        expect(guestBooks.single['name'], 'Saved Guest Book');
      });
    });

    testWidgets('6. Registration navigation from WelcomePage navigates to RegisterPage and creates authenticated session cleanly', (WidgetTester tester) async {
      final now = DateTime.now().toIso8601String();
      await tester.runAsync(() async {
        await DatabaseHelper.instance.insertLocalBook({
          'name': 'Guest Pre-Reg Book',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 0,
        }, ownerScope: 'guest');
      });

      final client = _TrackingHttpClient();
      SyncEngine.syncAllHandler = (auth, {client}) async {};

      await tester.pumpWidget(
        MaterialApp(
          home: WelcomePage(authClient: client),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create Account'));
      await tester.pumpAndSettle();
      expect(find.byType(RegisterPage), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Full Name'), 'New User');
      await tester.enterText(find.widgetWithText(TextField, 'Email'), 'newuser@example.com');
      await tester.enterText(find.widgetWithText(TextField, 'Password'), 'pass123');
      await tester.enterText(find.widgetWithText(TextField, 'Confirm Password'), 'pass123');
      final registerBtn = find.widgetWithText(ElevatedButton, 'Register');
      await tester.ensureVisible(registerBtn);
      await tester.tap(registerBtn);
      await _pumpAsync(tester, count: 20);

      expect(find.byType(HomePage), findsOneWidget);
      expect(AuthSessionService.instance.isAuthenticated, isTrue);
      expect(AuthSessionService.instance.activeOwnerScope, 'user:88');
      expect(find.text('Guest Pre-Reg Book'), findsNothing);

      await tester.runAsync(() async {
        final guestBooks = await DatabaseHelper.instance.getLocalBooks(archived: 0, ownerScope: 'guest');
        expect(guestBooks, hasLength(1));
      });
    });

    testWidgets('7. Existing authenticated session goes directly to HomePage without showing WelcomePage', (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 42,
        email: 'auth@example.com',
        password: 'pw42',
        prefs: prefs,
      );
      SyncEngine.syncAllHandler = (auth, {client}) async {};

      await tester.pumpWidget(
        const MyApp(
          isLoggedIn: true,
          isGuest: false,
          email: 'auth@example.com',
          password: 'pw42',
          userId: 42,
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await _pumpAsync(tester, count: 14);

      expect(find.byType(WelcomePage), findsNothing);
      expect(find.byType(HomePage), findsOneWidget);
    });

    testWidgets('8 & 9. Logout clears credentials, preserves user, guest, and legacy SQLite records, and routes to WelcomePage', (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now().toIso8601String();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 55,
        email: 'user55@example.com',
        password: 'pw55',
        prefs: prefs,
      );

      await tester.runAsync(() async {
        final db = DatabaseHelper.instance;
        await db.insertLocalBook({
          'name': 'User 55 Ledger',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 1,
        }, ownerScope: 'user:55');
        await db.logPendingDelete('books', 5501, ownerScope: 'user:55');
        await db.insertLocalBook({
          'name': 'Guest Ledger',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 0,
        }, ownerScope: 'guest');
        await db.insertLocalBook({
          'name': 'Legacy Ledger',
          'archived': 0,
          'created_at': now,
          'updated_at': now,
          'synced': 0,
        }, ownerScope: 'legacy_unresolved');
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: SettingPage(
            email: 'user55@example.com',
            password: 'pw55',
          ),
        ),
      );
      await _pumpAsync(tester, count: 6);

      final logoutBtn = find.text('Log Out');
      await tester.ensureVisible(logoutBtn);
      await tester.tap(logoutBtn);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ElevatedButton, 'Logout'));
      await _pumpAsync(tester, count: 10);

      expect(find.byType(WelcomePage), findsOneWidget);
      expect(AuthSessionService.instance.mode, SessionMode.uninitialized);
      expect(AuthSessionService.instance.isAuthenticated, isFalse);
      expect(AuthSessionService.instance.isGuest, isFalse);
      expect(AuthStorageService.instance.currentAuthToken, '');

      // All three SQLite scopes & pending queue remain intact
      await tester.runAsync(() async {
        final db = DatabaseHelper.instance;
        expect((await db.getLocalBooks(archived: 0, ownerScope: 'user:55')).single['name'], 'User 55 Ledger');
        expect((await db.getPendingDeletes(ownerScope: 'user:55')).single['server_id'], 5501);
        expect((await db.getLocalBooks(archived: 0, ownerScope: 'guest')).single['name'], 'Guest Ledger');
        expect((await db.getLocalBooks(archived: 0, ownerScope: 'legacy_unresolved')).single['name'], 'Legacy Ledger');
      });
    });

    testWidgets('10. Guest Settings renders backup card, keeps local preferences, hides auth-only actions, and navigates to Register/Login', (WidgetTester tester) async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      await tester.pumpWidget(
        const MaterialApp(
          home: SettingPage(email: '', isGuest: true),
        ),
      );
      await _pumpAsync(tester, count: 6);

      expect(find.text('Create an account to back up your data'), findsOneWidget);
      expect(find.text('Currency'), findsOneWidget);
      expect(find.text('Theme'), findsOneWidget);
      expect(find.text('Categories'), findsOneWidget);
      expect(find.text('Log Out'), findsNothing);
      expect(find.text('Delete Account'), findsNothing);
      expect(find.text('Password'), findsNothing);

      // Navigate to RegisterPage via Create Account button
      await tester.tap(find.widgetWithText(ElevatedButton, 'Create Account'));
      await tester.pumpAndSettle();
      expect(find.byType(RegisterPage), findsOneWidget);

      // Navigate back to Guest Settings and test Login button
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Create an account to back up your data'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Login'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);
    });
  });
}
