import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/custom_widgets/book_expand_route.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/inside_book_page.dart';
import 'package:expense_tracker/pages/HomePage/book_page.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../helpers/test_helpers.dart';

void main() {
  setupTestDatabase();

  setUp(() async {
    setupTestSharedPreferences();
    await resetTestDatabase();
    await AuthSessionService.instance.startGuestSession();
  });

  testWidgets(
      'BookPage assigns unique Hero tags and expands selected book smoothly without duplicate pushes',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final now = DateTime.now().toIso8601String();
    late int bookId1;
    late int bookId2;
    await tester.runAsync(() async {
      bookId1 = await DatabaseHelper.instance.insertLocalBook({
        'name': 'Personal Wallet',
        'subtitle': 'Daily',
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'guest');
      bookId2 = await DatabaseHelper.instance.insertLocalBook({
        'name': 'Trip Fund',
        'subtitle': 'Holiday',
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'guest');
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(
          body: BookPage(email: '', isGuest: true),
        ),
      ),
    );
    for (int i = 0; i < 8; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('Personal Wallet'), findsOneWidget);
    expect(find.text('Trip Fund'), findsOneWidget);

    // Verify unique Hero tags per book
    expect(
      find.byWidgetPredicate(
        (w) => w is Hero && w.tag == bookHeroTag(bookId1.toString()),
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is Hero && w.tag == bookHeroTag(bookId2.toString()),
      ),
      findsOneWidget,
    );

    // Rapid double-tap on Personal Wallet should only push once
    await tester.tap(find.text('Personal Wallet'), warnIfMissed: false);
    await tester.tap(find.text('Personal Wallet'), warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));

    // Mid-flight: BookInsideHomePage is pushed, no duplicate routes
    expect(find.byType(BookInsideHomePage), findsOneWidget);

    // Complete 560ms expansion
    await tester.pump(const Duration(milliseconds: 350));
    for (int i = 0; i < 6; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 40));
    }

    expect(find.byType(BookInsideHomePage), findsOneWidget);
    expect(find.text('Personal Wallet'), findsOneWidget);

    // Destination screen is interactive: tap "Books" back button
    await tester.tap(find.text('Books'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));
    for (int i = 0; i < 6; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 40));
    }

    expect(find.byType(BookInsideHomePage), findsNothing);
    expect(find.byType(BookPage), findsOneWidget);
  });
}
