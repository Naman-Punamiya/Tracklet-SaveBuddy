import 'package:expense_tracker/main.dart';
import 'package:expense_tracker/pages/Auth/welcome_page.dart';
import 'package:expense_tracker/pages/home_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'helpers/test_helpers.dart';

void main() {
  setupTestDatabase();

  setUp(() async {
    setupTestSharedPreferences();
    await resetTestDatabase();
  });

  group('MyApp Root Widget Tests', () {
    testWidgets('renders WelcomePage when not logged in', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MyApp(isLoggedIn: false, email: '', password: '', userId: null),
      );
      await tester.pump(const Duration(milliseconds: 2500));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(WelcomePage), findsOneWidget);
      expect(find.text('Continue as Guest'), findsOneWidget);
    });

    testWidgets('renders HomePage when logged in', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MyApp(isLoggedIn: true, email: 'user@test.com', password: 'password', userId: 1),
      );
      await tester.pump(const Duration(milliseconds: 2500));
      await tester.pump(const Duration(milliseconds: 500));
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byType(HomePage), findsOneWidget);
      expect(find.text('Here are your books'), findsOneWidget);
    });
  });
}
