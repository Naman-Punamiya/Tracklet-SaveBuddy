import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/onboarding_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_helpers.dart';

void main() {
  setupTestDatabase();

  setUp(() async {
    setupTestSharedPreferences();
    await resetTestDatabase();
  });

  group('OnboardingService Eligibility & Scope Isolation', () {
    test('uninitialized session is not eligible for auto-onboarding', () async {
      expect(AuthSessionService.instance.isUninitialized, isTrue);
      final result = await OnboardingService.instance.evaluateEligibility();
      expect(result.shouldShow, isFalse);
    });

    test('fresh guest user with 0 books is eligible at welcome stage', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      final result =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(result.shouldShow, isTrue);
      expect(result.initialStage, OnboardingStage.welcome);
      expect(result.ownerScope, AuthSessionService.guestOwnerScope);
    });

    test('fresh authenticated user with 0 books is eligible at welcome stage',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 101,
        email: 'new@example.com',
        password: 'pw',
        prefs: prefs,
      );

      final result =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(result.shouldShow, isTrue);
      expect(result.initialStage, OnboardingStage.welcome);
      expect(result.ownerScope, 'user:101');
    });

    test(
        'existing user with active or archived books is ineligible and stays ineligible across restarts',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 202,
        email: 'existing@example.com',
        password: 'pw',
        prefs: prefs,
      );

      final now = DateTime.now().toIso8601String();
      await DatabaseHelper.instance.insertLocalBook({
        'name': 'Existing Ledger',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: 'user:202');

      final firstCheck =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(firstCheck.shouldShow, isFalse);

      // Even if books are later archived/deleted, existing user does not restart onboarding.
      final books = await DatabaseHelper.instance
          .getLocalBooks(archived: 0, ownerScope: 'user:202');
      await DatabaseHelper.instance.deleteLocalBook(
        books.single['id'] as int,
        ownerScope: 'user:202',
      );
      final secondCheck =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(secondCheck.shouldShow, isFalse);
    });

    test('existing user with archived book only is ineligible', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 203,
        email: 'archived@example.com',
        password: 'pw',
        prefs: prefs,
      );

      final now = DateTime.now().toIso8601String();
      await DatabaseHelper.instance.insertLocalBook({
        'name': 'Old 2024 Book',
        'archived': 1,
        'created_at': now,
        'updated_at': now,
        'synced': 1,
      }, ownerScope: 'user:203');

      final result =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(result.shouldShow, isFalse);
    });

    test('completed onboarding stays completed after session restore', () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 303,
        email: 'done@example.com',
        password: 'pw',
        prefs: prefs,
      );

      await OnboardingService.instance.markCompleted(
        ownerScope: 'user:303',
        bookId: 1,
        bookName: 'Personal',
        expenseId: 10,
        prefs: prefs,
      );

      // Simulate cold restart
      AuthSessionService.instance.resetForTesting();
      await AuthSessionService.instance.init(prefs: prefs);

      final result =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(result.shouldShow, isFalse);
    });

    test(
        'onboarding state is isolated across guest and multiple authenticated accounts',
        () async {
      final prefs = await SharedPreferences.getInstance();

      // 1. Guest completes onboarding
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      await OnboardingService.instance.markCompleted(
        ownerScope: AuthSessionService.guestOwnerScope,
        prefs: prefs,
      );
      expect(
        (await OnboardingService.instance.evaluateEligibility(prefs: prefs))
            .shouldShow,
        isFalse,
      );

      // 2. Account A logs in -> guest completion MUST NOT mark Account A complete
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 10,
        email: 'usera@example.com',
        password: 'pwA',
        prefs: prefs,
      );
      final userAResult =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(userAResult.shouldShow, isTrue);
      expect(userAResult.ownerScope, 'user:10');

      // Account A dismisses onboarding
      await OnboardingService.instance.markDismissed(
        ownerScope: 'user:10',
        prefs: prefs,
      );

      // 3. Switch to Account B -> Account A dismissal MUST NOT affect Account B
      await AuthSessionService.instance.clearSession(prefs: prefs);
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 20,
        email: 'userb@example.com',
        password: 'pwB',
        prefs: prefs,
      );
      final userBResult =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(userBResult.shouldShow, isTrue);
      expect(userBResult.ownerScope, 'user:20');

      // 4. Switch back to Account A -> Account A state remains dismissed (not reset)
      await AuthSessionService.instance.clearSession(prefs: prefs);
      await AuthSessionService.instance.setAuthenticatedSession(
        userId: 10,
        email: 'usera@example.com',
        password: 'pwA',
        prefs: prefs,
      );
      final userAAgain =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(userAAgain.shouldShow, isFalse);

      // 5. Guest state also remains completed
      await AuthSessionService.instance.startGuestSession(prefs: prefs);
      final guestAgain =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(guestAgain.shouldShow, isFalse);
    });

    test(
        'mid-journey bookCreated state resumes at explainRecords without creating a duplicate book, and completes if expense already exists',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      final now = DateTime.now().toIso8601String();
      final bookId = await DatabaseHelper.instance.insertLocalBook({
        'name': 'My Personal Book',
        'subtitle': '',
        'archived': 0,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'guest');

      await OnboardingService.instance.markBookCreated(
        ownerScope: 'guest',
        bookId: bookId,
        bookName: 'My Personal Book',
        prefs: prefs,
      );

      // Restart before adding expense -> resumes at explainRecords with existingBook
      final resumed =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(resumed.shouldShow, isTrue);
      expect(resumed.initialStage, OnboardingStage.explainRecords);
      expect(resumed.existingBook?['id'], bookId);
      expect(resumed.existingBook?['name'], 'My Personal Book');

      // If an expense now exists for that book -> marks completed and skips onboarding
      await DatabaseHelper.instance.insertLocalExpense({
        'description': 'Tea',
        'amount': 20.0,
        'credit': 0,
        'date': now,
        'book_id': bookId,
        'created_at': now,
        'updated_at': now,
        'synced': 0,
      }, ownerScope: 'guest');

      final afterExpense =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(afterExpense.shouldShow, isFalse);
      final savedState = await OnboardingService.instance
          .loadState('guest', prefs: prefs);
      expect(savedState.status, OnboardingStatus.completed);
    });

    test('deleted mid-journey book with 0 remaining books resets to welcome',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await AuthSessionService.instance.startGuestSession(prefs: prefs);

      await OnboardingService.instance.markBookCreated(
        ownerScope: 'guest',
        bookId: 9999,
        bookName: 'Missing Book',
        prefs: prefs,
      );

      final result =
          await OnboardingService.instance.evaluateEligibility(prefs: prefs);
      expect(result.shouldShow, isTrue);
      expect(result.initialStage, OnboardingStage.welcome);
    });
  });
}
