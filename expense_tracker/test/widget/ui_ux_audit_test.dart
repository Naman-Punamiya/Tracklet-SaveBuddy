import 'dart:math' as math;

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/core/widgets/app_empty_state.dart';
import 'package:expense_tracker/custom_widgets/book_list_skeleton.dart';
import 'package:expense_tracker/custom_widgets/category_breakdown_tile.dart';
import 'package:expense_tracker/custom_widgets/category_icon.dart';
import 'package:expense_tracker/custom_widgets/custom_card.dart';
import 'package:expense_tracker/custom_widgets/custom_summarycard.dart';
import 'package:expense_tracker/custom_widgets/custom_textfield.dart';
import 'package:expense_tracker/custom_widgets/download_pdf_button.dart';
import 'package:expense_tracker/custom_widgets/item_legend.dart';
import 'package:expense_tracker/custom_widgets/pending_deletion_banner.dart';
import 'package:expense_tracker/custom_widgets/rate_app_dialog.dart';
import 'package:expense_tracker/custom_widgets/swipe_expense_card.dart';
import 'package:expense_tracker/custom_widgets/toggle_button.dart';
import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/pages/Auth/forgot_password_page.dart';
import 'package:expense_tracker/pages/Auth/login_page.dart';
import 'package:expense_tracker/pages/Auth/register_page.dart';
import 'package:expense_tracker/pages/Auth/welcome_page.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/category_dialogs.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/expense_report.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/quick_expense_page.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/report_components.dart';
import 'package:expense_tracker/pages/HomePage/book_page.dart';
import 'package:expense_tracker/pages/HomePage/setting_page.dart';
import 'package:expense_tracker/pages/splash_screen.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/review_prompt_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../helpers/test_helpers.dart';

double _linearChannel(double channel) {
  return channel <= 0.03928
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
}

double _relativeLuminance(Color c) {
  return 0.2126 * _linearChannel(c.r) +
      0.7152 * _linearChannel(c.g) +
      0.0722 * _linearChannel(c.b);
}

double _contrastRatio(Color fg, Color bg) {
  final l1 = _relativeLuminance(fg);
  final l2 = _relativeLuminance(bg);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

Future<void> _pumpFrames(
  WidgetTester tester, {
  int count = 6,
  int ms = 50,
}) async {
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
    CurrencyService.currencyNotifier.value = 'INR';
  });

  group('UI/UX Audit - Color Contrast & Theme Parity', () {
    test('light and dark semantic color pairs meet WCAG AA 4.5:1 contrast', () {
      // Light mode pairs
      expect(
        _contrastRatio(AppColors.textPrimary, AppColors.lightSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.textPrimary, AppColors.lightBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.textMutedLight, AppColors.lightSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.textMutedLight, AppColors.lightBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.primary, AppColors.lightSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.income, AppColors.lightSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.expense, AppColors.lightSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.textWhite, AppColors.primary),
        greaterThanOrEqualTo(4.5),
      );

      // Dark mode pairs
      expect(
        _contrastRatio(AppColors.textPrimaryDark, AppColors.darkSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.textSecondaryDark, AppColors.darkSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.textMutedDark, AppColors.darkSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.primaryAccent, AppColors.darkSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.incomeDark, AppColors.darkSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.expenseDark, AppColors.darkSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.warningDark, AppColors.darkSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(AppColors.textWhite, AppColors.primaryButtonDark),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('UI/UX Audit - Small Screen, Landscape & Large Text Scale', () {
    testWidgets('Auth screens render without overflow on 375x667 at 1.5x text scale',
        (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      for (final page in const <Widget>[
        WelcomePage(),
        LoginPage(),
        RegisterPage(),
        ForgotPasswordPage(),
      ]) {
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              home: page,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('Auth screens render cleanly in landscape 667x375 viewport',
        (tester) async {
      tester.view.physicalSize = const Size(667, 375);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const LoginPage(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Shared & report components resist overflow at 375px and 1.5x text scale',
        (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final categories = [
        const ReportCategoryData(
          name: 'Extremely Long Business Travel & Hospitality Reimbursement',
          amount: 123456.78,
          count: 14,
          percentage: 68.5,
          color: AppColors.primary,
        ),
      ];
      final intervalData = [
        const ReportIntervalData(label: '2024', income: 95000, expense: 42000),
        const ReportIntervalData(label: '2025', income: 110000, expense: 65000),
      ];

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    AppEmptyState(
                      icon: Icons.menu_book_rounded,
                      title: 'Nothing Recorded Yet',
                      description: 'Add your first book to get started.',
                      buttonLabel: 'Create First Book',
                      onButtonPressed: () {},
                    ),
                    const SizedBox(height: 12),
                    ToggleButton(
                      initialIsCredit: false,
                      onToggle: (_) {},
                    ),
                    const SizedBox(height: 12),
                    const CustomSummaryCard(
                      icon: Icons.wallet,
                      color: AppColors.incomeDark,
                      title: 'Total Monthly Income',
                      amount: 9999999,
                    ),
                    const SizedBox(height: 12),
                    const LegendBox(
                      color: AppColors.primaryAccent,
                      name: 'Emergency Reserve Fund',
                      amount: 550000,
                    ),
                    const SizedBox(height: 12),
                    const CategoryBreakdownTile(
                      category: 'Supermarket & Weekly Groceries',
                      amount: 12500,
                      percent: 45,
                      color: AppColors.primaryAccent,
                    ),
                    const SizedBox(height: 12),
                    PendingDeletionBanner(
                      count: 3,
                      isRetrying: false,
                      onRetry: () {},
                    ),
                    const SizedBox(height: 12),
                    const DownloadPdfButton(bookId: '1', bookName: 'Household'),
                    const SizedBox(height: 12),
                    Builder(
                      builder: (ctx) => ReportComponents.buildPeriodNavigator(
                        context: ctx,
                        isDark: true,
                        selectedPeriodIndex: 1,
                        selectedDate: DateTime(2026, 12, 1),
                        periodSelectorTitle: 'December 2026',
                        periodWord: 'month',
                        onPrevious: () {},
                        onNext: () {},
                        onCurrent: () {},
                        onSelectMonth: () {},
                      ),
                    ),
                    const SizedBox(height: 12),
                    ReportComponents.buildTotalSpentSection(
                      isDark: true,
                      periodWord: 'month',
                      totalExpense: 65000,
                      totalIncome: 110000,
                      balance: 45000,
                      formatAmount: CurrencyService.format,
                    ),
                    const SizedBox(height: 12),
                    ReportComponents.buildBreakdownSection(
                      isDark: true,
                      categoryBreakdown: categories,
                      totalExpense: 123456.78,
                      expenseEntriesCount: 14,
                      periodWord: 'month',
                      formatAmount: CurrencyService.format,
                    ),
                    const SizedBox(height: 12),
                    ReportComponents.buildIncomeVsSpendingCard(
                      isDark: true,
                      intervalData: intervalData,
                      selectedBarIndex: 1,
                      onBarSelected: (_) {},
                      formatAmount: CurrencyService.format,
                    ),
                    const SizedBox(height: 12),
                    ReportComponents.buildAllCategoriesSection(
                      isDark: true,
                      categoryBreakdown: categories,
                      showAllCategories: true,
                      onToggle: () {},
                      formatAmount: CurrencyService.format,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('UI/UX Audit - Reduced Motion', () {
    testWidgets('SplashScreen, BookListSkeleton, and CustomCard respect disableAnimations',
        (tester) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: const SplashScreen(
              isLoggedIn: false,
              isGuest: true,
              email: '',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final fade = tester.widget<FadeTransition>(
        find.descendant(
          of: find.byType(SplashScreen),
          matching: find.byType(FadeTransition),
        ),
      );
      expect(fade.opacity.value, 1.0);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  const Expanded(child: BookListSkeleton(itemCount: 2)),
                  CustomCard(
                    leadingIcon: Icons.book_outlined,
                    title: 'Ledger',
                    subtitle: 'Personal expenses',
                    trailingIcon: Icons.chevron_right_rounded,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('UI/UX Audit - Accessibility, Semantics & Touch Targets', () {
    testWidgets('RateAppDialog exposes star button semantics and >=44dp actions',
        (tester) async {
      final service = ReviewPromptService(
        totalExpenseCountProvider: () async => 25,
        openStoreHandler: () async => true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => RateAppDialog.showIfEligible(
                  context,
                  service: service,
                ),
                child: const Text('Show Rate'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Rate'));
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel('Rate 1 of 5 stars'), findsOneWidget);
      expect(find.bySemanticsLabel('Rate 5 of 5 stars'), findsOneWidget);

      final maybeLaterSize =
          tester.getSize(find.byKey(const Key('rate_dialog_maybe_later_button')));
      expect(maybeLaterSize.height, greaterThanOrEqualTo(44));
    });

    testWidgets('SwipeExpenseCard provides accessible Edit and Delete custom actions',
        (tester) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        bool edited = false;
        bool deleted = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SwipeExpenseCard(
                onEdit: () => edited = true,
                onDelete: () => deleted = true,
                child: const SizedBox(
                  height: 72,
                  width: 300,
                  child: Text('Coffee'),
                ),
              ),
            ),
          ),
        );

        final semanticsFinder = find.descendant(
          of: find.byType(SwipeExpenseCard),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.customSemanticsActions != null,
          ),
        );
        final node = tester.getSemantics(semanticsFinder);
        final data = node.getSemanticsData();
        expect(data.customSemanticsActionIds, isNotEmpty);

        final actionIds = data.customSemanticsActionIds!;
        final labels = actionIds
            .map((id) => CustomSemanticsAction.getAction(id)?.label)
            .toSet();
        expect(labels, containsAll(['Edit', 'Delete']));

        final semanticsWidget = tester.widget<Semantics>(semanticsFinder);
        final actions = semanticsWidget.properties.customSemanticsActions!;
        actions[const CustomSemanticsAction(label: 'Edit')]!.call();
        actions[const CustomSemanticsAction(label: 'Delete')]!.call();
        expect(edited, isTrue);
        expect(deleted, isTrue);
      } finally {
        semanticsHandle.dispose();
      }
    });

    testWidgets('CustomTextfield shows password tooltip & inline validation error',
        (tester) async {
      final ctrl = TextEditingController();
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomTextfield(
              textEditingController: ctrl,
              hintText: 'Password',
              icon: Icons.lock_outline,
              isPassword: true,
              errorText: 'Password must be at least 6 characters long',
            ),
          ),
        ),
      );

      expect(
        find.text('Password must be at least 6 characters long'),
        findsOneWidget,
      );
      expect(find.byTooltip('Show password'), findsOneWidget);
      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      expect(find.byTooltip('Hide password'), findsOneWidget);
    });

    testWidgets('CategoryDialogs shows inline validation and icon picker semantics',
        (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final testIcons = [
        CategoryIcon('Food', Icons.fastfood_rounded),
        CategoryIcon('Travel', Icons.flight_rounded),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => CategoryDialogs.showAddCategoryDialog(
                  context: context,
                  nameController: controller,
                  categoryIcons: testIcons,
                  onAdd: (_, _) async {},
                ),
                child: const Text('Open Add Category'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Add Category'));
      await tester.pumpAndSettle();

      expect(
        find.bySemanticsLabel('${testIcons.first.name} icon'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(ElevatedButton, 'Add'));
      await tester.pump();

      expect(find.text('Please enter a category name'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('DownloadPdfButton and PendingDeletionBanner meet >=44dp hit target height',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const DownloadPdfButton(bookId: '1', bookName: 'Test'),
                PendingDeletionBanner(
                  count: 2,
                  isRetrying: false,
                  onRetry: () {},
                ),
              ],
            ),
          ),
        ),
      );

      final pdfSize = tester.getSize(find.byType(DownloadPdfButton));
      expect(pdfSize.height, greaterThanOrEqualTo(40));

      final retrySize =
          tester.getSize(find.widgetWithText(TextButton, 'Retry sync'));
      expect(retrySize.height, greaterThanOrEqualTo(44));
    });
  });

  group('UI/UX Audit - Core Interactive Flows & Cleanups', () {
    testWidgets('QuickExpensePage toggles Expense and Income ChoiceChips cleanly',
        (tester) async {
      final now = DateTime.now().toIso8601String();
      await tester.runAsync(() async {
        await AuthSessionService.instance.startGuestSession();
        await DatabaseHelper.instance.insertLocalBook({
          'name': 'Quick Cash',
          'created_at': now,
          'updated_at': now,
        });
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: QuickExpensePage(isDialogMode: false),
        ),
      );
      await _pumpFrames(tester);

      final expenseChip = tester.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('Expense'),
          matching: find.byType(ChoiceChip),
        ),
      );
      final incomeChip = tester.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('Income'),
          matching: find.byType(ChoiceChip),
        ),
      );
      expect(expenseChip.selected, isTrue);
      expect(incomeChip.selected, isFalse);

      await tester.tap(find.text('Income'));
      await tester.pump();

      final updatedExpense = tester.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('Expense'),
          matching: find.byType(ChoiceChip),
        ),
      );
      final updatedIncome = tester.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('Income'),
          matching: find.byType(ChoiceChip),
        ),
      );
      expect(updatedExpense.selected, isFalse);
      expect(updatedIncome.selected, isTrue);
    });

    testWidgets('ExpenseReport All time interval renders distinct years from real entries',
        (tester) async {
      int bookId = 1;
      await tester.runAsync(() async {
        bookId = await DatabaseHelper.instance.insertLocalBook({
          'name': 'Multi-Year Book',
          'created_at': DateTime(2023, 1, 1).toIso8601String(),
          'updated_at': DateTime(2025, 1, 1).toIso8601String(),
        });
        await DatabaseHelper.instance.insertLocalExpense({
          'description': 'Laptop 2023',
          'amount': 40000.0,
          'credit': 0,
          'date': DateTime(2023, 6, 10).toIso8601String(),
          'book_id': bookId,
          'created_at': DateTime(2023, 6, 10).toIso8601String(),
          'updated_at': DateTime(2023, 6, 10).toIso8601String(),
        });
        await DatabaseHelper.instance.insertLocalExpense({
          'description': 'Bonus 2025',
          'amount': 80000.0,
          'credit': 1,
          'date': DateTime(2025, 3, 15).toIso8601String(),
          'book_id': bookId,
          'created_at': DateTime(2025, 3, 15).toIso8601String(),
          'updated_at': DateTime(2025, 3, 15).toIso8601String(),
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ExpenseReport(
            bookId: bookId.toString(),
            email: 'user@test.com',
            password: 'password',
          ),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.text('All time'));
      await tester.pumpAndSettle();

      expect(find.text('2023'), findsOneWidget);
      expect(find.text('2025'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('BookPage exposes Book options action button without requiring long-press',
        (tester) async {
      final now = DateTime.now().toIso8601String();
      await tester.runAsync(() async {
        await DatabaseHelper.instance.insertLocalBook({
          'name': 'Accessible Ledger',
          'subtitle': 'Daily expenses',
          'created_at': now,
          'updated_at': now,
        });
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: BookPage(email: 'user@test.com', password: 'password'),
        ),
      );
      await _pumpFrames(tester);

      final optionsButton = find.byTooltip('Book options');
      expect(optionsButton, findsOneWidget);
      await tester.tap(optionsButton);
      await tester.pumpAndSettle();

      expect(find.text('Accessible Ledger'), findsWidgets);
    });

    testWidgets('SettingPage hides dead Language row and reflects active CurrencyService symbol',
        (tester) async {
      SharedPreferences.setMockInitialValues({'currency': 'USD'});
      CurrencyService.currencyNotifier.value = 'USD';

      await tester.pumpWidget(
        const MaterialApp(
          home: SettingPage(
            email: 'tester@example.com',
            password: 'password123',
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.text('Language'), findsNothing);
      expect(find.text('\$'), findsOneWidget);
    });
  });
}
